import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nictune/core/providers/playlist_providers.dart';
import 'package:nictune/core/providers/storage_providers.dart';
import 'package:nictune/domain/models/playlist.dart';
import 'package:nictune/domain/models/song.dart';
import 'package:nictune/domain/repositories/playlist_repository.dart';

const _first = Song(
  id: 'first',
  title: 'First Song',
  artist: 'Artist A',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);

const _second = Song(
  id: 'second',
  title: 'Second Song',
  artist: 'Artist B',
  thumbnailUrl: '',
  duration: Duration(minutes: 4),
);

class _FakePlaylistRepository implements PlaylistRepository {
  final List<Playlist> _playlists = [];
  final Map<String, Song> _songs = {};
  final StreamController<List<Playlist>> _controller =
      StreamController<List<Playlist>>.broadcast();

  DateTime _clock = DateTime(2026, 1, 1);
  int _nextId = 0;

  List<Playlist> get _sorted {
    return List<Playlist>.of(_playlists)
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  void _emit() {
    _controller.add(List<Playlist>.unmodifiable(_sorted));
  }

  @override
  Stream<List<Playlist>> watchPlaylists() async* {
    yield List<Playlist>.unmodifiable(_sorted);
    yield* _controller.stream;
  }

  @override
  Future<List<Playlist>> getPlaylists() async {
    return List<Playlist>.unmodifiable(_sorted);
  }

  @override
  Future<Playlist?> getPlaylist(String id) async {
    for (final playlist in _playlists) {
      if (playlist.id == id) return playlist;
    }
    return null;
  }

  @override
  Future<Playlist> createPlaylist(String name, {String? coverUrl}) async {
    _clock = _clock.add(const Duration(minutes: 1));
    final playlist = Playlist(
      id: 'playlist_${_nextId++}',
      name: name.trim(),
      coverUrl: coverUrl,
      createdAt: _clock,
      updatedAt: _clock,
    );
    _playlists.add(playlist);
    _emit();
    return playlist;
  }

  @override
  Future<void> renamePlaylist(String playlistId, String name) async {
    final index = _playlists.indexWhere((entry) => entry.id == playlistId);
    if (index < 0) return;
    _clock = _clock.add(const Duration(minutes: 1));
    _playlists[index] = _playlists[index].copyWith(
      name: name.trim(),
      updatedAt: _clock,
    );
    _emit();
  }

  @override
  Future<void> setCover(String playlistId, String? coverUrl) async {
    final index = _playlists.indexWhere((entry) => entry.id == playlistId);
    if (index < 0) return;
    _clock = _clock.add(const Duration(minutes: 1));
    _playlists[index] = _playlists[index].copyWith(
      coverUrl: coverUrl,
      updatedAt: _clock,
    );
    _emit();
  }

  @override
  Future<void> deletePlaylist(String playlistId) async {
    _playlists.removeWhere((entry) => entry.id == playlistId);
    _emit();
  }

  @override
  Future<void> addSong(String playlistId, Song song) async {
    final index = _playlists.indexWhere((entry) => entry.id == playlistId);
    if (index < 0) return;
    if (_playlists[index].songIds.contains(song.id)) return;
    _songs[song.id] = song;
    _clock = _clock.add(const Duration(minutes: 1));
    _playlists[index] = _playlists[index].copyWith(
      songIds: [..._playlists[index].songIds, song.id],
      updatedAt: _clock,
    );
    _emit();
  }

  @override
  Future<void> removeSong(String playlistId, String songId) async {
    final index = _playlists.indexWhere((entry) => entry.id == playlistId);
    if (index < 0) return;
    _clock = _clock.add(const Duration(minutes: 1));
    _playlists[index] = _playlists[index].copyWith(
      songIds: _playlists[index].songIds
          .where((id) => id != songId)
          .toList(growable: false),
      updatedAt: _clock,
    );
    _emit();
  }

  @override
  Future<void> reorderSongs(
    String playlistId,
    int oldIndex,
    int newIndex,
  ) async {
    final index = _playlists.indexWhere((entry) => entry.id == playlistId);
    if (index < 0) return;
    final ids = List<String>.of(_playlists[index].songIds);
    final moved = ids.removeAt(oldIndex);
    ids.insert(newIndex, moved);
    _clock = _clock.add(const Duration(minutes: 1));
    _playlists[index] = _playlists[index].copyWith(
      songIds: ids,
      updatedAt: _clock,
    );
    _emit();
  }

  @override
  Future<List<Song>> getPlaylistSongs(String playlistId) async {
    final playlist = await getPlaylist(playlistId);
    if (playlist == null) return const [];
    return getSongsByIds(playlist.songIds);
  }

  @override
  Future<List<Song>> getSongsByIds(List<String> songIds) async {
    final songs = <Song>[];
    for (final id in songIds) {
      final song = _songs[id];
      if (song != null) songs.add(song);
    }
    return songs;
  }

  Future<void> dispose() => _controller.close();
}

Future<void> _pump() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

ProviderContainer _container(_FakePlaylistRepository repository) {
  final container = ProviderContainer(
    overrides: [playlistRepositoryProvider.overrideWithValue(repository)],
  );
  addTearDown(container.dispose);
  container.listen(playlistsProvider, (_, __) {});
  return container;
}

void main() {
  test('createPlaylist adds to the stream, newest updated first', () async {
    final repository = _FakePlaylistRepository();
    addTearDown(repository.dispose);
    final container = _container(repository);
    await _pump();

    expect(container.read(playlistsProvider).value, isEmpty);

    final controller = container.read(playlistsControllerProvider);
    final first = await controller.createPlaylist('First');
    await _pump();

    expect(first, isNotNull);
    expect(
      container.read(playlistsProvider).value?.map((playlist) => playlist.name),
      ['First'],
    );

    final second = await controller.createPlaylist(
      'Second',
      coverUrl: 'https://example.com/cover.jpg',
    );
    await _pump();

    final playlists = container.read(playlistsProvider).value ?? const [];
    expect(second, isNotNull);
    expect(playlists.map((playlist) => playlist.name), ['Second', 'First']);
    expect(playlists.first.coverUrl, 'https://example.com/cover.jpg');
  });

  test('playlistSongsProvider resolves song IDs in playlist order', () async {
    final repository = _FakePlaylistRepository();
    addTearDown(repository.dispose);
    final container = _container(repository);

    final playlist = await repository.createPlaylist('Mix');
    await repository.addSong(playlist.id, _second);
    await repository.addSong(playlist.id, _first);
    await _pump();

    final songs = await container.read(
      playlistSongsProvider(playlist.id).future,
    );

    expect(songs.map((song) => song.id), [_second.id, _first.id]);
  });

  test('controller edits playlist songs and dedupes additions', () async {
    final repository = _FakePlaylistRepository();
    addTearDown(repository.dispose);
    final container = _container(repository);
    final controller = container.read(playlistsControllerProvider);

    final playlist = await controller.createPlaylist('Road trip');
    expect(playlist, isNotNull);
    final id = playlist!.id;
    container.listen(playlistSongsProvider(id), (_, __) {});
    container.listen(playlistProvider(id), (_, __) {});
    await _pump();

    expect(await controller.addSong(id, _first), isTrue);
    expect(await controller.addSong(id, _second), isTrue);
    expect(await controller.addSong(id, _first), isTrue);
    await _pump();

    expect(
      (await container.read(
        playlistSongsProvider(id).future,
      )).map((song) => song.id),
      [_first.id, _second.id],
    );

    expect(await controller.reorderSongs(id, 0, 1), isTrue);
    await _pump();
    expect(
      (await container.read(
        playlistSongsProvider(id).future,
      )).map((song) => song.id),
      [_second.id, _first.id],
    );

    expect(await controller.removeSong(id, _second.id), isTrue);
    await _pump();
    expect(
      (await container.read(
        playlistSongsProvider(id).future,
      )).map((song) => song.id),
      [_first.id],
    );

    expect(await controller.restoreSong(id, _second, 0), isTrue);
    await _pump();
    expect(
      (await container.read(
        playlistSongsProvider(id).future,
      )).map((song) => song.id),
      [_second.id, _first.id],
    );

    expect(await controller.deletePlaylist(id), isTrue);
    await _pump();
    expect(container.read(playlistsProvider).value, isEmpty);
  });
}
