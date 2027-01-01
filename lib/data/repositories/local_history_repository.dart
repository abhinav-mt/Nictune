import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive.dart';

import '../../domain/models/song.dart';
import '../../domain/repositories/history_repository.dart';
import '../storage/hive_storage.dart';
import '../storage/song_store.dart';

/// Hive-backed implementation of [HistoryRepository].
///
/// Each song has a single entry: replaying it removes the old entry and adds a
/// new one at the top, so recent lists show each song once in play order.
///
/// Older builds could leave duplicate entries behind. The first read (or the
/// first play) collapses them, and every reader dedupes by song ID before
/// applying its limit, so a ten-slot shelf always shows ten different songs.
class LocalHistoryRepository implements HistoryRepository, RecentPlayTimes {
  LocalHistoryRepository({
    Box<dynamic>? historyBox,
    String? boxName,
    required SongStore songStore,
  }) : assert(historyBox != null || boxName != null),
       _historyBox = historyBox,
       _boxName = boxName ?? HiveBoxes.history,
       _songStore = songStore;

  /// Maximum number of stored plays.
  static const int maxEntries = 200;

  Box<dynamic>? _historyBox;
  final String _boxName;
  final SongStore _songStore;

  Future<Box<dynamic>> _box() async {
    final existing = _historyBox;
    if (existing != null) return existing;
    final opened = await openHiveBox(_boxName);
    _historyBox = opened;
    return opened;
  }

  /// Writes are serialized so two quick plays of the same song cannot both
  /// observe "no existing entry" and insert a duplicate.
  Future<void> _writeQueue = Future<void>.value();

  /// Runs at most once: legacy rows are collapsed on the first read.
  Future<void>? _cleanupFuture;

  Future<T> _serialize<T>(Future<T> Function() action) {
    final result = _writeQueue.then((_) => action());
    _writeQueue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  @override
  Future<void> addEntry(Song song) {
    return _serialize(() async {
      await _songStore.save(song);
      final historyBox = await _box();

      // A replay moves the song back to the top instead of duplicating it.
      final previousKeys = <dynamic>[];
      for (final key in historyBox.keys) {
        final raw = historyBox.get(key);
        if (raw is Map && raw['songId'] == song.id) previousKeys.add(key);
      }
      for (final key in previousKeys) {
        await historyBox.delete(key);
      }

      await historyBox.add({
        'songId': song.id,
        'playedAt': DateTime.now().toIso8601String(),
      });

      await _trimToCapacity(historyBox);
    });
  }

  @override
  Future<List<Song>> getRecent({int limit = 50}) async {
    if (limit <= 0) return const [];
    final historyBox = await _box();

    // Collapse rows written by older builds before reading.
    await _ensureDeduped();

    // Dedupe by song ID before applying the limit, keeping the newest play.
    final newestBySongId = <String, DateTime>{};
    for (final raw in historyBox.values) {
      if (raw is! Map) continue;

      final songId = raw['songId'];
      if (songId is! String) continue;

      final playedAt = _parsePlayedAt(raw);
      final existing = newestBySongId[songId];
      if (existing == null || playedAt.isAfter(existing)) {
        newestBySongId[songId] = playedAt;
      }
    }

    final ordered = newestBySongId.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final recentIds = ordered.take(limit).map((entry) => entry.key);

    return _songStore.getByIdsAsync(recentIds);
  }

  @override
  Stream<List<Song>> watchRecent({int limit = 50}) async* {
    final historyBox = await _box();
    yield await getRecent(limit: limit);
    yield* historyBox.watch().asyncMap((_) => getRecent(limit: limit));
  }

  @override
  Future<Map<String, DateTime>> getRecentPlayTimes({int limit = 200}) async {
    if (limit <= 0) return const {};
    final historyBox = await _box();

    // Keep the newest timestamp per song id; malformed rows are ignored.
    final newestBySongId = <String, DateTime>{};
    for (final raw in historyBox.values) {
      if (raw is! Map) continue;
      final songId = raw['songId'];
      if (songId is! String) continue;
      final playedAt = _parsePlayedAt(raw);
      final existing = newestBySongId[songId];
      if (existing == null || playedAt.isAfter(existing)) {
        newestBySongId[songId] = playedAt;
      }
    }
    if (newestBySongId.length <= limit) return newestBySongId;

    final ordered = newestBySongId.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return Map.fromEntries(ordered.take(limit));
  }

  @override
  Future<RemovedHistoryEntry?> removeSong(String songId) {
    return _serialize(() async {
      final historyBox = await _box();
      final removedKeys = <dynamic>[];
      DateTime? newestPlayedAt;

      for (final key in historyBox.keys) {
        final raw = historyBox.get(key);
        if (raw is! Map || raw['songId'] != songId) continue;
        removedKeys.add(key);
        final playedAt = _parsePlayedAt(raw);
        if (newestPlayedAt == null || playedAt.isAfter(newestPlayedAt)) {
          newestPlayedAt = playedAt;
        }
      }
      if (removedKeys.isEmpty) return null;

      for (final key in removedKeys) {
        await historyBox.delete(key);
      }
      return RemovedHistoryEntry(
        songId: songId,
        playedAt: newestPlayedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
      );
    });
  }

  @override
  Future<void> restoreEntry(RemovedHistoryEntry entry) {
    return _serialize(() async {
      final historyBox = await _box();
      final existingKeys = <dynamic>[];
      DateTime? existingNewest;

      for (final key in historyBox.keys) {
        final raw = historyBox.get(key);
        if (raw is! Map || raw['songId'] != entry.songId) continue;
        existingKeys.add(key);
        final playedAt = _parsePlayedAt(raw);
        if (existingNewest == null || playedAt.isAfter(existingNewest)) {
          existingNewest = playedAt;
        }
      }

      // If the song was played again after removal, keep that newer entry.
      if (existingNewest != null && !entry.playedAt.isAfter(existingNewest)) {
        return;
      }
      for (final key in existingKeys) {
        await historyBox.delete(key);
      }
      await historyBox.add({
        'songId': entry.songId,
        'playedAt': entry.playedAt.toIso8601String(),
      });
      await _trimToCapacity(historyBox);
    });
  }

  @override
  Future<void> clear() async {
    await _serialize(() async {
      final historyBox = await _box();
      await historyBox.clear();
    });
  }

  Future<void> _ensureDeduped() {
    return _cleanupFuture ??= _collapseDuplicates().catchError((
      Object error,
      StackTrace stackTrace,
    ) {
      debugPrint('History cleanup failed: $error\n$stackTrace');
      // Allow a later read to retry; readers still dedupe in memory.
      _cleanupFuture = null;
    });
  }

  /// Keeps only the newest entry per song ID and drops malformed rows.
  Future<void> _collapseDuplicates() {
    return _serialize(() async {
      final historyBox = await _box();
      final newestBySongId = <String, ({dynamic key, DateTime playedAt})>{};
      final removals = <dynamic>[];

      for (final key in historyBox.keys) {
        final raw = historyBox.get(key);
        if (raw is! Map) {
          removals.add(key);
          continue;
        }

        final songId = raw['songId'];
        if (songId is! String) {
          removals.add(key);
          continue;
        }

        final playedAt = _parsePlayedAt(raw);
        final existing = newestBySongId[songId];
        if (existing == null) {
          newestBySongId[songId] = (key: key, playedAt: playedAt);
        } else if (playedAt.isAfter(existing.playedAt)) {
          removals.add(existing.key);
          newestBySongId[songId] = (key: key, playedAt: playedAt);
        } else {
          removals.add(key);
        }
      }

      if (removals.isNotEmpty) {
        debugPrint(
          'History: collapsed ${removals.length} duplicate/stale '
          'entries, kept ${newestBySongId.length} songs',
        );
        for (final key in removals) {
          await historyBox.delete(key);
        }
      }

      await _trimToCapacity(historyBox);
    });
  }

  /// Drops the oldest plays once the history exceeds [maxEntries].
  Future<void> _trimToCapacity(Box<dynamic> historyBox) async {
    if (historyBox.length <= maxEntries) return;

    final entries = <({dynamic key, DateTime playedAt})>[];
    for (final key in historyBox.keys) {
      final raw = historyBox.get(key);
      entries.add((
        key: key,
        playedAt: raw is Map
            ? _parsePlayedAt(raw)
            : DateTime.fromMillisecondsSinceEpoch(0),
      ));
    }
    entries.sort((a, b) => b.playedAt.compareTo(a.playedAt));

    for (final entry in entries.skip(maxEntries)) {
      await historyBox.delete(entry.key);
    }
  }

  DateTime _parsePlayedAt(Map raw) {
    final value = raw['playedAt'];
    if (value is String) {
      final parsed = DateTime.tryParse(value);
      if (parsed != null) return parsed;
    }
    return DateTime.fromMillisecondsSinceEpoch(0);
  }
}
