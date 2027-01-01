import 'package:hive_ce/hive.dart';

import '../../domain/models/playlist.dart';
import '../../domain/models/song.dart';
import '../../domain/repositories/playlist_repository.dart';
import '../storage/hive_storage.dart';
import '../storage/song_store.dart';

/// Hive-backed implementation of [PlaylistRepository].
class LocalPlaylistRepository implements PlaylistRepository {
  LocalPlaylistRepository({
    Box<dynamic>? playlistBox,
    String? boxName,
    required SongStore songStore,
  }) : assert(playlistBox != null || boxName != null),
       _playlistBox = playlistBox,
       _boxName = boxName ?? HiveBoxes.playlists,
       _songStore = songStore;

  Box<dynamic>? _playlistBox;
  final String _boxName;
  final SongStore _songStore;

  Future<Box<dynamic>> _box() async {
    final existing = _playlistBox;
    if (existing != null) return existing;
    final opened = await openHiveBox(_boxName);
    _playlistBox = opened;
    return opened;
  }

  @override
  Stream<List<Playlist>> watchPlaylists() async* {
    final playlistBox = await _box();
    yield _readAll(playlistBox);
    yield* playlistBox.watch().map((_) => _readAll(playlistBox));
  }

  @override
  Future<List<Playlist>> getPlaylists() async {
    return _readAll(await _box());
  }

  @override
  Future<Playlist?> getPlaylist(String id) async {
    return _readPlaylist((await _box()).get(id));
  }

  @override
  Future<Playlist> createPlaylist(String name, {String? coverUrl}) async {
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      throw ArgumentError.value(name, 'name', 'Playlist name cannot be empty.');
    }

    final now = DateTime.now();
    final playlist = Playlist(
      id: 'playlist_${now.microsecondsSinceEpoch}',
      name: trimmedName,
      coverUrl: coverUrl,
      createdAt: now,
      updatedAt: now,
    );
    await (await _box()).put(playlist.id, playlist.toJson());
    return playlist;
  }

  @override
  Future<void> renamePlaylist(String playlistId, String name) async {
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      throw ArgumentError.value(name, 'name', 'Playlist name cannot be empty.');
    }

    final playlist = await _requirePlaylist(playlistId);
    await (await _box()).put(
      playlistId,
      playlist.copyWith(name: trimmedName, updatedAt: DateTime.now()).toJson(),
    );
  }

  @override
  Future<void> setCover(String playlistId, String? coverUrl) async {
    final playlist = await _requirePlaylist(playlistId);
    await (await _box()).put(
      playlistId,
      playlist.copyWith(coverUrl: coverUrl, updatedAt: DateTime.now()).toJson(),
    );
  }

  @override
  Future<void> deletePlaylist(String playlistId) async {
    await (await _box()).delete(playlistId);
  }

  @override
  Future<void> addSong(String playlistId, Song song) async {
    final playlist = await _requirePlaylist(playlistId);
    await _songStore.save(song);

    if (playlist.songIds.contains(song.id)) return;

    await (await _box()).put(
      playlistId,
      playlist
          .copyWith(
            songIds: [...playlist.songIds, song.id],
            updatedAt: DateTime.now(),
          )
          .toJson(),
    );
  }

  @override
  Future<void> removeSong(String playlistId, String songId) async {
    final playlist = await _requirePlaylist(playlistId);
    if (!playlist.songIds.contains(songId)) return;

    await (await _box()).put(
      playlistId,
      playlist
          .copyWith(
            songIds: playlist.songIds.where((id) => id != songId).toList(),
            updatedAt: DateTime.now(),
          )
          .toJson(),
    );
  }

  @override
  Future<void> reorderSongs(
    String playlistId,
    int oldIndex,
    int newIndex,
  ) async {
    final playlist = await _requirePlaylist(playlistId);
    final songIds = List<String>.of(playlist.songIds);

    if (oldIndex < 0 || oldIndex >= songIds.length) {
      throw RangeError.index(oldIndex, songIds, 'oldIndex');
    }
    if (newIndex < 0 || newIndex >= songIds.length) {
      throw RangeError.index(newIndex, songIds, 'newIndex');
    }

    final movedId = songIds.removeAt(oldIndex);
    songIds.insert(newIndex, movedId);

    await (await _box()).put(
      playlistId,
      playlist.copyWith(songIds: songIds, updatedAt: DateTime.now()).toJson(),
    );
  }

  @override
  Future<List<Song>> getPlaylistSongs(String playlistId) async {
    final playlist = await _requirePlaylist(playlistId);
    return _songStore.getByIdsAsync(playlist.songIds);
  }

  @override
  Future<List<Song>> getSongsByIds(List<String> songIds) async {
    return _songStore.getByIdsAsync(songIds);
  }

  List<Playlist> _readAll(Box<dynamic> playlistBox) {
    final playlists = <Playlist>[];
    for (final raw in playlistBox.values) {
      final playlist = _readPlaylist(raw);
      if (playlist != null) playlists.add(playlist);
    }
    playlists.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return playlists;
  }

  Playlist? _readPlaylist(Object? raw) {
    if (raw is! Map) return null;
    return Playlist.fromJson(Map<String, dynamic>.from(raw));
  }

  Future<Playlist> _requirePlaylist(String playlistId) async {
    final playlist = await getPlaylist(playlistId);
    if (playlist == null) {
      throw StateError('Playlist not found: $playlistId');
    }
    return playlist;
  }
}
