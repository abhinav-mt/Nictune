import 'package:hive_ce/hive.dart';

import '../../domain/models/song.dart';
import '../../domain/repositories/likes_repository.dart';
import '../storage/hive_storage.dart';
import '../storage/song_store.dart';

/// Hive-backed implementation of [LikesRepository].
class LocalLikesRepository implements LikesRepository {
  LocalLikesRepository({
    Box<dynamic>? likesBox,
    String? boxName,
    required SongStore songStore,
  }) : assert(likesBox != null || boxName != null),
       _likesBox = likesBox,
       _boxName = boxName ?? HiveBoxes.likes,
       _songStore = songStore;

  Box<dynamic>? _likesBox;
  final String _boxName;
  final SongStore _songStore;

  Future<Box<dynamic>> _box() async {
    final existing = _likesBox;
    if (existing != null) return existing;
    final opened = await openHiveBox(_boxName);
    _likesBox = opened;
    return opened;
  }

  @override
  Stream<List<Song>> watchLikedSongs() async* {
    final likesBox = await _box();
    yield await _readAllLikedSongs(likesBox);
    yield* likesBox.watch().asyncMap((_) => _readAllLikedSongs(likesBox));
  }

  @override
  Future<List<Song>> getLikedSongs() async {
    return _readAllLikedSongs(await _box());
  }

  @override
  Future<bool> isLiked(String songId) async {
    return (await _box()).containsKey(songId);
  }

  @override
  Stream<bool> watchIsLiked(String songId) async* {
    final likesBox = await _box();
    yield likesBox.containsKey(songId);
    yield* likesBox.watch(key: songId).map((_) => likesBox.containsKey(songId));
  }

  @override
  Future<void> like(Song song) async {
    final likesBox = await _box();
    await _songStore.save(song);
    if (likesBox.containsKey(song.id)) return;

    await likesBox.put(song.id, {
      'songId': song.id,
      'likedAt': DateTime.now().toIso8601String(),
    });
  }

  @override
  Future<void> unlike(String songId) async {
    final likesBox = await _box();
    await likesBox.delete(songId);
  }

  Future<List<Song>> _readAllLikedSongs(Box<dynamic> likesBox) async {
    final entries = <({String songId, DateTime likedAt})>[];
    for (final raw in likesBox.values) {
      if (raw is! Map) continue;

      final songId = raw['songId'];
      final likedAt = raw['likedAt'];
      if (songId is! String || likedAt is! String) continue;

      final parsedDate = DateTime.tryParse(likedAt);
      if (parsedDate != null) {
        entries.add((songId: songId, likedAt: parsedDate));
      }
    }

    entries.sort((a, b) => b.likedAt.compareTo(a.likedAt));
    return _songStore.getByIdsAsync(entries.map((entry) => entry.songId));
  }
}
