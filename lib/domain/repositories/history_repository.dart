import '../models/song.dart';

/// Snapshot of a removed history entry, enough to put it back in place.
class RemovedHistoryEntry {
  const RemovedHistoryEntry({required this.songId, required this.playedAt});

  final String songId;
  final DateTime playedAt;
}

/// Persistence contract for listening history.
///
/// Implementations must store the full [Song] metadata with each entry so
/// recent-history lists render without re-fetching from YouTube.
abstract interface class HistoryRepository {
  /// Records a play of [song], storing its full metadata.
  Future<void> addEntry(Song song);

  /// Returns the most recently played songs, newest first.
  Future<List<Song>> getRecent({int limit = 50});

  /// Emits the most recently played songs immediately, newest first, then
  /// whenever history changes.
  Stream<List<Song>> watchRecent({int limit = 50});

  /// Removes every history entry for [songId] and returns the newest removed
  /// entry so [restoreEntry] can put it back in the same position.
  ///
  /// Returns `null` when [songId] had no history entries.
  Future<RemovedHistoryEntry?> removeSong(String songId);

  /// Restores a previously removed entry at its original position.
  Future<void> restoreEntry(RemovedHistoryEntry entry);

  Future<void> clear();
}

/// Optional capability exposing when each song was last played.
///
/// Kept separate from [HistoryRepository] so lightweight test doubles do not
/// need to implement it; radio autoplay uses it for recency down-weighting.
abstract interface class RecentPlayTimes {
  /// Maps song id to its most recent play time, keeping the [limit] newest.
  Future<Map<String, DateTime>> getRecentPlayTimes({int limit = 200});
}
