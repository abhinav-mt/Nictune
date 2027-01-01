import 'package:hive_ce/hive.dart';

import '../../domain/models/song.dart';
import '../storage/hive_storage.dart';

/// Stores complete song metadata keyed by YouTube video ID.
///
/// Playlists, likes and history only keep IDs. This store makes sure their
/// lists can be rendered without resolving anything from YouTube again.
class SongStore {
  SongStore(Box<dynamic> box) : _box = box, _boxName = null;

  /// Opens the song box lazily the first time it is actually needed.
  SongStore.lazy(String boxName) : _box = null, _boxName = boxName;

  Box<dynamic>? _box;
  final String? _boxName;

  Future<Box<dynamic>> _resolveBox() async {
    final existing = _box;
    if (existing != null) return existing;
    final opened = await openHiveBox(_boxName!);
    _box = opened;
    return opened;
  }

  Box<dynamic>? _boxIfReady() {
    if (_box != null) return _box;
    final name = _boxName;
    if (name != null && Hive.isBoxOpen(name)) {
      return _box = Hive.box<dynamic>(name);
    }
    return null;
  }

  Future<void> save(Song song) async {
    final box = await _resolveBox();
    await box.put(song.id, song.toJson());
  }

  /// Synchronous lookup for callers that already have an open box.
  ///
  /// Returns `null` when a lazily-created store has not opened its box yet;
  /// async paths use [getByIdAsync].
  Song? getById(String id) {
    final box = _boxIfReady();
    if (box == null) return null;
    final raw = box.get(id);
    if (raw is! Map) return null;
    return Song.fromJson(Map<String, dynamic>.from(raw));
  }

  Future<Song?> getByIdAsync(String id) async {
    final box = await _resolveBox();
    final raw = box.get(id);
    if (raw is! Map) return null;
    return Song.fromJson(Map<String, dynamic>.from(raw));
  }

  /// Resolves [ids] in the given order, skipping IDs that are not stored.
  List<Song> getByIds(Iterable<String> ids) {
    final songs = <Song>[];
    for (final id in ids) {
      final song = getById(id);
      if (song != null) songs.add(song);
    }
    return songs;
  }

  /// Async variant used by repositories that open the box lazily.
  Future<List<Song>> getByIdsAsync(Iterable<String> ids) async {
    final box = await _resolveBox();
    final songs = <Song>[];
    for (final id in ids) {
      final raw = box.get(id);
      if (raw is! Map) continue;
      songs.add(Song.fromJson(Map<String, dynamic>.from(raw)));
    }
    return songs;
  }
}
