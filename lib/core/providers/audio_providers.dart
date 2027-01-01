import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/audio/audio_service.dart';
import '../../data/audio/playback_queue.dart';
import '../../data/youtube/youtube_exceptions.dart';
import '../../domain/models/song.dart';
import 'history_providers.dart';
import 'storage_providers.dart';
import 'youtube_providers.dart';

/// App-wide audio player. UI code should depend on this provider only.
final audioPlayerServiceProvider = Provider<AudioPlayerService>((ref) {
  Future<void> recordPlayback(Song song) async {
    try {
      await ref.read(historyRepositoryProvider).addEntry(song);
      ref.read(playbackCounterProvider.notifier).increment();
    } catch (error) {
      debugPrint('History record skipped for ${song.id}: $error');
    }
  }

  final youtubeService = ref.watch(youtubeServiceProvider);
  final settingsRepository = ref.read(settingsRepositoryProvider);
  final service = AudioPlayerService(
    youtubeService: youtubeService,
    onPlaybackStarted: recordPlayback,
    loadContentLanguage: () async =>
        (await settingsRepository.getSettings()).contentLanguage,
  );
  ref.onDispose(() => unawaited(service.dispose()));
  return service;
});

final audioPositionProvider = StreamProvider<Duration>((ref) {
  return ref.watch(audioPlayerServiceProvider).positionStream;
});

final audioDurationProvider = StreamProvider<Duration?>((ref) {
  return ref.watch(audioPlayerServiceProvider).durationStream;
});

final audioPlayingProvider = StreamProvider<bool>((ref) {
  return ref.watch(audioPlayerServiceProvider).playingStream;
});

final audioProcessingStateProvider = StreamProvider<AudioProcessingState>((
  ref,
) {
  return ref.watch(audioPlayerServiceProvider).processingStateStream;
});

final audioCurrentSongProvider = StreamProvider<Song?>((ref) {
  return ref.watch(audioPlayerServiceProvider).currentSongStream;
});

/// The playback queue, current index, shuffle and repeat mode.
final audioQueueProvider = StreamProvider<QueueSnapshot>((ref) {
  return ref.watch(audioPlayerServiceProvider).queueStream;
});

/// Whether playback is waiting for related songs before it can continue.
final audioPreparingProvider = StreamProvider<bool>((ref) {
  return ref.watch(audioPlayerServiceProvider).preparingStream;
});

final audioPlaybackErrorProvider = StreamProvider<YoutubeServiceException>((
  ref,
) {
  return ref.watch(audioPlayerServiceProvider).errorStream;
});

/// Short playback notices, such as "Song unavailable, skipping".
final audioNoticeProvider = StreamProvider<PlaybackNotice>((ref) {
  return ref.watch(audioPlayerServiceProvider).noticeStream;
});
