import 'dart:async';

import 'package:audio_service/audio_service.dart';

import '../../domain/models/song.dart';
import 'audio_service.dart' as player;

/// Bridges [player.AudioPlayerService] to the Android media notification and
/// lock screen.
///
/// The player's public API is untouched: this handler only mirrors playback
/// state out to the platform and forwards media button commands back into the
/// service.
class NictuneAudioHandler extends BaseAudioHandler with SeekHandler {
  NictuneAudioHandler(this._service) {
    _songSubscription = _service.currentSongStream.listen(_handleSong);
    _playingSubscription = _service.playingStream.listen(_handlePlaying);
    _processingSubscription = _service.processingStateStream.listen(
      _handleProcessing,
    );
    _positionSubscription = _service.positionStream.listen(_handlePosition);
    _queueEndedSubscription = _service.queueEndedStream.listen(
      (_) => unawaited(stop()),
    );
  }

  final player.AudioPlayerService _service;

  late final StreamSubscription<Song?> _songSubscription;
  late final StreamSubscription<bool> _playingSubscription;
  late final StreamSubscription<player.AudioProcessingState>
  _processingSubscription;
  late final StreamSubscription<Duration> _positionSubscription;
  late final StreamSubscription<void> _queueEndedSubscription;

  static const List<MediaControl> _playControls = [
    MediaControl.skipToPrevious,
    MediaControl.play,
    MediaControl.skipToNext,
  ];

  static const List<MediaControl> _pauseControls = [
    MediaControl.skipToPrevious,
    MediaControl.pause,
    MediaControl.skipToNext,
  ];

  static const List<int> _compactActions = [0, 1, 2];

  Duration _lastPosition = Duration.zero;
  player.AudioProcessingState _lastProcessing =
      player.AudioProcessingState.idle;
  bool _lastPlaying = false;

  /// De-duplicates concurrent stop requests (task removal, lifecycle detach,
  /// notification dismissal) so the platform session is only torn down once.
  Future<void>? _stopInFlight;

  @override
  Future<void> play() => _service.resume();

  @override
  Future<void> pause() => _service.pause();

  @override
  Future<void> seek(Duration position) async {
    await _service.seek(position);
    _lastPosition = position;
    _broadcast(updatePosition: position);
  }

  @override
  Future<void> skipToNext() => _service.next();

  @override
  Future<void> skipToPrevious() => _service.previous();

  @override
  Future<void> stop() {
    final inFlight = _stopInFlight;
    if (inFlight != null) return inFlight;

    final future = _stop();
    _stopInFlight = future;
    return future.whenComplete(() {
      if (identical(_stopInFlight, future)) _stopInFlight = null;
    });
  }

  Future<void> _stop() async {
    try {
      // Stops and releases the platform player. The service also clears the
      // current song, which resets the in-app player state so the mini player
      // disappears.
      await _service.stop();
    } finally {
      _lastPosition = Duration.zero;
      _lastPlaying = false;
      _lastProcessing = player.AudioProcessingState.idle;

      playbackState.add(
        playbackState.value.copyWith(
          processingState: AudioProcessingState.idle,
          playing: false,
          controls: _playControls,
          updatePosition: Duration.zero,
        ),
      );
      mediaItem.add(null);

      // Ends the foreground service and releases the platform MediaSession so
      // the notification, lock-screen card, and quick-settings media card all
      // disappear.
      await super.stop();
    }
  }

  /// The task was swiped away from recents. Always tear playback down, whether
  /// it was playing or paused.
  @override
  Future<void> onTaskRemoved() => stop();

  /// The notification was swiped away while paused. Treat it as a full stop.
  @override
  Future<void> onNotificationDeleted() => stop();

  void _handleSong(Song? song) {
    _lastPosition = Duration.zero;

    if (song == null) {
      mediaItem.add(null);
      _broadcast(updatePosition: Duration.zero);
      return;
    }

    mediaItem.add(
      MediaItem(
        id: song.id,
        title: song.title,
        artist: song.artist,
        duration: song.duration,
        artUri: _artUri(song.thumbnailUrl),
      ),
    );
    _broadcast(updatePosition: Duration.zero);
  }

  void _handlePlaying(bool playing) {
    _lastPlaying = playing;
    _broadcast();
  }

  void _handleProcessing(player.AudioProcessingState state) {
    _lastProcessing = state;
    _broadcast();
    // The audio service owns auto-advance and emits queueEndedStream when the
    // queue is finished, which triggers the full teardown below.
  }

  void _handlePosition(Duration position) {
    // The notification extrapolates the position from the last update, so
    // tracking the latest value is enough to broadcast on state changes.
    _lastPosition = position;
  }

  void _broadcast({Duration? updatePosition}) {
    final playing = _lastPlaying;
    playbackState.add(
      playbackState.value.copyWith(
        processingState: _mapProcessing(_lastProcessing),
        playing: playing,
        controls: playing ? _pauseControls : _playControls,
        androidCompactActionIndices: _compactActions,
        systemActions: const {MediaAction.seek},
        updatePosition: updatePosition ?? _lastPosition,
      ),
    );
  }

  AudioProcessingState _mapProcessing(player.AudioProcessingState state) {
    return switch (state) {
      player.AudioProcessingState.idle => AudioProcessingState.idle,
      player.AudioProcessingState.loading => AudioProcessingState.loading,
      player.AudioProcessingState.buffering => AudioProcessingState.buffering,
      player.AudioProcessingState.ready => AudioProcessingState.ready,
      player.AudioProcessingState.completed => AudioProcessingState.completed,
    };
  }

  Uri? _artUri(String url) {
    if (url.isEmpty) return null;
    final uri = Uri.tryParse(url);
    return uri != null && uri.hasScheme ? uri : null;
  }

  /// Releases the stream subscriptions. Called from [AudioPlayerService]'s
  /// owner when the app scope is disposed.
  Future<void> dispose() async {
    await _songSubscription.cancel();
    await _playingSubscription.cancel();
    await _processingSubscription.cancel();
    await _positionSubscription.cancel();
    await _queueEndedSubscription.cancel();
  }
}
