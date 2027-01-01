import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nictune/core/providers/audio_providers.dart';
import 'package:nictune/data/audio/audio_service.dart';
import 'package:nictune/data/audio/playback_queue.dart';
import 'package:nictune/data/youtube/youtube_exceptions.dart';
import 'package:nictune/domain/models/app_settings.dart';
import 'package:nictune/domain/models/song.dart';
import 'package:nictune/features/player/player_provider.dart';

const _song = Song(
  id: 'test-video-id',
  title: 'Test Song',
  artist: 'Test Artist',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);

const _nextSong = Song(
  id: 'next-video-id',
  title: 'Next Song',
  artist: 'Next Artist',
  thumbnailUrl: '',
  duration: Duration(minutes: 4),
);

const _sameDurationSong = Song(
  id: 'same-duration-id',
  title: 'Same Duration',
  artist: 'Same Artist',
  thumbnailUrl: '',
  duration: Duration(minutes: 4),
);

class _FakeAudioPlayerService implements AudioPlayerService {
  final StreamController<Song?> _currentSong =
      StreamController<Song?>.broadcast();
  final StreamController<Duration> _position =
      StreamController<Duration>.broadcast();
  final StreamController<Duration?> _duration =
      StreamController<Duration?>.broadcast();
  final StreamController<bool> _playing = StreamController<bool>.broadcast();
  final StreamController<AudioProcessingState> _processing =
      StreamController<AudioProcessingState>.broadcast();
  final StreamController<YoutubeServiceException> _errors =
      StreamController<YoutubeServiceException>.broadcast();
  final StreamController<PlaybackNotice> _notices =
      StreamController<PlaybackNotice>.broadcast();

  final PlaybackQueue _queue = PlaybackQueue();
  final StreamController<QueueSnapshot> _queueUpdates =
      StreamController<QueueSnapshot>.broadcast();
  final StreamController<void> _queueEnded = StreamController<void>.broadcast();

  Song? _song;
  bool _sourceLoaded = false;
  Completer<void>? resumeGate;

  @override
  Song? get currentSong => _song;

  @override
  int get consecutiveFailures => 0;

  @override
  QueueSnapshot get queueSnapshot => _queue.snapshot;

  @override
  Stream<QueueSnapshot> get queueStream async* {
    yield _queue.snapshot;
    yield* _queueUpdates.stream;
  }

  @override
  Stream<void> get queueEndedStream => _queueEnded.stream;

  @override
  Stream<bool> get preparingStream => const Stream<bool>.empty();

  @override
  Stream<Duration> get positionStream => _position.stream;

  @override
  Stream<Duration?> get durationStream => _duration.stream;

  @override
  Stream<bool> get playingStream => _playing.stream;

  @override
  Stream<AudioProcessingState> get processingStateStream => _processing.stream;

  @override
  Stream<Song?> get currentSongStream async* {
    yield _song;
    yield* _currentSong.stream;
  }

  @override
  Stream<YoutubeServiceException> get errorStream => _errors.stream;

  @override
  Stream<PlaybackNotice> get noticeStream => _notices.stream;

  void _emitQueue() {
    _queueUpdates.add(_queue.snapshot);
  }

  @override
  Future<void> playSong(
    Song song, {
    List<Song>? context,
    int? index,
    bool autoplayRelated = false,
  }) async {
    if (autoplayRelated || context == null || context.isEmpty) {
      _queue.setQueue([song]);
    } else {
      _queue.setQueue(context, startIndex: index ?? 0);
    }
    _emitQueue();
    await play(_queue.currentSong ?? song);
  }

  @override
  Future<void> play(Song song) async {
    _song = song;
    _sourceLoaded = true;
    _currentSong.add(song);

    // Let the song change settle before emitting the rest, matching the real
    // service where metadata arrives after the current song is set.
    await Future<void>.delayed(Duration.zero);

    _playing.add(true);
    _processing.add(AudioProcessingState.loading);
    _processing.add(AudioProcessingState.ready);
    _duration.add(song.duration);
    _position.add(Duration.zero);
    _position.add(const Duration(seconds: 30));
  }

  @override
  Future<void> next() async {
    final song = _queue.next();
    _emitQueue();
    if (song == null) {
      await stop();
      _queueEnded.add(null);
      return;
    }
    await play(song);
  }

  @override
  Future<void> previous() async {
    final song = _queue.previous();
    _emitQueue();
    if (song == null) {
      await seek(Duration.zero);
      return;
    }
    await play(song);
  }

  @override
  Future<void> addToQueue(Song song) async {
    _queue.addToQueue(song);
    _emitQueue();
  }

  @override
  Future<void> playNext(Song song) async {
    _queue.playNext(song);
    _emitQueue();
  }

  @override
  Future<void> removeAt(int index) async {
    _queue.removeAt(index);
    _emitQueue();
  }

  @override
  Future<void> reorder(int oldIndex, int newIndex) async {
    _queue.reorder(oldIndex, newIndex);
    _emitQueue();
  }

  @override
  Future<void> jumpTo(int index) async {
    final song = _queue.jumpTo(index);
    if (song == null) return;
    _emitQueue();
    await play(song);
  }

  @override
  Future<void> clearUpcoming() async {
    _queue.clearUpcoming();
    _emitQueue();
  }

  @override
  Future<void> insertInQueue(
    int index,
    Song song, {
    bool autoplay = false,
  }) async {
    _queue.insertAt(index, song, autoplay: autoplay);
    _emitQueue();
  }

  @override
  Future<void> setShuffle(bool enabled) async {
    _queue.setShuffle(enabled);
    _emitQueue();
  }

  @override
  Future<void> setRepeatMode(RepeatMode repeatMode) async {
    _queue.setRepeatMode(repeatMode);
    _emitQueue();
  }

  @override
  Future<void> restoreQueue(
    List<Song> songs, {
    required int currentIndex,
    required bool shuffle,
    required RepeatMode repeatMode,
    Duration? position,
  }) async {
    _queue.restore(
      songs,
      currentIndex: currentIndex,
      shuffle: shuffle,
      repeatMode: repeatMode,
    );
    _song = _queue.currentSong;
    _sourceLoaded = false;
    _currentSong.add(_song);
    _processing.add(AudioProcessingState.idle);
    _emitQueue();
  }

  @override
  Future<void> pause() async {
    _playing.add(false);
  }

  @override
  Future<void> resume() async {
    if (!_sourceLoaded) {
      _processing.add(AudioProcessingState.loading);
      final gate = resumeGate;
      if (gate != null) await gate.future;
      if (_song == null) return;
      _sourceLoaded = true;
      _playing.add(true);
      _processing.add(AudioProcessingState.ready);
      _duration.add(_song!.duration);
      _position.add(Duration.zero);
      return;
    }
    _playing.add(true);
  }

  @override
  Future<void> seek(Duration position) async {
    _position.add(position);
  }

  @override
  Future<void> stop() async {
    _song = null;
    _sourceLoaded = false;
    _currentSong.add(null);
  }

  @override
  Future<void> dispose() async {
    await _currentSong.close();
    await _position.close();
    await _duration.close();
    await _playing.close();
    await _processing.close();
    await _errors.close();
    await _queueUpdates.close();
    await _queueEnded.close();
  }
}

Future<void> _flush() => Future<void>.delayed(const Duration(milliseconds: 10));

void main() {
  test(
    'player provider mirrors audio service streams and forwards actions',
    () async {
      final fake = _FakeAudioPlayerService();
      addTearDown(fake.dispose);

      final container = ProviderContainer(
        overrides: [audioPlayerServiceProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      final subscription = container.listen(playerProvider, (_, __) {});
      addTearDown(subscription.close);

      expect(container.read(playerProvider).song, isNull);

      await container.read(playerProvider.notifier).playSong(_song);
      await _flush();

      var state = container.read(playerProvider);
      expect(state.song, _song);
      expect(state.playing, isTrue);
      expect(state.processingState, PlayerProcessingState.ready);
      expect(state.duration, const Duration(minutes: 3));
      expect(state.position, const Duration(seconds: 30));

      await container.read(playerProvider.notifier).togglePlayPause();
      await _flush();
      expect(container.read(playerProvider).playing, isFalse);

      await container
          .read(playerProvider.notifier)
          .seek(const Duration(seconds: 45));
      await _flush();
      expect(
        container.read(playerProvider).position,
        const Duration(seconds: 45),
      );

      await container.read(playerProvider.notifier).playSong(_nextSong);
      await _flush();

      state = container.read(playerProvider);
      expect(state.song, _nextSong);
      expect(state.duration, const Duration(minutes: 4));
      expect(state.position, const Duration(seconds: 30));

      // A different song with the same duration: the duration stream may not
      // re-emit, so the provider must seed it from the song metadata.
      await container.read(playerProvider.notifier).playSong(_sameDurationSong);
      await _flush();

      state = container.read(playerProvider);
      expect(state.song, _sameDurationSong);
      expect(state.duration, const Duration(minutes: 4));
      expect(state.position, const Duration(seconds: 30));
    },
  );

  test(
    'playSong shows the song and loading state immediately on tap',
    () async {
      final fake = _FakeAudioPlayerService();
      addTearDown(fake.dispose);

      final container = ProviderContainer(
        overrides: [audioPlayerServiceProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      final subscription = container.listen(playerProvider, (_, __) {});
      addTearDown(subscription.close);

      final pending = container
          .read(playerProvider.notifier)
          .playSong(_nextSong);
      final immediate = container.read(playerProvider);
      expect(immediate.song, _nextSong);
      expect(immediate.processingState, PlayerProcessingState.loading);
      expect(immediate.position, Duration.zero);
      expect(immediate.duration, const Duration(minutes: 4));

      await pending;
      await _flush();
      expect(container.read(playerProvider).song, _nextSong);
      expect(
        container.read(playerProvider).processingState,
        PlayerProcessingState.ready,
      );
    },
  );

  test(
    'a restored queue is paused (not loading) and play resolves with a spinner',
    () async {
      final fake = _FakeAudioPlayerService();
      addTearDown(fake.dispose);
      await fake.restoreQueue(
        [_song, _nextSong],
        currentIndex: 0,
        shuffle: false,
        repeatMode: RepeatMode.off,
        position: const Duration(seconds: 42),
      );
      await _flush();

      final container = ProviderContainer(
        overrides: [audioPlayerServiceProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      final subscription = container.listen(playerProvider, (_, __) {});
      addTearDown(subscription.close);
      await _flush();

      var state = container.read(playerProvider);
      expect(state.song, _song);
      expect(state.playing, isFalse);
      expect(state.processingState, PlayerProcessingState.idle);
      expect(state.isLoading, isFalse);
      expect(state.position, Duration.zero);

      // Tapping play on the restored song must show the loading spinner while
      // the stream resolves, then start playback.
      final gate = Completer<void>();
      fake.resumeGate = gate;
      final pending = container.read(playerProvider.notifier).togglePlayPause();
      await Future<void>.delayed(Duration.zero);

      state = container.read(playerProvider);
      expect(state.processingState, PlayerProcessingState.loading);
      expect(state.isLoading, isTrue);
      expect(state.playing, isFalse);

      gate.complete();
      await pending;
      await _flush();

      state = container.read(playerProvider);
      expect(state.playing, isTrue);
      expect(state.processingState, PlayerProcessingState.ready);
      expect(state.isLoading, isFalse);
    },
  );
}
