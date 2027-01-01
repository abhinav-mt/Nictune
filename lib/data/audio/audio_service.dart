import 'dart:async';
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart' as just_audio;

import '../../core/utils/debug_log.dart';
import '../../domain/models/app_settings.dart';
import '../../domain/models/song.dart';
import '../youtube/media_http.dart';
import '../youtube/radio_service.dart';
import '../youtube/youtube_audio_source.dart';
import '../youtube/youtube_exceptions.dart';
import '../youtube/ytmusic_radio_client.dart';
import '../youtube/youtube_service.dart';
import 'playback_queue.dart';
import 'radio_autoplay.dart';

/// Playback states exposed to the rest of the app.
enum AudioProcessingState { idle, loading, buffering, ready, completed }

/// A short playback message for the shell to show as a snackbar.
///
/// [sequence] makes consecutive identical messages distinct so the UI shows
/// each one instead of treating them as an unchanged value.
@immutable
class PlaybackNotice {
  const PlaybackNotice(this.message, this.sequence);

  final String message;
  final int sequence;
}

/// Owns the single audio player used by the app.
///
/// Stream URLs are resolved through [YoutubeService] immediately before
/// playback and are never stored by this service or on [Song].
class AudioPlayerService {
  AudioPlayerService({
    required YoutubeService youtubeService,
    just_audio.AudioPlayer? player,
    Future<void> Function(Song song)? onPlaybackStarted,
    ContentLanguageLoader? loadContentLanguage,
    RadioPageFetcher? fetchRadioPage,
    RadioFallbackFetcher? fetchRadioFallback,
  }) : _youtubeService = youtubeService,
       _player = player ?? just_audio.AudioPlayer(handleInterruptions: false),
       _onPlaybackStarted = onPlaybackStarted {
    _radio = RadioService(source: _youtubeService);
    _ytMusicRadio = YtMusicRadioClient();
    _autoplay = RadioAutoplay(
      queue: _queue,
      fetchPage: fetchRadioPage ?? _ytMusicRadio.fetchPage,
      fetchFallback: fetchRadioFallback ?? _radio.fetchRadio,
      onQueueChanged: _emitQueue,
      loadContentLanguage: loadContentLanguage,
    );
    _errorSubscription = _player.errorStream.listen(_handlePlayerError);
    _processingSubscription = _player.processingStateStream.listen(
      _handleProcessingState,
    );
    _positionSubscription = _player.positionStream.listen(_handlePosition);
    unawaited(_configureAudioSession());
  }

  final YoutubeService _youtubeService;
  final just_audio.AudioPlayer _player;

  /// Called once when a song actually starts playing, never when a queue is
  /// merely restored or preloaded.
  final Future<void> Function(Song song)? _onPlaybackStarted;

  late final StreamSubscription<just_audio.PlayerException> _errorSubscription;
  late final StreamSubscription<just_audio.ProcessingState>
  _processingSubscription;
  late final StreamSubscription<Duration> _positionSubscription;

  final PlaybackQueue _queue = PlaybackQueue();
  late final RadioService _radio;
  late final YtMusicRadioClient _ytMusicRadio;
  late final RadioAutoplay _autoplay;
  final StreamController<QueueSnapshot> _queueController =
      StreamController<QueueSnapshot>.broadcast();
  final StreamController<void> _queueEndedController =
      StreamController<void>.broadcast();
  final StreamController<bool> _preparingController =
      StreamController<bool>.broadcast();
  final StreamController<AudioProcessingState> _processingController =
      StreamController<AudioProcessingState>.broadcast();
  AudioProcessingState _processingState = AudioProcessingState.idle;

  /// The next song whose stream was resolved ahead of time. The stream cache
  /// itself lives in [YoutubeService] and is RAM-only.
  String? _preResolvedSongId;

  /// The next song whose prefetch was already attempted for the current
  /// track, successful or not. A failed prefetch is never retried until the
  /// song actually starts; it resolves normally then.
  String? _prefetchAttemptedNextId;

  /// Debug-only timing for the current start: tap -> manifest resolved ->
  /// source set -> first audio.
  Stopwatch? _playTrace;
  String _playTracePath = '';
  String? _playTraceVideoId;
  bool _firstAudioLogged = false;

  /// The source currently backing the player. Kept so its playback statistics
  /// can be logged when it is replaced or playback stops.
  YoutubeAudioSource? _activeSource;

  /// A source currently being handed to the player (between creation and
  /// [just_audio.AudioPlayer.setAudioSource] returning). Cancelled before any
  /// new source starts so only one song downloads googlevideo ranges at once.
  YoutubeAudioSource? _loadingSource;

  StreamSubscription<AudioInterruptionEvent>? _interruptionSubscription;
  StreamSubscription<void>? _becomingNoisySubscription;
  double _volumeBeforeDuck = 1.0;
  bool _resumeAfterInterruption = false;
  DateTime? _interruptionStartedAt;

  final StreamController<Song?> _currentSongController =
      StreamController<Song?>.broadcast();
  final StreamController<YoutubeServiceException> _errorController =
      StreamController<YoutubeServiceException>.broadcast();

  /// Short user-facing playback notices, such as when a song is skipped.
  final StreamController<PlaybackNotice> _noticeController =
      StreamController<PlaybackNotice>.broadcast();

  Song? _currentSong;
  bool _shouldPlay = false;
  bool _loading = false;
  bool _recovering = false;
  bool _retriedStream = false;
  bool _sourceLoaded = false;
  bool _handlingCompletion = false;

  /// True only after a source is set and before its completion is handled. A
  /// stale `completed` event from the previous song cannot trigger another
  /// advance while the next source is loading.
  bool _completionArmed = false;

  /// True while a new source is being handed to just_audio, so a cancelled
  /// request from the outgoing source is not mistaken for a stream failure.
  bool _replacingSource = false;
  bool _preparing = false;
  bool _disposed = false;
  int _playToken = 0;
  Duration? _pendingStartPosition;

  /// How many songs in a row failed to load. Skipping stops after
  /// [_maxConsecutiveFailures] so an offline device does not churn the queue.
  int _consecutiveFailures = 0;
  int _noticeSequence = 0;

  static const int _maxConsecutiveFailures = 5;

  /// The song currently loaded or playing, if any.
  Song? get currentSong => _currentSong;

  /// Position updates while audio is playing.
  Stream<Duration> get positionStream => _player.positionStream;

  /// Total duration, or `null` until the stream metadata is loaded.
  Stream<Duration?> get durationStream => _player.durationStream;

  /// Whether playback is intended to be running.
  Stream<bool> get playingStream => _player.playingStream;

  /// Loading, buffering, ready, and completed states.
  ///
  /// Emits the current state on subscription, then logical playback-state
  /// changes. A restored queue stays [AudioProcessingState.idle] until the user
  /// actually asks to play, and explicit loading is emitted as soon as a real
  /// stream start begins.
  Stream<AudioProcessingState> get processingStateStream async* {
    yield _processingState;
    yield* _processingController.stream;
  }

  /// Emits the current song on subscription, then whenever it changes.
  Stream<Song?> get currentSongStream async* {
    yield _currentSong;
    yield* _currentSongController.stream;
  }

  /// Failures that happen outside a [playSong] call, such as an expired URL.
  Stream<YoutubeServiceException> get errorStream => _errorController.stream;

  /// Short messages for the shell to show as snackbars, such as
  /// "Song unavailable, skipping" or
  /// "YouTube is blocking requests, try again in a while".
  Stream<PlaybackNotice> get noticeStream => _noticeController.stream;

  /// The current queue and its playback preferences.
  QueueSnapshot get queueSnapshot => _queue.snapshot;

  /// Emits the current queue on subscription, then whenever it changes.
  Stream<QueueSnapshot> get queueStream async* {
    yield _queue.snapshot;
    yield* _queueController.stream;
  }

  /// Emits when playback reaches the end of the queue and must fully stop.
  Stream<void> get queueEndedStream => _queueEndedController.stream;

  /// Whether playback is waiting for related songs before it can continue.
  Stream<bool> get preparingStream => _preparingController.stream;

  /// Plays [song], optionally using [context] as the surrounding queue.
  ///
  /// When [autoplayRelated] is true the context is ignored: the queue starts
  /// with only [song] and related videos are appended in the background. This
  /// is used for search and trending results so "next" does not jump to another
  /// upload of the same song.
  Future<void> playSong(
    Song song, {
    List<Song>? context,
    int? index,
    bool autoplayRelated = false,
  }) async {
    _consecutiveFailures = 0;
    _recordPlaybackProgress(_currentSong);
    final start = resolveQueueStart(
      song,
      context: context,
      index: index,
      autoplayRelated: autoplayRelated,
    );
    _autoplay.reset(enabled: autoplayRelated);
    _queue.setQueue(start.songs, startIndex: start.startIndex);
    _emitQueue();
    await _startSong(_queue.currentSong ?? song, path: 'tap');
  }

  /// Plays a single song without a surrounding queue.
  Future<void> play(Song song) => playSong(song);

  /// Adds [song] to the end of the queue.
  Future<void> addToQueue(Song song) async {
    if (_currentSong == null) {
      final songs = <Song>[..._queue.songs, song];
      await playSong(song, context: songs, index: songs.length - 1);
      return;
    }
    _queue.addToQueue(song);
    _emitQueue();
  }

  /// Inserts [song] right after the current song.
  Future<void> playNext(Song song) async {
    if (_currentSong == null) {
      final songs = <Song>[..._queue.songs];
      final index = _queue.currentIndex;
      final insertAt = index < 0 ? songs.length : index + 1;
      songs.insert(insertAt, song);
      await playSong(song, context: songs, index: insertAt);
      return;
    }
    _queue.playNext(song);
    _emitQueue();
  }

  /// Removes the queue entry at [index], keeping the current song selected.
  Future<void> removeAt(int index) async {
    final wasCurrent = index == _queue.currentIndex;
    final wasPlaying = _shouldPlay;
    final autoplayEnabled = _autoplay.enabled;
    final removed = _queue.removeAt(index);
    _emitQueue();

    if (_queue.isEmpty) {
      if (wasCurrent) {
        if (autoplayEnabled && removed != null) {
          final filled = await _refillUpcomingFromCurrent(removed);
          if (filled) {
            final song = _queue.currentSong;
            if (song != null) {
              await _startSong(song, play: wasPlaying, path: 'autoplay');
            }
          }
          return;
        }
        await stop();
        _emitQueueEnded();
      }
      return;
    }

    if (wasCurrent) {
      final song = _queue.currentSong;
      if (song != null) {
        await _startSong(song, play: wasPlaying, path: 'queue-edit');
      }
    }
    await _ensureUpcomingRefilled();
  }

  /// Moves an entry, keeping the same song current.
  Future<void> reorder(int oldIndex, int newIndex) async {
    _queue.reorder(oldIndex, newIndex);
    _emitQueue();
  }

  /// Selects the queue entry at [index] and starts playing it.
  Future<void> jumpTo(int index) async {
    if (index == _queue.currentIndex) return;
    _consecutiveFailures = 0;
    _recordPlaybackProgress(_currentSong);
    final song = _queue.jumpTo(index);
    if (song == null) return;
    _emitQueue();
    await _startSong(song, path: 'queue-tap');
  }

  /// Removes everything after the current song without stopping playback.
  ///
  /// When autoplay is on the current song immediately becomes the new original
  /// seed and a fresh batch is fetched in the background while the queue shows
  /// a loading row.
  Future<void> clearUpcoming() async {
    _queue.clearUpcoming();
    final current = _queue.currentSong;
    if (!_autoplay.enabled || current == null) {
      _emitQueue();
      return;
    }
    _setPreparing(true);
    _emitQueue();
    try {
      final filled = await _autoplay.refillFromSeed(current);
      if (_disposed) return;
      if (filled) _emitQueue();
    } finally {
      _setPreparing(false);
    }
  }

  /// If the queue after the current song is empty, refill from the current
  /// song as the new original seed while autoplay is on.
  Future<void> _ensureUpcomingRefilled() async {
    if (!_autoplay.enabled) return;
    final current = _queue.currentSong;
    if (current == null) return;
    if (_queue.currentIndex < _queue.length - 1) return;
    await _refillUpcomingFromCurrent(current);
  }

  Future<bool> _refillUpcomingFromCurrent(Song seed) async {
    if (!_autoplay.enabled) return false;
    _setPreparing(true);
    try {
      final filled = await _autoplay.refillFromSeed(seed);
      if (_disposed) return false;
      if (filled) _emitQueue();
      return filled;
    } finally {
      _setPreparing(false);
    }
  }

  /// Re-inserts a song removed from the queue, used by the Undo action.
  Future<void> insertInQueue(
    int index,
    Song song, {
    bool autoplay = false,
  }) async {
    _queue.insertAt(index, song, autoplay: autoplay);
    _emitQueue();
  }

  /// Enables or disables shuffle while keeping the current song selected.
  Future<void> setShuffle(bool enabled) async {
    _queue.setShuffle(enabled);
    _emitQueue();
  }

  Future<void> setRepeatMode(RepeatMode repeatMode) async {
    _queue.setRepeatMode(repeatMode);
    _emitQueue();
  }

  /// Restores a persisted queue without resolving or playing anything.
  ///
  /// The last song is exposed through [currentSong] so the mini player can show
  /// it paused. Pressing play later loads it from [position].
  Future<void> restoreQueue(
    List<Song> songs, {
    required int currentIndex,
    required bool shuffle,
    required RepeatMode repeatMode,
    Duration? position,
  }) async {
    _playToken++;
    _shouldPlay = false;
    _loading = false;
    _sourceLoaded = false;
    _handlingCompletion = false;
    _completionArmed = false;
    _pendingStartPosition = position;
    _autoplay.reset(enabled: false);

    _queue.restore(
      songs,
      currentIndex: currentIndex,
      shuffle: shuffle,
      repeatMode: repeatMode,
    );

    await _player.stop();
    _setCurrentSong(_queue.currentSong);
    // Restored metadata is paused, not loading: the play icon must be shown
    // until the user actually presses play and a source is being loaded.
    _emitProcessingState(AudioProcessingState.idle);
    _emitQueue();
  }

  /// Advances to the next song.
  ///
  /// With autoplay on, a missing next song is not the end of the session: it
  /// waits for related songs and only pauses when none can be found. The full
  /// teardown runs only when autoplay is off and the queue truly ended.
  Future<void> next() async {
    _consecutiveFailures = 0;
    _recordPlaybackProgress(_currentSong);
    final song = _queue.next();
    _emitQueue();
    if (song != null) {
      await _startSong(song, path: 'next');
      return;
    }

    if (_autoplay.enabled) {
      await _advanceWithAutoplay();
      return;
    }

    await stop();
    _emitQueueEnded();
  }

  /// Waits for related songs and plays the next one, or pauses in place.
  ///
  /// The current song stays loaded throughout so the UI never falls back to the
  /// empty state while it is waiting.
  Future<void> _advanceWithAutoplay() async {
    _setPreparing(true);
    final hadCurrent = _queue.currentSong != null;
    try {
      final filled = await _autoplay.ensureNext();
      if (_disposed) return;

      if (filled) {
        final song = hadCurrent ? _queue.next() : _queue.currentSong;
        _emitQueue();
        if (song != null) {
          await _startSong(song, path: 'autoplay');
          return;
        }
      }

      if (_autoplay.lastFillOffline) {
        _emitNotice('No connection');
      }
      await _pauseWithoutClearing();
    } finally {
      _setPreparing(false);
    }
  }

  /// Pauses while keeping the current song loaded.
  Future<void> _pauseWithoutClearing() async {
    _shouldPlay = false;
    if (_player.processingState == just_audio.ProcessingState.completed) {
      await _player.seek(Duration.zero);
    }
    await _player.pause();
  }

  /// Restarts the current song when past 3 seconds, otherwise goes back.
  Future<void> previous() async {
    if (_currentSong == null) return;
    if (_player.position > const Duration(seconds: 3)) {
      await seek(Duration.zero);
      return;
    }

    _consecutiveFailures = 0;
    final song = _queue.previous();
    _emitQueue();
    if (song == null) {
      await seek(Duration.zero);
      return;
    }
    await _startSong(song, path: 'previous');
  }

  /// Loads [song] as the current queue entry and starts it.
  ///
  /// [path] identifies the caller (tap, next, auto-advance, prefetch, ...) in
  /// the playback diagnostics.
  Future<void> _startSong(
    Song song, {
    bool play = true,
    String path = 'tap',
  }) async {
    final token = ++_playToken;
    _retriedStream = false;
    _resumeAfterInterruption = false;
    _interruptionStartedAt = null;
    _completionArmed = false;
    _pendingStartPosition = null;
    _shouldPlay = play;
    _sourceLoaded = false;
    _loading = true;
    _playTrace = Stopwatch()..start();
    _playTracePath = path;
    _playTraceVideoId = song.id;
    _firstAudioLogged = false;
    _setCurrentSong(song);
    // Start the spinner immediately for next/auto-advance starts too; the
    // player's own `idle` from stop() is ignored while this load is active.
    _emitProcessingState(AudioProcessingState.loading);
    debugLog(
      '[Playback] start path=$path video=${song.id} token=$token '
      'play=$play',
    );

    try {
      await _player.stop();
      await _loadAndStart(
        song,
        token,
        initialPosition: Duration.zero,
        path: path,
      );
    } catch (error) {
      if (_disposed || token != _playToken) return;
      if (error is AudioStreamCancelledException) {
        // Our own dispose/replace stopped this load; it is not a song failure.
        debugLog('[Playback] start cancelled path=$path video=${song.id}');
        return;
      }
      if (error is RateLimitedException) {
        // Do not skip through the queue while YouTube is limiting requests.
        _shouldPlay = false;
        await _player.pause();
        return;
      }
      // The song is unavailable after the resolver's own recovery attempts.
      await _skipUnavailable(cause: error);
    } finally {
      if (token == _playToken) {
        _loading = false;
        if (_processingState == AudioProcessingState.loading && !_shouldPlay) {
          _emitProcessingState(AudioProcessingState.idle);
        }
      }
    }
  }

  /// Removes the current song after a load failure and advances.
  Future<void> _skipUnavailable({Object? cause}) async {
    _consecutiveFailures++;
    final failed = _currentSong;
    debugLog(
      '[Playback] unavailable video=${failed?.id} source=$cause '
      'consecutiveFailures=$_consecutiveFailures',
    );
    if (_consecutiveFailures >= _maxConsecutiveFailures) {
      // Repeated failures usually mean YouTube is rejecting stream requests.
      // Stop skipping so the user is not thrown through the whole queue.
      _shouldPlay = false;
      try {
        await _player.pause();
      } catch (_) {
        // The player may not have a source; pausing is best-effort.
      }
      _emitNotice(unavailableNoticeFor(_consecutiveFailures));
      return;
    }

    _emitNotice(unavailableNoticeFor(_consecutiveFailures));
    final song = _queue.skipCurrent();
    _emitQueue();
    if (song == null) {
      if (_autoplay.enabled) {
        await _advanceWithAutoplay();
        return;
      }
      await stop();
      _emitQueueEnded();
      return;
    }
    await _startSong(song, path: 'skip');
  }

  /// Number of songs that failed to load in a row. Test-only diagnostic.
  @visibleForTesting
  int get consecutiveFailures => _consecutiveFailures;

  /// Notice shown after [failures] consecutive songs could not be loaded.
  ///
  /// After the cap the queue stops advancing, so the message explains that
  /// YouTube is blocking requests instead of blaming the network.
  @visibleForTesting
  static String unavailableNoticeFor(int failures) {
    if (failures >= _maxConsecutiveFailures) {
      return 'YouTube is blocking requests, try again in a while';
    }
    return 'Song unavailable, skipping';
  }

  void _emitQueue() {
    if (!_queueController.isClosed) _queueController.add(_queue.snapshot);
  }

  void _emitQueueEnded() {
    if (!_queueEndedController.isClosed) _queueEndedController.add(null);
  }

  void _setPreparing(bool preparing) {
    if (_preparing == preparing) return;
    _preparing = preparing;
    if (!_preparingController.isClosed) {
      _preparingController.add(preparing);
    }
  }

  /// Reports how long the current song played to autoplay's random walk.
  void _recordPlaybackProgress(Song? song) {
    if (song == null || !_autoplay.enabled) return;
    _autoplay.recordPlayed(song, played: _player.position);
  }

  void _recordPlayback(Song song) {
    final callback = _onPlaybackStarted;
    if (callback == null) return;

    unawaited(
      Future<void>(() => callback(song)).catchError((
        Object error,
        StackTrace stackTrace,
      ) {
        debugPrint(
          'Playback history record failed for ${song.id}: '
          '$error\n$stackTrace',
        );
      }),
    );
  }

  /// Resolves [song] through the shared [YoutubeService] cache.
  ///
  /// [forceRefresh] bypasses the 10-minute cache when a stream has actually
  /// expired. [path] is only for diagnostics: tap, prefetch, auto-advance,
  /// next, previous, resume and recovery all funnel through this one call.
  Future<ResolvedAudioStream> _resolveStream(
    Song song, {
    bool forceRefresh = false,
    String path = 'tap',
  }) async {
    final cachedAge = forceRefresh
        ? null
        : _youtubeService.cachedStreamAge(song.id);
    final stopwatch = Stopwatch()..start();
    final activityKind = path == 'prefetch' ? 'prefetch' : 'resolve';
    MediaActivity.begin(activityKind);
    debugLog(
      '[Playback] resolve path=$path video=${song.id} '
      'cache=${cachedAge == null ? 'miss' : 'hit'} '
      'age=${cachedAge?.inSeconds ?? 0}s force=$forceRefresh',
    );
    try {
      final resolved = await _youtubeService.resolvePlaybackAudio(
        song.id,
        forceRefresh: forceRefresh,
      );
      if (path != 'prefetch' &&
          _playTrace != null &&
          _playTraceVideoId == song.id) {
        debugLog(
          '[Playback] stage=manifest-resolved path=$path video=${song.id} '
          'elapsed=${_playTrace!.elapsedMilliseconds}ms',
        );
      }
      final urlAge = DateTime.now().difference(resolved.resolvedAt).inSeconds;
      final visitor = resolved.visitorData;
      debugLog(
        '[Playback] resolve path=$path video=${song.id} result=ok '
        'client=${resolved.clientLabel} ua=${resolved.userAgent} '
        'headers=${resolved.headers.keys.join(',')} '
        'visitor=${visitor == null ? 'none' : 'present(${visitor.length})'} '
        'itag=${resolved.itag} length=${resolved.contentLength} '
        'urlAge=${urlAge}s elapsed=${stopwatch.elapsedMilliseconds}ms',
      );
      return resolved;
    } catch (error) {
      debugLog(
        '[Playback] resolve path=$path video=${song.id} result=error '
        'error=${error.runtimeType}: $error '
        'elapsed=${stopwatch.elapsedMilliseconds}ms',
      );
      rethrow;
    } finally {
      MediaActivity.end(activityKind);
    }
  }

  /// Resolves the next song shortly before the current one ends.
  void _handlePosition(Duration position) {
    if (_disposed || !_player.playing) return;
    if (_loading || _recovering || _replacingSource || _handlingCompletion) {
      return;
    }
    final song = _currentSong;
    if (song == null) return;

    final duration = _player.duration;
    if (duration == null || duration <= Duration.zero) return;
    if (position < duration - const Duration(seconds: 20)) return;

    final next = _queue.peekNextAuto();
    if (next == null || next.id == song.id) return;
    if (_preResolvedSongId == next.id || _prefetchAttemptedNextId == next.id) {
      return;
    }

    // Do not contact YouTube for the next song while the current stream is
    // still downloading its buffer; that only adds load and can trigger
    // throttling. It will be resolved normally when it actually starts.
    final active = _activeSource;
    if (active != null && !active.isDownloadComplete) {
      debugLog(
        '[Playback] prefetch skipped video=${next.id} '
        'reason=current-buffer-downloading '
        'current=${song.id} session=${active.sessionId}',
      );
      return;
    }

    _prefetchNext(next);
  }

  /// Prefetches the queue's next song for [current] when there is one.
  void _prefetchNextSong(Song current) {
    if (_disposed) return;
    final next = _queue.peekNextAuto();
    if (next == null || next.id == current.id) return;
    _prefetchNext(next);
  }

  /// Starts resolving the next queue song in the background.
  ///
  /// Called as soon as the current song's source is set, so the next song is
  /// usually already in the RAM cache long before the current one ends.
  void _prefetchNext(Song next) {
    if (_disposed) return;
    if (next.id == _preResolvedSongId || next.id == _prefetchAttemptedNextId) {
      return;
    }
    _prefetchAttemptedNextId = next.id;
    _preResolvedSongId = next.id;
    unawaited(_preResolve(next));
  }

  Future<void> _preResolve(Song song) async {
    try {
      await _resolveStream(song, path: 'prefetch');
    } catch (error, stackTrace) {
      // Best-effort only. Failures are never cached and nothing is skipped;
      // the song resolves again normally when it actually starts.
      if (_preResolvedSongId == song.id) _preResolvedSongId = null;
      debugLog(
        '[Playback] prefetch failed video=${song.id} '
        'error=${error.runtimeType}: $error',
      );
      debugPrintStack(stackTrace: stackTrace, maxFrames: 4);
    }
  }

  void _handleProcessingState(just_audio.ProcessingState state) {
    if (!_disposed &&
        state == just_audio.ProcessingState.ready &&
        _shouldPlay &&
        !_firstAudioLogged &&
        _playTrace != null &&
        _playTraceVideoId == _currentSong?.id) {
      _firstAudioLogged = true;
      debugLog(
        '[Playback] stage=first-audio path=$_playTracePath '
        'video=${_currentSong?.id} '
        'elapsed=${_playTrace!.elapsedMilliseconds}ms',
      );
    }

    final mapped = _mapProcessingState(state);
    // just_audio emits `idle` when its platform player is stopped right before
    // a new start. Never let that clear the loading spinner while this service
    // is intentionally resolving/loading a stream.
    if (!(mapped == AudioProcessingState.idle && _loading)) {
      _emitProcessingState(mapped);
    }

    if (_disposed || state != just_audio.ProcessingState.completed) return;
    if (_loading || _recovering || _replacingSource) {
      debugLog(
        '[Playback] completion ignored video=${_currentSong?.id} '
        'reason=source-loading',
      );
      return;
    }
    if (!_completionArmed) {
      debugLog(
        '[Playback] completion ignored video=${_currentSong?.id} '
        'reason=stale-or-unarmed',
      );
      return;
    }
    if (_handlingCompletion) return;
    _completionArmed = false;
    _handlingCompletion = true;
    debugLog('[Playback] completed video=${_currentSong?.id}');
    unawaited(_handleCompletion());
  }

  Future<void> _handleCompletion() async {
    try {
      final current = _currentSong;
      if (_disposed || current == null) return;
      _autoplay.recordFullPlay(current);

      if (_queue.repeatMode == RepeatMode.one) {
        _shouldPlay = true;
        await _player.seek(Duration.zero);
        if (_disposed) return;
        _completionArmed = true;
        unawaited(_player.play());
        return;
      }

      final song = _queue.nextAuto();
      _emitQueue();
      if (song == null) {
        if (_autoplay.enabled) {
          await _advanceWithAutoplay();
          return;
        }
        // Repeat off, autoplay off, and nothing left: full teardown.
        await stop();
        _emitQueueEnded();
        return;
      }
      debugLog('[Playback] auto-advance from=${current.id} to=${song.id}');
      await _startSong(song, path: 'auto-advance');
    } finally {
      _handlingCompletion = false;
    }
  }

  Future<void> pause() async {
    // A deliberate pause cancels any pending automatic resume.
    _resumeAfterInterruption = false;
    _interruptionStartedAt = null;
    _shouldPlay = false;
    await _player.pause();
  }

  Future<void> resume() async {
    final song = _currentSong;
    if (song == null) return;
    _resumeAfterInterruption = false;
    _interruptionStartedAt = null;
    _shouldPlay = true;
    _consecutiveFailures = 0;

    // A restored queue has metadata but no audio source yet. Load it only now,
    // when the user actually asks to play.
    if (!_sourceLoaded) {
      final token = ++_playToken;
      _loading = true;
      _emitProcessingState(AudioProcessingState.loading);
      final startPosition = _pendingStartPosition ?? Duration.zero;
      _pendingStartPosition = null;
      try {
        await _loadAndStart(
          song,
          token,
          initialPosition: startPosition,
          path: 'resume',
        );
      } catch (error) {
        if (_disposed || token != _playToken) return;
        if (error is AudioStreamCancelledException) {
          debugLog('[Playback] resume cancelled video=${song.id}');
          return;
        }
        if (error is RateLimitedException) {
          // Keep the saved position so the next play resumes where it was.
          _pendingStartPosition = startPosition;
          _shouldPlay = false;
          await _player.pause();
          return;
        }
        await _skipUnavailable(cause: error);
      } finally {
        if (token == _playToken) {
          _loading = false;
          if (_processingState == AudioProcessingState.loading &&
              !_shouldPlay) {
            _emitProcessingState(AudioProcessingState.idle);
          }
        }
      }
      return;
    }

    // The source is already loaded: never resolve again just to resume.
    if (_player.processingState == just_audio.ProcessingState.completed) {
      await _player.seek(Duration.zero);
    }
    unawaited(_player.play());
  }

  /// Pauses without cancelling the automatic resume that may follow a short
  /// interruption.
  Future<void> _pauseForInterruption() async {
    _shouldPlay = false;
    await _player.pause();
  }

  Future<void> seek(Duration position) async {
    final duration = _player.duration;
    var target = position < Duration.zero ? Duration.zero : position;
    if (duration != null && target > duration) target = duration;
    await _player.seek(target);
  }

  Future<void> stop() async {
    _playToken++;
    _shouldPlay = false;
    _resumeAfterInterruption = false;
    _interruptionStartedAt = null;
    _loading = false;
    _sourceLoaded = false;
    _handlingCompletion = false;
    _completionArmed = false;
    _pendingStartPosition = null;
    _autoplay.reset(enabled: false);
    try {
      // just_audio's stop deactivates the platform player, releasing its
      // decoders and network resources while keeping the player reusable.
      await _player.stop();
    } finally {
      final loading = _loadingSource;
      _loadingSource = null;
      if (loading != null) await loading.shutdown('stopped');
      final active = _activeSource;
      _activeSource = null;
      if (active != null) await active.shutdown('stopped');
      // Always clear the current song so the in-app player state resets.
      _setCurrentSong(null);
      _emitProcessingState(AudioProcessingState.idle);
    }
  }

  /// Configures the shared audio session and handles focus loss, phone calls,
  /// and headphone unplugging. just_audio's built-in handling is disabled so
  /// this service can keep [_shouldPlay] in sync and resume only short
  /// interruptions.
  Future<void> _configureAudioSession() async {
    try {
      final session = await AudioSession.instance;
      if (_disposed) return;

      await session.configure(const AudioSessionConfiguration.music());
      if (_disposed) return;

      _interruptionSubscription = session.interruptionEventStream.listen(
        _handleInterruption,
      );
      _becomingNoisySubscription = session.becomingNoisyEventStream.listen((_) {
        _resumeAfterInterruption = false;
        _interruptionStartedAt = null;
        unawaited(pause());
      });
    } catch (error, stackTrace) {
      // Session setup is best-effort; playback still works without it.
      debugPrint('Audio session setup failed: $error\n$stackTrace');
    }
  }

  void _handleInterruption(AudioInterruptionEvent event) {
    if (_disposed) return;

    if (event.begin) {
      switch (event.type) {
        case AudioInterruptionType.duck:
          _volumeBeforeDuck = _player.volume;
          unawaited(_player.setVolume(_volumeBeforeDuck * 0.3));
          break;
        case AudioInterruptionType.pause:
        case AudioInterruptionType.unknown:
          _resumeAfterInterruption = _player.playing;
          _interruptionStartedAt = DateTime.now();
          unawaited(_pauseForInterruption());
          break;
      }
      return;
    }

    switch (event.type) {
      case AudioInterruptionType.duck:
        unawaited(_player.setVolume(_volumeBeforeDuck));
        break;
      case AudioInterruptionType.pause:
        final startedAt = _interruptionStartedAt;
        final shouldResume =
            _resumeAfterInterruption &&
            startedAt != null &&
            DateTime.now().difference(startedAt) < const Duration(seconds: 30);
        _resumeAfterInterruption = false;
        _interruptionStartedAt = null;
        if (shouldResume) unawaited(resume());
        break;
      case AudioInterruptionType.unknown:
        // Android docs advise against resuming after an unknown interruption.
        _resumeAfterInterruption = false;
        _interruptionStartedAt = null;
        break;
    }
  }

  Future<void> _loadAndStart(
    Song song,
    int token, {
    required Duration initialPosition,
    required String path,
  }) async {
    _loading = true;
    var retried = false;
    var triedAlternate = false;

    try {
      while (true) {
        var sourceResolved = false;
        try {
          final resolved = await _resolveStream(
            song,
            forceRefresh: retried,
            path: retried ? '$path-retry' : path,
          );
          sourceResolved = true;
          if (_disposed || token != _playToken) return;

          await _loadSource(
            song,
            resolved,
            token,
            initialPosition: initialPosition,
            path: path,
          );
          return;
        } catch (error, stackTrace) {
          debugPrint(
            'Playback load failed: ${error.runtimeType}: $error\n$stackTrace',
          );
          if (_disposed || token != _playToken) return;
          if (error is just_audio.PlayerInterruptedException) return;
          if (error is AudioStreamCancelledException) {
            // Our own dispose/replace cancelled this load; never count it.
            debugLog('[Playback] load cancelled path=$path video=${song.id}');
            return;
          }

          // The source already ran its full recovery ladder (client variants,
          // alternate uploads, package downloader) before letting a rejection
          // escape. Never run the whole resolve/alternate pipeline again.
          final exhaustedInSource =
              error is AudioStreamRequestException ||
              error is AudioStreamIpMismatchException;
          var mapped = _mapPlaybackError(error);
          if (!exhaustedInSource &&
              !retried &&
              sourceResolved &&
              mapped is! RateLimitedException) {
            // The resolved URL may have expired before the player loaded it.
            // Resolve a fresh one once and retry from the same position.
            // Resolution failures were already retried by YoutubeService, so
            // this path must not run the whole client chain again.
            debugLog(
              '[Playback] load retry path=$path video=${song.id} '
              'error=${error.runtimeType}: $error',
            );
            retried = true;
            continue;
          }

          // Last resort: try another upload of the same song before skipping.
          if (!exhaustedInSource &&
              !triedAlternate &&
              mapped is StreamResolveException) {
            triedAlternate = true;
            final alternate = await _resolveAlternate(song);
            if (_disposed || token != _playToken) return;
            if (alternate != null) {
              try {
                await _loadSource(
                  song,
                  alternate,
                  token,
                  initialPosition: initialPosition,
                  path: '$path-alternate',
                );
                return;
              } catch (alternateError, alternateStackTrace) {
                if (alternateError is AudioStreamCancelledException) {
                  debugLog(
                    '[Playback] alternate load cancelled '
                    'path=$path video=${song.id}',
                  );
                  return;
                }
                debugPrint(
                  'Alternate upload playback failed for ${song.id}: '
                  '${alternateError.runtimeType}: $alternateError\n'
                  '$alternateStackTrace',
                );
                mapped = _mapPlaybackError(alternateError);
              }
            }
          }

          _sourceLoaded = false;
          _emitError(mapped);
          Error.throwWithStackTrace(mapped, stackTrace);
        }
      }
    } finally {
      if (token == _playToken) _loading = false;
    }
  }

  /// Loads [resolved] into the player and starts playback when requested.
  ///
  /// `resolved.videoId` may differ from `song.id` when an alternate upload is
  /// used; the UI keeps showing the original song's metadata either way.
  Future<void> _loadSource(
    Song song,
    ResolvedAudioStream resolved,
    int token, {
    required Duration initialPosition,
    required String path,
  }) async {
    final previous = _activeSource;
    final pending = _loadingSource;
    // Close the previous source and any source still loading before the new
    // one starts, so two songs never download googlevideo ranges at the same
    // time (one active download).
    if (pending != null) {
      _loadingSource = null;
      await pending.shutdown('replaced');
    }
    if (previous != null) {
      _activeSource = null;
      await previous.shutdown('replaced');
    }
    final source = _createSource(song, resolved);
    _loadingSource = source;
    _replacingSource = true;
    try {
      await _player.setAudioSource(source, initialPosition: initialPosition);
    } catch (error) {
      if (identical(_loadingSource, source)) _loadingSource = null;
      await source.shutdown('load-failed');
      debugLog(
        '[Playback] source-load-failed path=$path video=${song.id} '
        'session=${source.sessionId} client=${resolved.clientLabel} '
        'error=${error.runtimeType}: $error',
      );
      rethrow;
    } finally {
      _replacingSource = false;
    }
    if (_disposed || token != _playToken) {
      if (identical(_loadingSource, source)) _loadingSource = null;
      await source.shutdown('stale');
      return;
    }

    if (identical(_loadingSource, source)) _loadingSource = null;
    _activeSource = source;
    _sourceLoaded = true;
    _consecutiveFailures = 0;
    if (_playTrace != null && _playTraceVideoId == song.id) {
      debugLog(
        '[Playback] stage=source-set path=$path video=${song.id} '
        'elapsed=${_playTrace!.elapsedMilliseconds}ms',
      );
    }
    debugLog(
      '[Playback] source-set path=$path video=${song.id} '
      'session=${source.sessionId} previousSession=${previous?.sessionId} '
      'client=${resolved.clientLabel} itag=${resolved.itag} '
      'length=${resolved.contentLength} ua=${resolved.userAgent} '
      'headers=${resolved.headers.keys.join(',')}',
    );

    // Prefetch the next queue song once this song's buffer is complete, so
    // prefetch never competes with the active download for bandwidth.
    unawaited(_prefetchNextAfterDownload(song, source));

    // Let processing-state events queued while the old source was stopping or
    // while the new one was loading (including a stale "completed") drain
    // before completion is armed for the new source.
    await Future<void>.delayed(Duration.zero);
    if (_disposed || token != _playToken) return;
    _completionArmed = true;

    if (_shouldPlay) {
      _recordPlayback(song);
      unawaited(_player.play());
    }
    // The radio's first page starts only after playback has been kicked off,
    // so it never competes with the manifest resolve or delays the song.
    _autoplay.onSongStarted(song);
  }

  /// Waits for [source]'s download to settle, then prefetches the next queue
  /// song if the buffer completed. A failed download skips the prefetch.
  Future<void> _prefetchNextAfterDownload(
    Song current,
    YoutubeAudioSource source,
  ) async {
    if (!source.isDownloadComplete) {
      await source.downloadSettled;
    }
    if (_disposed || source.isClosed || !identical(_activeSource, source)) {
      return;
    }
    if (!source.isDownloadComplete) {
      debugLog(
        '[Playback] prefetch skipped video=${current.id} '
        'reason=current-download-incomplete',
      );
      return;
    }
    _prefetchNextSong(current);
  }

  /// Builds a playback source. The caller publishes it after it is set.
  YoutubeAudioSource _createSource(Song song, ResolvedAudioStream resolved) {
    final excludedVideoIds = <String>{resolved.videoId};
    return YoutubeAudioSource(
      provider: _youtubeService,
      resolved: resolved,
      resolveAlternate: () async {
        final alternate = await _resolveAlternate(
          song,
          excludeVideoIds: {...excludedVideoIds},
        );
        if (alternate != null) excludedVideoIds.add(alternate.videoId);
        return alternate;
      },
    );
  }

  Future<ResolvedAudioStream?> _resolveAlternate(
    Song song, {
    Set<String> excludeVideoIds = const {},
  }) async {
    try {
      return await _youtubeService.resolveAlternateStream(
        song,
        excludeVideoIds: excludeVideoIds,
      );
    } catch (error, stackTrace) {
      debugPrint(
        'Alternate upload lookup failed for ${song.id}: '
        '${error.runtimeType}: $error\n$stackTrace',
      );
      return null;
    }
  }

  Future<void> _recoverFromExpiredStream(
    just_audio.PlayerException error,
  ) async {
    if (_disposed || _loading || _recovering || _replacingSource) return;
    if (!_sourceLoaded) {
      // A load in progress or a deliberately stopped source reports errors
      // that belong to the lifecycle, not to the current song's stream.
      debugLog(
        '[Playback] recovery ignored video=${_currentSong?.id} '
        'reason=no-active-source',
      );
      return;
    }
    if (_activeSource?.isClosed ?? false) {
      debugLog(
        '[Playback] recovery ignored video=${_currentSong?.id} '
        'reason=source-cancelled',
      );
      return;
    }

    final song = _currentSong;
    if (song == null) return;

    if (_retriedStream) {
      _emitError(_mapPlaybackError(error));
      return;
    }

    _retriedStream = true;
    _recovering = true;
    final token = _playToken;
    final position = _player.position;
    debugLog(
      '[Playback] recovery start video=${song.id} '
      'error=${error.code}: ${error.message}',
    );

    try {
      final resolved = await _resolveStream(
        song,
        forceRefresh: true,
        path: 'recovery',
      );
      if (_disposed || token != _playToken) return;

      final previous = _activeSource;
      final pending = _loadingSource;
      if (pending != null) {
        _loadingSource = null;
        await pending.shutdown('replaced');
      }
      if (previous != null) {
        _activeSource = null;
        await previous.shutdown('recovered');
      }
      final source = _createSource(song, resolved);
      _loadingSource = source;
      _replacingSource = true;
      try {
        await _player.setAudioSource(source, initialPosition: position);
      } catch (sourceError) {
        if (identical(_loadingSource, source)) _loadingSource = null;
        await source.shutdown('recovery-failed');
        rethrow;
      } finally {
        _replacingSource = false;
      }
      if (_disposed || token != _playToken) {
        if (identical(_loadingSource, source)) _loadingSource = null;
        await source.shutdown('stale');
        return;
      }
      if (identical(_loadingSource, source)) _loadingSource = null;
      _activeSource = source;
      _sourceLoaded = true;
      _consecutiveFailures = 0;
      debugLog(
        '[Playback] recovery done video=${song.id} '
        'session=${source.sessionId} client=${resolved.clientLabel}',
      );

      await Future<void>.delayed(Duration.zero);
      if (_disposed || token != _playToken) return;
      _completionArmed = true;
      if (_shouldPlay) unawaited(_player.play());
    } catch (error, stackTrace) {
      if (_disposed || token != _playToken) return;
      if (error is AudioStreamCancelledException) {
        debugLog('[Playback] recovery cancelled video=${song.id}');
        return;
      }
      debugPrint(
        'Playback recovery failed: ${error.runtimeType}: $error\n$stackTrace',
      );
      _emitError(_mapPlaybackError(error));
      // The re-resolve did not help, so treat this like any other unavailable
      // song: notify the user and move on.
      await _skipUnavailable(cause: error);
    } finally {
      _recovering = false;
    }
  }

  void _handlePlayerError(just_audio.PlayerException error) {
    debugLog(
      '[Playback] player-error code=${error.code} message=${error.message} '
      'index=${error.index} replacing=$_replacingSource',
    );
    if (_disposed) return;
    if (_replacingSource) return;
    unawaited(_recoverFromExpiredStream(error));
  }

  void _setCurrentSong(Song? song) {
    _currentSong = song;
    _preResolvedSongId = null;
    _prefetchAttemptedNextId = null;
    if (!_currentSongController.isClosed) {
      _currentSongController.add(song);
    }
  }

  void _emitError(YoutubeServiceException error) {
    if (!_errorController.isClosed) _errorController.add(error);
  }

  void _emitNotice(String message) {
    _noticeSequence++;
    if (!_noticeController.isClosed) {
      _noticeController.add(PlaybackNotice(message, _noticeSequence));
    }
  }

  void _emitProcessingState(AudioProcessingState state) {
    if (_disposed || _processingState == state) return;
    _processingState = state;
    if (!_processingController.isClosed) {
      _processingController.add(state);
    }
  }

  AudioProcessingState _mapProcessingState(just_audio.ProcessingState state) {
    return switch (state) {
      just_audio.ProcessingState.idle => AudioProcessingState.idle,
      just_audio.ProcessingState.loading => AudioProcessingState.loading,
      just_audio.ProcessingState.buffering => AudioProcessingState.buffering,
      just_audio.ProcessingState.ready => AudioProcessingState.ready,
      just_audio.ProcessingState.completed => AudioProcessingState.completed,
    };
  }

  YoutubeServiceException _mapPlaybackError(Object error) {
    debugPrint('Mapping playback error: ${error.runtimeType}: $error');

    if (error is YoutubeServiceException) return error;
    if (error is SocketException ||
        error is HttpException ||
        error is TlsException ||
        error is TimeoutException) {
      return const NoNetworkException();
    }

    final message = error is just_audio.PlayerException
        ? (error.message ?? '')
        : error.toString();
    final lower = message.toLowerCase();

    if (lower.contains('socket') ||
        lower.contains('host lookup') ||
        lower.contains('network is unreachable') ||
        lower.contains('connection refused') ||
        lower.contains('connection reset') ||
        lower.contains('connection closed') ||
        lower.contains('timed out')) {
      return const NoNetworkException();
    }

    if (lower.contains('403') || lower.contains('forbidden')) {
      return StreamResolveException(
        'The audio stream was rejected by YouTube (HTTP 403). '
        '${error.runtimeType}: $message',
      );
    }

    final details = error is just_audio.PlayerException
        ? 'PlayerException(code=${error.code}): $message'
        : '${error.runtimeType}: $message';
    return StreamResolveException('Audio playback failed ($details).');
  }

  /// Stops playback, releases the player, and closes all streams.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _playToken++;
    _shouldPlay = false;

    await _errorSubscription.cancel();
    await _processingSubscription.cancel();
    await _positionSubscription.cancel();
    await _interruptionSubscription?.cancel();
    await _becomingNoisySubscription?.cancel();
    final loading = _loadingSource;
    _loadingSource = null;
    if (loading != null) await loading.shutdown('disposed');
    final active = _activeSource;
    _activeSource = null;
    if (active != null) await active.shutdown('disposed');
    await _player.dispose();
    _ytMusicRadio.dispose();
    await _currentSongController.close();
    await _errorController.close();
    await _noticeController.close();
    await _queueController.close();
    await _queueEndedController.close();
    await _preparingController.close();
    await _processingController.close();
  }
}
