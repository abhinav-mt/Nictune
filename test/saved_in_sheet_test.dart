import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nictune/core/providers/storage_providers.dart';
import 'package:nictune/core/theme/app_colors.dart';
import 'package:nictune/core/theme/app_theme.dart';
import 'package:nictune/domain/models/playlist.dart';
import 'package:nictune/domain/models/song.dart';
import 'package:nictune/domain/repositories/likes_repository.dart';
import 'package:nictune/domain/repositories/playlist_repository.dart';
import 'package:nictune/features/library/saved_in_sheet.dart';
import 'package:nictune/features/player/now_playing_screen.dart';
import 'package:nictune/features/player/player_provider.dart';

const _song = Song(
  id: 'song-1',
  title: 'Test Song',
  artist: 'Test Artist',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);

const _otherSong = Song(
  id: 'song-2',
  title: 'Other Song',
  artist: 'Other Artist',
  thumbnailUrl: '',
  duration: Duration(minutes: 4),
);

class _FakeLikesRepository implements LikesRepository {
  _FakeLikesRepository([List<Song> initial = const []])
    : _liked = List<Song>.of(initial);

  final List<Song> _liked;
  final StreamController<List<Song>> _likedController =
      StreamController<List<Song>>.broadcast();
  final Map<String, StreamController<bool>> _watchers = {};

  StreamController<bool> _watcher(String songId) {
    return _watchers.putIfAbsent(
      songId,
      () => StreamController<bool>.broadcast(),
    );
  }

  void _emit() {
    _likedController.add(List<Song>.unmodifiable(_liked));
  }

  @override
  Stream<List<Song>> watchLikedSongs() async* {
    yield List<Song>.unmodifiable(_liked);
    yield* _likedController.stream;
  }

  @override
  Future<List<Song>> getLikedSongs() async {
    return List<Song>.unmodifiable(_liked);
  }

  @override
  Future<bool> isLiked(String songId) async {
    return _liked.any((song) => song.id == songId);
  }

  @override
  Stream<bool> watchIsLiked(String songId) async* {
    yield await isLiked(songId);
    yield* _watcher(songId).stream;
  }

  @override
  Future<void> like(Song song) async {
    if (await isLiked(song.id)) return;
    _liked.insert(0, song);
    _emit();
    _watcher(song.id).add(true);
  }

  @override
  Future<void> unlike(String songId) async {
    _liked.removeWhere((song) => song.id == songId);
    _emit();
    _watcher(songId).add(false);
  }
}

class _FakePlaylistRepository implements PlaylistRepository {
  _FakePlaylistRepository(List<Playlist> initial)
    : _playlists = List<Playlist>.of(initial);

  final List<Playlist> _playlists;
  final StreamController<List<Playlist>> _controller =
      StreamController<List<Playlist>>.broadcast();
  final Map<String, Song> _songs = {};
  int _nextId = 100;

  void _emit() {
    _controller.add(List<Playlist>.unmodifiable(_playlists));
  }

  @override
  Stream<List<Playlist>> watchPlaylists() async* {
    yield List<Playlist>.unmodifiable(_playlists);
    yield* _controller.stream;
  }

  @override
  Future<List<Playlist>> getPlaylists() async {
    return List<Playlist>.unmodifiable(_playlists);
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
    final now = DateTime(2026, 12, 29, 12, _nextId);
    final playlist = Playlist(
      id: 'created-${_nextId++}',
      name: name.trim(),
      coverUrl: coverUrl,
      createdAt: now,
      updatedAt: now,
    );
    _playlists.insert(0, playlist);
    _emit();
    return playlist;
  }

  @override
  Future<void> renamePlaylist(String playlistId, String name) async {
    _replace(playlistId, (playlist) => playlist.copyWith(name: name.trim()));
  }

  @override
  Future<void> setCover(String playlistId, String? coverUrl) async {
    _replace(playlistId, (playlist) => playlist.copyWith(coverUrl: coverUrl));
  }

  @override
  Future<void> deletePlaylist(String playlistId) async {
    _playlists.removeWhere((playlist) => playlist.id == playlistId);
    _emit();
  }

  @override
  Future<void> addSong(String playlistId, Song song) async {
    _songs[song.id] = song;
    _replace(playlistId, (playlist) {
      if (playlist.songIds.contains(song.id)) return playlist;
      return playlist.copyWith(songIds: [...playlist.songIds, song.id]);
    });
  }

  @override
  Future<void> removeSong(String playlistId, String songId) async {
    _replace(
      playlistId,
      (playlist) => playlist.copyWith(
        songIds: [
          for (final id in playlist.songIds)
            if (id != songId) id,
        ],
      ),
    );
  }

  @override
  Future<void> reorderSongs(
    String playlistId,
    int oldIndex,
    int newIndex,
  ) async {}

  @override
  Future<List<Song>> getPlaylistSongs(String playlistId) async {
    final playlist = await getPlaylist(playlistId);
    if (playlist == null) return const [];
    return getSongsByIds(playlist.songIds);
  }

  @override
  Future<List<Song>> getSongsByIds(List<String> songIds) async {
    return [
      for (final id in songIds)
        if (_songs[id] case final song?) song,
    ];
  }

  void _replace(String playlistId, Playlist Function(Playlist) update) {
    final index = _playlists.indexWhere(
      (playlist) => playlist.id == playlistId,
    );
    if (index < 0) throw StateError('Playlist not found: $playlistId');
    _playlists[index] = update(_playlists[index]);
    _emit();
  }
}

Playlist _playlist(String id, String name, {List<String> songIds = const []}) {
  return Playlist(
    id: id,
    name: name,
    songIds: songIds,
    createdAt: DateTime(2026, 12, 1),
    updatedAt: DateTime(2026, 12, 1),
  );
}

Future<void> _pumpApp(
  WidgetTester tester, {
  required _FakeLikesRepository likes,
  required _FakePlaylistRepository playlists,
  required Widget home,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        likesRepositoryProvider.overrideWithValue(likes),
        playlistRepositoryProvider.overrideWithValue(playlists),
      ],
      child: MaterialApp(theme: AppTheme.darkTheme, home: home),
    ),
  );
  await tester.pumpAndSettle();
}

class _FakePlayerNotifier extends PlayerNotifier {
  @override
  PlayerState build() => const PlayerState();

  void showSong(Song song) {
    state = PlayerState(
      song: song,
      playing: true,
      processingState: PlayerProcessingState.ready,
      position: const Duration(seconds: 30),
      duration: const Duration(minutes: 3),
    );
  }

  @override
  Future<void> togglePlayPause() async {}
}

void main() {
  testWidgets('Saved in sheet shows selections and saves only on Done', (
    tester,
  ) async {
    final likes = _FakeLikesRepository();
    final playlists = _FakePlaylistRepository([
      _playlist('p1', 'Road Trip', songIds: [_song.id]),
      _playlist('p2', 'Workout'),
    ]);

    await _pumpApp(
      tester,
      likes: likes,
      playlists: playlists,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => showSavedInSheet(context, _song),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('Saved in'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Done'), findsOneWidget);
    expect(find.text('Liked Songs'), findsOneWidget);
    expect(find.text('Find playlist'), findsOneWidget);
    expect(find.text('My playlists'), findsOneWidget);
    expect(find.text('Road Trip'), findsOneWidget);
    expect(find.text('Workout'), findsOneWidget);
    expect(find.text('1 song'), findsOneWidget);
    expect(find.text('0 songs'), findsOneWidget);
    // Only Road Trip is selected initially.
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);

    // Toggle Liked Songs and Workout, then Cancel: nothing should save.
    await tester.tap(find.text('Liked Songs'));
    await tester.tap(find.text('Workout'));
    await tester.pump();
    expect(find.byIcon(Icons.check_circle_rounded), findsNWidgets(3));

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(await likes.isLiked(_song.id), isFalse);
    expect((await playlists.getPlaylist('p1'))!.songIds, [_song.id]);
    expect((await playlists.getPlaylist('p2'))!.songIds, isEmpty);

    // Reopen, select the same rows, and save with Done.
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);

    await tester.tap(find.text('Liked Songs'));
    await tester.tap(find.text('Workout'));
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(await likes.isLiked(_song.id), isTrue);
    expect((await playlists.getPlaylist('p1'))!.songIds, [_song.id]);
    expect((await playlists.getPlaylist('p2'))!.songIds, [_song.id]);
    expect(find.text('Saved in'), findsNothing);
  });

  testWidgets('swiping the sheet down discards pending selections', (
    tester,
  ) async {
    final likes = _FakeLikesRepository();
    final playlists = _FakePlaylistRepository([_playlist('p1', 'Road Trip')]);

    await _pumpApp(
      tester,
      likes: likes,
      playlists: playlists,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => showSavedInSheet(context, _song),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Liked Songs'));
    await tester.tap(find.text('Road Trip'));
    await tester.pump();
    expect(find.byIcon(Icons.check_circle_rounded), findsNWidgets(2));

    await tester.drag(find.text('Saved in'), const Offset(0, 600));
    await tester.pumpAndSettle();

    expect(find.text('Saved in'), findsNothing);
    expect(await likes.isLiked(_song.id), isFalse);
    expect((await playlists.getPlaylist('p1'))!.songIds, isEmpty);
  });

  testWidgets('Done can also remove a song from a playlist and liked songs', (
    tester,
  ) async {
    final likes = _FakeLikesRepository([_song]);
    final playlists = _FakePlaylistRepository([
      _playlist('p1', 'Road Trip', songIds: [_song.id]),
      _playlist('p2', 'Workout', songIds: [_song.id]),
    ]);

    await _pumpApp(
      tester,
      likes: likes,
      playlists: playlists,
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showSavedInSheet(context, _song),
            child: const Text('Open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_circle_rounded), findsNWidgets(3));

    await tester.tap(find.text('Liked Songs'));
    await tester.tap(find.text('Road Trip'));
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(await likes.isLiked(_song.id), isFalse);
    expect((await playlists.getPlaylist('p1'))!.songIds, isEmpty);
    expect((await playlists.getPlaylist('p2'))!.songIds, [_song.id]);
  });

  testWidgets('Find playlist filters the playlist rows', (tester) async {
    final likes = _FakeLikesRepository();
    final playlists = _FakePlaylistRepository([
      _playlist('p1', 'Road Trip'),
      _playlist('p2', 'Workout'),
    ]);

    await _pumpApp(
      tester,
      likes: likes,
      playlists: playlists,
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showSavedInSheet(context, _song),
            child: const Text('Open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'work');
    await tester.pump();

    expect(find.text('Workout'), findsOneWidget);
    expect(find.text('Road Trip'), findsNothing);
    expect(find.text('Liked Songs'), findsOneWidget);
  });

  testWidgets('New playlist is created, selected, and gets the song on Done', (
    tester,
  ) async {
    final likes = _FakeLikesRepository();
    final playlists = _FakePlaylistRepository([_playlist('p1', 'Road Trip')]);

    await _pumpApp(
      tester,
      likes: likes,
      playlists: playlists,
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showSavedInSheet(context, _song),
            child: const Text('Open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('savedInNewPlaylistButton')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).last, 'Late Night');
    await tester.pump();
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();

    // Playlist exists right away, but the song is only added on Done.
    final created = (await playlists.getPlaylists()).firstWhere(
      (playlist) => playlist.name == 'Late Night',
    );
    expect(created.songIds, isEmpty);
    expect(find.text('Late Night'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    final saved = await playlists.getPlaylist(created.id);
    expect(saved!.songIds, [_song.id]);
  });

  testWidgets(
    'Now Playing has no three-dot menu and heart reflects any saved state',
    (tester) async {
      final likes = _FakeLikesRepository();
      final playlists = _FakePlaylistRepository([
        _playlist('p1', 'Road Trip', songIds: [_otherSong.id]),
      ]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            likesRepositoryProvider.overrideWithValue(likes),
            playlistRepositoryProvider.overrideWithValue(playlists),
            playerProvider.overrideWith(_FakePlayerNotifier.new),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const NowPlayingScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(NowPlayingScreen)),
      );
      final notifier =
          container.read(playerProvider.notifier) as _FakePlayerNotifier;
      notifier.showSong(_song);
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.more_vert_rounded), findsNothing);
      expect(find.byIcon(Icons.playlist_play_rounded), findsNothing);
      expect(find.byIcon(Icons.favorite_border_rounded), findsOneWidget);

      // Open Saved in from the heart, select Liked Songs, and tap Done.
      await tester.tap(find.byIcon(Icons.favorite_border_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Saved in'), findsOneWidget);
      await tester.tap(find.text('Liked Songs'));
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      // Heart is now filled lime because the song is liked.
      final filled = tester.widget<Icon>(find.byIcon(Icons.favorite_rounded));
      expect(filled.color, AppColors.accentLime);

      // Switch to a song saved only in a playlist: heart stays filled.
      notifier.showSong(_otherSong);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);

      // Unknown song: outlined again.
      notifier.showSong(
        const Song(
          id: 'song-3',
          title: 'Unsaved Song',
          artist: 'Artist',
          thumbnailUrl: '',
          duration: Duration(minutes: 2),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.favorite_border_rounded), findsOneWidget);
    },
  );
}
