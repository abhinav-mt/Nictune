import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/repositories/local_history_repository.dart';
import '../../data/repositories/local_likes_repository.dart';
import '../../data/repositories/local_playlist_repository.dart';
import '../../data/repositories/local_queue_repository.dart';
import '../../data/repositories/local_settings_repository.dart';
import '../../data/storage/channel_language_learner.dart';
import '../../data/storage/hive_storage.dart';
import '../../data/storage/song_store.dart';
import '../../domain/repositories/history_repository.dart';
import '../../domain/repositories/likes_repository.dart';
import '../../domain/repositories/playlist_repository.dart';
import '../../domain/repositories/queue_repository.dart';
import '../../domain/repositories/settings_repository.dart';

/// Shared store for complete song metadata. Opens its box lazily.
final songStoreProvider = Provider<SongStore>((ref) {
  return SongStore.lazy(HiveBoxes.songs);
});

/// Learned channel -> language counts shared by Home, search and radio.
final channelLanguageLearnerProvider = Provider<ChannelLanguageLearner>((ref) {
  final learner = ChannelLanguageLearner();
  unawaited(learner.ensureLoaded());
  ref.onDispose(learner.dispose);
  return learner;
});

/// UI and feature code depend on this interface, not the Hive implementation.
final playlistRepositoryProvider = Provider<PlaylistRepository>((ref) {
  return LocalPlaylistRepository(
    boxName: HiveBoxes.playlists,
    songStore: ref.watch(songStoreProvider),
  );
});

/// UI and feature code depend on this interface, not the Hive implementation.
final likesRepositoryProvider = Provider<LikesRepository>((ref) {
  return LocalLikesRepository(
    boxName: HiveBoxes.likes,
    songStore: ref.watch(songStoreProvider),
  );
});

/// UI and feature code depend on this interface, not the Hive implementation.
final historyRepositoryProvider = Provider<HistoryRepository>((ref) {
  return LocalHistoryRepository(
    boxName: HiveBoxes.history,
    songStore: ref.watch(songStoreProvider),
  );
});

/// Settings are opened before `runApp` because routing and language need them
/// synchronously on the first frame.
final settingsRepositoryProvider = Provider<SettingsRepository>((ref) {
  return LocalSettingsRepository(settingsBox: hiveBox(HiveBoxes.settings));
});

/// UI and feature code depend on this interface, not the Hive implementation.
final queueRepositoryProvider = Provider<QueueRepository>((ref) {
  return LocalQueueRepository(boxName: HiveBoxes.queue);
});
