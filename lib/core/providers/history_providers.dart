import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/song.dart';
import '../../domain/repositories/history_repository.dart';
import 'storage_providers.dart';

/// How many songs the History tab shows. Matches the repository storage cap.
const int historyScreenLimit = 200;

/// Storage is optional so widget tests without Hive still render the UI.
final safeHistoryRepositoryProvider = Provider<HistoryRepository?>((ref) {
  try {
    return ref.watch(historyRepositoryProvider);
  } catch (error) {
    debugPrint('History storage unavailable: $error');
    return null;
  }
});

/// The most recently played songs, newest first. Updates live as songs start.
final recentHistoryProvider = StreamProvider<List<Song>>((ref) {
  final repository = ref.watch(safeHistoryRepositoryProvider);
  if (repository == null) return Stream.value(const []);
  return repository.watchRecent(limit: 10);
});

/// The full listening history for the History tab, newest first.
final historySongsProvider = StreamProvider<List<Song>>((ref) {
  final repository = ref.watch(safeHistoryRepositoryProvider);
  if (repository == null) return Stream.value(const []);
  return repository.watchRecent(limit: historyScreenLimit);
});

/// Clear action for the History tab.
final historyControllerProvider = Provider<HistoryController>((ref) {
  return HistoryController(ref.watch(safeHistoryRepositoryProvider));
});

class HistoryController {
  const HistoryController(this._repository);

  final HistoryRepository? _repository;

  /// Removes every listening-history entry.
  ///
  /// Returns `false` when storage failed or is unavailable.
  Future<bool> clear() async {
    final repository = _repository;
    if (repository == null) return false;

    try {
      await repository.clear();
      return true;
    } catch (error) {
      debugPrint('Clear history failed: $error');
      return false;
    }
  }

  /// Removes every history entry for [songId] and returns the undo snapshot.
  ///
  /// Returns `null` when storage failed, is unavailable, or nothing matched.
  Future<RemovedHistoryEntry?> removeSong(String songId) async {
    final repository = _repository;
    if (repository == null) return null;

    try {
      return await repository.removeSong(songId);
    } catch (error) {
      debugPrint('Remove from history failed: $error');
      return null;
    }
  }

  /// Restores a removed entry at its original position.
  ///
  /// Returns `false` when storage failed or is unavailable.
  Future<bool> restoreEntry(RemovedHistoryEntry entry) async {
    final repository = _repository;
    if (repository == null) return false;

    try {
      await repository.restoreEntry(entry);
      return true;
    } catch (error) {
      debugPrint('Restore history failed: $error');
      return false;
    }
  }
}

/// Increments whenever a song actually starts playing.
///
/// Recommendations use this to refresh after a few new plays without treating
/// queue restores or preloaded streams as listening history.
final playbackCounterProvider = NotifierProvider<PlaybackCounter, int>(
  PlaybackCounter.new,
);

class PlaybackCounter extends Notifier<int> {
  @override
  int build() => 0;

  void increment() => state = state + 1;
}
