import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/audio_providers.dart';
import '../../core/providers/storage_providers.dart';
import '../../core/providers/youtube_providers.dart';
import '../../core/utils/debug_log.dart';
import '../../core/utils/startup_gate.dart';
import '../../data/audio/audio_service.dart' as audio;
import '../../data/audio/playback_queue.dart';
import '../../domain/models/app_settings.dart';
import '../../domain/models/queue_state.dart';
import '../../domain/models/song.dart';

/// Player states exposed to the UI.
enum PlayerProcessingState { idle, loading, buffering, ready, completed }

/// A single snapshot of the player for the UI to render.
@immutable
class PlayerState {
  const PlayerState({
    this.song,
    this.playing = false,
    this.processingState = PlayerProcessingState.idle,
    this.position = Duration.zero,
    this.duration,
    this.queue = const [],
    this.currentIndex = -1,
    this.shuffle = false,
    this.repeatMode = RepeatMode.off,
    this.preparing = false,
    this.autoplayIds = const {},
  });

  /// The song currently loaded, or `null` when nothing is loaded.
  final Song? song;

  /// Whether playback is intended to be running.
  final bool playing;

  /// Loading, buffering, ready, and completed states.
  final PlayerProcessingState processingState;

  /// Current playback position.
  final Duration position;

  /// Total duration, or `null` until the stream metadata is loaded.
  final Duration? duration;

  /// Songs in playback order.
  final List<Song> queue;

  /// Index of [song] inside [queue], or -1 when nothing is selected.
  final int currentIndex;

  /// Whether shuffle is enabled.
  final bool shuffle;

  /// Off, repeat-all, or repeat-one.
  final RepeatMode repeatMode;

  /// Whether playback is waiting for related songs before it can continue.
  final bool preparing;

  /// IDs of queue entries added by autoplay/radio instead of the user.
  final Set<String> autoplayIds;

  bool get hasSong => song != null;

  bool get isLoading =>
      preparing ||
      processingState == PlayerProcessingState.loading ||
      processingState == PlayerProcessingState.buffering;

  bool get hasNext => currentIndex >= 0 && currentIndex < queue.length - 1;

  bool get hasPrevious => currentIndex > 0;

  /// Progress from 0 to 1, or 0 when the duration is not known yet.
  double get progress {
    final total = duration?.inMilliseconds ?? 0;
    if (total <= 0) return 0;
    return (position.inMilliseconds / total).clamp(0.0, 1.0);
  }

  static const Object _unset = Object();

  PlayerState copyWith({
    Song? song,
    bool? playing,
    PlayerProcessingState? processingState,
    Duration? position,
    Object? duration = _unset,
    List<Song>? queue,
    int? currentIndex,
    bool? shuffle,
    RepeatMode? repeatMode,
    bool? preparing,
    Set<String>? autoplayIds,
  }) {
    return PlayerState(
      song: song ?? this.song,
      playing: playing ?? this.playing,
      processingState: processingState ?? this.processingState,
      position: position ?? this.position,
      duration: identical(duration, _unset)
          ? this.duration
          : duration as Duration?,
      queue: queue ?? this.queue,
      currentIndex: currentIndex ?? this.currentIndex,
      shuffle: shuffle ?? this.shuffle,
      repeatMode: repeatMode ?? this.repeatMode,
      preparing: preparing ?? this.preparing,
      autoplayIds: autoplayIds ?? this.autoplayIds,
    );
  }
}

/// App-wide player state built on the audio service streams.
final playerProvider = NotifierProvider<PlayerNotifier, PlayerState>(
  PlayerNotifier.new,
);

class PlayerNotifier extends Notifier<PlayerState> {
  bool _disposed = false;
  bool _restoreCompleted = false;
  bool _storageAvailable = true;

  @override
  PlayerState build() {
    final service = ref.read(audioPlayerServiceProvider);
    ref.onDispose(() => _disposed = true);

    ref.listen(audioCurrentSongProvider, (previous, next) {
      if (!next.hasValue) return;

      final song = next.value;
      if (song == null) {
        if (state.song != null) {
          // Keep the queue and preferences available after playback stops.
          state = PlayerState(
            queue: state.queue,
            currentIndex: state.currentIndex,
            shuffle: state.shuffle,
            repeatMode: state.repeatMode,
            autoplayIds: state.autoplayIds,
          );
        }
        return;
      }

      if (song != state.song) {
        state = state.copyWith(
          song: song,
          // A restored queue has a song but no stream yet: it is idle/paused
          // (play icon), not loading. Real starts emit `loading` explicitly
          // from the audio service; a tap also sets it synchronously in
          // playSong above.
          processingState: PlayerProcessingState.idle,
          position: Duration.zero,
          duration: song.duration > Duration.zero ? song.duration : null,
        );
      }
    });

    ref.listen(audioPlayingProvider, (previous, next) {
      if (!next.hasValue) return;

      final playing = next.value;
      if (playing != null && playing != state.playing) {
        state = state.copyWith(playing: playing);
      }
    });

    ref.listen(audioProcessingStateProvider, (previous, next) {
      if (!next.hasValue) return;

      final processing = next.value;
      if (processing == null) return;

      final mapped = _mapProcessingState(processing);
      if (mapped != state.processingState) {
        state = state.copyWith(processingState: mapped);
      }
    });

    ref.listen(audioPositionProvider, (previous, next) {
      if (!next.hasValue) return;

      final position = next.value;
      if (position != null && position != state.position) {
        state = state.copyWith(position: position);
      }
    });

    ref.listen(audioDurationProvider, (previous, next) {
      if (!next.hasValue) return;

      final duration = next.value;
      if (duration != state.duration) {
        state = state.copyWith(duration: duration);
      }
    });

    ref.listen(audioQueueProvider, (previous, next) {
      if (!next.hasValue) return;

      final queue = next.value;
      if (queue == null) return;

      state = state.copyWith(
        queue: queue.queue,
        currentIndex: queue.currentIndex,
        shuffle: queue.shuffle,
        repeatMode: queue.repeatMode,
        autoplayIds: queue.autoplayIds,
      );
      if (_restoreCompleted) _schedulePersist(queue);
    });

    ref.listen(audioPreparingProvider, (previous, next) {
      if (!next.hasValue) return;

      final preparing = next.value;
      if (preparing != null && preparing != state.preparing) {
        state = state.copyWith(preparing: preparing);
      }
    });

    unawaited(_restore());

    final initialSong = service.currentSong;
    final queue = service.queueSnapshot;
    return PlayerState(
      song: initialSong,
      duration: initialSong != null && initialSong.duration > Duration.zero
          ? initialSong.duration
          : null,
      queue: queue.queue,
      currentIndex: queue.currentIndex,
      shuffle: queue.shuffle,
      repeatMode: queue.repeatMode,
      autoplayIds: queue.autoplayIds,
    );
  }

  /// Restores the last queue paused, without resolving or auto-playing.
  Future<void> _restore() async {
    // Queue restore is deliberately post-first-frame work in the real app.
    await StartupGate.firstFrameOrImmediate;
    if (_disposed) return;
    final restoreWatch = Stopwatch()..start();
    try {
      final service = ref.read(audioPlayerServiceProvider);
      final settings = await ref.read(settingsRepositoryProvider).getSettings();
      final saved = await ref.read(queueRepositoryProvider).load();
      if (_disposed) return;

      // If the user already started something, do not overwrite it.
      if (service.currentSong != null ||
          service.queueSnapshot.queue.isNotEmpty) {
        _restoreCompleted = true;
        _schedulePersist(service.queueSnapshot);
        return;
      }

      if (saved == null || saved.songIds.isEmpty) {
        await service.setShuffle(settings.shuffle);
        await service.setRepeatMode(settings.repeatMode);
        _restoreCompleted = true;
        return;
      }

      final songStore = ref.read(songStoreProvider);
      final songs = <Song>[];
      final originalIndexes = <int>[];
      for (var i = 0; i < saved.songIds.length; i++) {
        final song = await songStore.getByIdAsync(saved.songIds[i]);
        if (song != null) {
          songs.add(song);
          originalIndexes.add(i);
        }
      }
      if (_disposed) return;

      if (songs.isEmpty) {
        await service.setShuffle(settings.shuffle);
        await service.setRepeatMode(settings.repeatMode);
        _restoreCompleted = true;
        return;
      }

      var currentIndex = originalIndexes.indexOf(saved.currentIndex);
      if (currentIndex < 0) currentIndex = 0;

      await service.restoreQueue(
        songs,
        currentIndex: currentIndex,
        shuffle: settings.shuffle,
        repeatMode: settings.repeatMode,
        position: saved.position,
      );
      _restoreCompleted = true;
    } catch (_) {
      // Storage is unavailable (for example in widget tests). Playback still
      // works, it just will not restore or persist.
      _storageAvailable = false;
      _restoreCompleted = true;
      debugPrint('Queue restore skipped: local storage unavailable.');
    } finally {
      StartupTimings.log(
        'queue-restore ${restoreWatch.elapsedMilliseconds}ms',
      );
    }
  }

  Future<void> _persistQueue(QueueSnapshot queue) async {
    if (!_storageAvailable) return;
    try {
      final songStore = ref.read(songStoreProvider);
      for (final song in queue.queue) {
        if (_savedSongIds.contains(song.id)) continue;
        await songStore.save(song);
        _savedSongIds.add(song.id);
      }
      await ref
          .read(queueRepositoryProvider)
          .save(
            QueueState(
              songIds: queue.queue
                  .map((song) => song.id)
                  .toList(growable: false),
              currentIndex: queue.currentIndex,
            ),
          );
    } catch (_) {
      _storageAvailable = false;
      debugPrint('Queue persist skipped: local storage unavailable.');
    }
  }

  QueueSnapshot? _pendingPersist;
  bool _persisting = false;
  final Set<String> _savedSongIds = {};

  /// Serializes queue writes so a fast auto-advance cannot leave an older
  /// snapshot as the last one written.
  void _schedulePersist(QueueSnapshot queue) {
    _pendingPersist = queue;
    if (_persisting) return;
    unawaited(_drainPersist());
  }

  Future<void> _drainPersist() async {
    _persisting = true;
    try {
      while (_pendingPersist != null) {
        final queue = _pendingPersist!;
        _pendingPersist = null;
        await _persistQueue(queue);
      }
    } finally {
      _persisting = false;
    }
  }

  Future<void> _saveSettings({bool? shuffle, RepeatMode? repeatMode}) async {
    if (!_storageAvailable) return;
    try {
      final repository = ref.read(settingsRepositoryProvider);
      final current = await repository.getSettings();
      await repository.save(
        current.copyWith(shuffle: shuffle, repeatMode: repeatMode),
      );
    } catch (_) {
      _storageAvailable = false;
      debugPrint('Settings persist skipped: local storage unavailable.');
    }
  }

  /// Resolves a fresh stream for [song] and starts playback.
  ///
  /// When [context] is provided, the rest of that list becomes the queue.
  /// With [autoplayRelated], the context is ignored and related songs are
  /// appended in the background instead.
  Future<void> playSong(
    Song song, {
    List<Song>? context,
    int? index,
    bool autoplayRelated = false,
  }) {
    // Update the mini player / Now Playing immediately on tap so the new song
    // and its loading spinner are visible before any network or player work.
    state = state.copyWith(
      song: song,
      processingState: PlayerProcessingState.loading,
      position: Duration.zero,
      duration: song.duration > Duration.zero ? song.duration : null,
    );
    return ref
        .read(audioPlayerServiceProvider)
        .playSong(
          song,
          context: context,
          index: index,
          autoplayRelated: autoplayRelated,
        );
  }

  /// Starts resolving [song] from a press-down/start event so the manifest is
  /// ready by the time the tap completes.
  void preResolve(Song song) {
    // Only real YouTube video ids (11 URL-safe characters) can be resolved;
    // skipping anything else avoids pointless requests from placeholder rows.
    if (!RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(song.id)) return;
    final service = ref.read(youtubeServiceProvider);
    unawaited(
      service
          .resolvePlaybackAudio(song.id)
          .then<void>(
            (_) {},
            onError: (Object error, StackTrace stackTrace) {
              // Best effort only: the song resolves normally when it starts.
              debugLog(
                '[Playback] pre-resolve failed video=${song.id}: $error',
              );
            },
          ),
    );
  }

  /// Pauses or resumes the current song.
  Future<void> togglePlayPause() {
    final service = ref.read(audioPlayerServiceProvider);
    if (state.song == null) return Future.value();
    return state.playing ? service.pause() : service.resume();
  }

  /// Seeks to [position], clamped by the audio service.
  Future<void> seek(Duration position) {
    return ref.read(audioPlayerServiceProvider).seek(position);
  }

  Future<void> next() => ref.read(audioPlayerServiceProvider).next();

  Future<void> previous() => ref.read(audioPlayerServiceProvider).previous();

  Future<void> addToQueue(Song song) =>
      ref.read(audioPlayerServiceProvider).addToQueue(song);

  Future<void> playNext(Song song) =>
      ref.read(audioPlayerServiceProvider).playNext(song);

  Future<void> removeFromQueue(int index) =>
      ref.read(audioPlayerServiceProvider).removeAt(index);

  Future<void> reorderQueue(int oldIndex, int newIndex) =>
      ref.read(audioPlayerServiceProvider).reorder(oldIndex, newIndex);

  /// Jumps to a queue entry and starts playing it.
  Future<void> jumpTo(int index) =>
      ref.read(audioPlayerServiceProvider).jumpTo(index);

  /// Removes everything after the current song.
  Future<void> clearUpcoming() =>
      ref.read(audioPlayerServiceProvider).clearUpcoming();

  /// Restores a removed queue entry, used by the Undo snackbar.
  Future<void> insertInQueue(int index, Song song, {bool autoplay = false}) =>
      ref
          .read(audioPlayerServiceProvider)
          .insertInQueue(index, song, autoplay: autoplay);

  Future<void> setShuffle(bool enabled) async {
    await ref.read(audioPlayerServiceProvider).setShuffle(enabled);
    await _saveSettings(shuffle: enabled);
  }

  Future<void> toggleShuffle() => setShuffle(!state.shuffle);

  Future<void> setRepeatMode(RepeatMode repeatMode) async {
    await ref.read(audioPlayerServiceProvider).setRepeatMode(repeatMode);
    await _saveSettings(repeatMode: repeatMode);
  }

  /// Cycles repeat off -> all -> one -> off.
  Future<void> cycleRepeatMode() {
    final next = switch (state.repeatMode) {
      RepeatMode.off => RepeatMode.all,
      RepeatMode.all => RepeatMode.one,
      RepeatMode.one => RepeatMode.off,
    };
    return setRepeatMode(next);
  }
}

PlayerProcessingState _mapProcessingState(audio.AudioProcessingState state) {
  return switch (state) {
    audio.AudioProcessingState.idle => PlayerProcessingState.idle,
    audio.AudioProcessingState.loading => PlayerProcessingState.loading,
    audio.AudioProcessingState.buffering => PlayerProcessingState.buffering,
    audio.AudioProcessingState.ready => PlayerProcessingState.ready,
    audio.AudioProcessingState.completed => PlayerProcessingState.completed,
  };
}
