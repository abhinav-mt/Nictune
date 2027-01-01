import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nictune/core/providers/history_providers.dart';
import 'package:nictune/core/providers/storage_providers.dart';
import 'package:nictune/domain/models/song.dart';
import 'package:nictune/domain/repositories/history_repository.dart';
import 'package:nictune/domain/repositories/likes_repository.dart';
import 'package:nictune/features/history/history_screen.dart';
import 'package:nictune/features/player/player_provider.dart';
import 'package:nictune/shared/widgets/song_actions.dart';

const _a = Song(
  id: 'a',
  title: 'First Song',
  artist: 'Artist A',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);
const _b = Song(
  id: 'b',
  title: 'Second Song',
  artist: 'Artist B',
  thumbnailUrl: '',
  duration: Duration(minutes: 4),
);
const _c = Song(
  id: 'c',
  title: 'Third Song',
  artist: 'Artist C',
  thumbnailUrl: '',
  duration: Duration(minutes: 5),
);

class _FakeHistoryRepository implements HistoryRepository {
  _FakeHistoryRepository(List<Song> songs) : _songs = List<Song>.of(songs) {
    final base = DateTime(2026, 1, 1, 12);
    for (var i = 0; i < _songs.length; i++) {
      _playedAt[_songs[i].id] = base.subtract(Duration(minutes: i));
      _knownSongs[_songs[i].id] = _songs[i];
    }
  }

  List<Song> _songs;
  final Map<String, DateTime> _playedAt = {};
  final Map<String, Song> _knownSongs = {};
  final StreamController<List<Song>> _controller =
      StreamController<List<Song>>.broadcast();
  int clearCalls = 0;

  @override
  Future<void> addEntry(Song song) async {}

  @override
  Future<List<Song>> getRecent({int limit = 50}) async {
    return _songs.take(limit).toList(growable: false);
  }

  @override
  Stream<List<Song>> watchRecent({int limit = 50}) async* {
    yield _songs.take(limit).toList(growable: false);
    yield* _controller.stream.map(
      (songs) => songs.take(limit).toList(growable: false),
    );
  }

  @override
  Future<RemovedHistoryEntry?> removeSong(String songId) async {
    final index = _songs.indexWhere((song) => song.id == songId);
    if (index < 0) return null;
    _songs.removeAt(index);
    _controller.add(List.of(_songs));
    return RemovedHistoryEntry(
      songId: songId,
      playedAt: _playedAt[songId] ?? DateTime(2026, 1, 1),
    );
  }

  @override
  Future<void> restoreEntry(RemovedHistoryEntry entry) async {
    final song = _knownSongs[entry.songId];
    if (song == null) return;
    _songs.removeWhere((existing) => existing.id == entry.songId);
    _playedAt[entry.songId] = entry.playedAt;
    _songs.add(song);
    _songs.sort((a, b) => _playedAt[b.id]!.compareTo(_playedAt[a.id]!));
    _controller.add(List.of(_songs));
  }

  @override
  Future<void> clear() async {
    clearCalls += 1;
    _songs = [];
    _controller.add(const []);
  }

  Future<void> dispose() => _controller.close();
}

class _FakeLikesRepository implements LikesRepository {
  @override
  Stream<List<Song>> watchLikedSongs() => const Stream<List<Song>>.empty();

  @override
  Future<List<Song>> getLikedSongs() async => const [];

  @override
  Future<bool> isLiked(String songId) async => false;

  @override
  Stream<bool> watchIsLiked(String songId) => Stream<bool>.value(false);

  @override
  Future<void> like(Song song) async {}

  @override
  Future<void> unlike(String songId) async {}
}

class _FakePlayerNotifier extends PlayerNotifier {
  @override
  PlayerState build() => const PlayerState();

  Song? playedSong;
  List<Song>? playedContext;
  int? playedIndex;

  @override
  Future<void> playSong(
    Song song, {
    List<Song>? context,
    int? index,
    bool autoplayRelated = false,
  }) async {
    playedSong = song;
    playedContext = context;
    playedIndex = index;
    state = PlayerState(
      song: song,
      queue: context ?? const [],
      currentIndex: index ?? 0,
    );
  }
}

Future<_FakePlayerNotifier> _pumpHistory(
  WidgetTester tester,
  _FakeHistoryRepository history,
) async {
  final player = _FakePlayerNotifier();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        safeHistoryRepositoryProvider.overrideWithValue(history),
        likesRepositoryProvider.overrideWithValue(_FakeLikesRepository()),
        playerProvider.overrideWith(() => player),
      ],
      child: const MaterialApp(home: HistoryScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return player;
}

void main() {
  testWidgets('lists played songs newest first and plays from the history', (
    tester,
  ) async {
    final history = _FakeHistoryRepository([_b, _a]);
    addTearDown(history.dispose);

    final player = await _pumpHistory(tester, history);

    expect(find.text('History'), findsOneWidget);
    expect(find.text('2 songs'), findsOneWidget);
    expect(find.text(_b.title), findsOneWidget);
    expect(find.text(_a.title), findsOneWidget);
    // The big Play and Shuffle header buttons are gone.
    expect(find.text('Shuffle'), findsNothing);
    expect(find.byIcon(Icons.shuffle_rounded), findsNothing);
    expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
    expect(
      tester.getTopLeft(find.text(_b.title)).dy,
      lessThan(tester.getTopLeft(find.text(_a.title)).dy),
    );

    await tester.tap(find.text(_a.title));
    await tester.pumpAndSettle();

    expect(player.playedSong, _a);
    expect(player.playedIndex, 1);
    expect(player.playedContext?.map((song) => song.id), ['b', 'a']);
  });

  testWidgets('clear history asks first, then empties the list', (
    tester,
  ) async {
    final history = _FakeHistoryRepository([_b, _a]);
    addTearDown(history.dispose);

    await _pumpHistory(tester, history);

    await tester.tap(find.byKey(const ValueKey('history-clear-button')));
    await tester.pumpAndSettle();
    expect(find.text('Clear history?'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('history-clear-cancel')));
    await tester.pumpAndSettle();
    expect(history.clearCalls, 0);
    expect(find.text(_b.title), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('history-clear-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('history-clear-confirm')));
    await tester.pumpAndSettle();

    expect(history.clearCalls, 1);
    expect(find.text('No history yet'), findsOneWidget);
    expect(find.text('0 songs'), findsOneWidget);
    expect(find.text('History cleared'), findsOneWidget);
  });

  testWidgets(
    'three-dot menu removes a song immediately and Undo restores its position',
    (tester) async {
      final history = _FakeHistoryRepository([_c, _b, _a]);
      addTearDown(history.dispose);

      final player = await _pumpHistory(tester, history);

      // Open the menu for the middle song.
      final secondRowMenu = find.byIcon(Icons.more_vert_rounded).at(1);
      await tester.tap(secondRowMenu);
      await tester.pumpAndSettle();

      expect(find.text('Remove from history'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('remove-from-history-action')),
          matching: find.byIcon(Icons.delete_outline_rounded),
        ),
        findsOneWidget,
      );
      // It sits at the bottom, after Like/Unlike.
      expect(
        tester.getTopLeft(find.text('Remove from history')).dy,
        greaterThan(tester.getTopLeft(find.text('Like')).dy),
      );

      await tester.tap(find.text('Remove from history'));
      await tester.pumpAndSettle();

      expect(find.text(_b.title), findsNothing);
      expect(find.text(_c.title), findsOneWidget);
      expect(find.text(_a.title), findsOneWidget);
      expect(find.text('2 songs'), findsOneWidget);
      expect(find.text('Removed from history'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);
      // Removing from history does not start or stop playback.
      expect(player.playedSong, isNull);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      expect(find.text('3 songs'), findsOneWidget);
      expect(find.text(_b.title), findsOneWidget);
      expect(
        tester.getTopLeft(find.text(_c.title)).dy,
        lessThan(tester.getTopLeft(find.text(_b.title)).dy),
      );
      expect(
        tester.getTopLeft(find.text(_b.title)).dy,
        lessThan(tester.getTopLeft(find.text(_a.title)).dy),
      );
    },
  );

  testWidgets('Remove from history is only shown when requested', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SongActionsMenuButton(isLiked: false, onSelected: (_) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pumpAndSettle();

    expect(find.text('Play next'), findsOneWidget);
    expect(find.text('Remove from history'), findsNothing);
  });

  testWidgets('empty history shows a friendly empty state', (tester) async {
    final history = _FakeHistoryRepository([]);
    addTearDown(history.dispose);

    await _pumpHistory(tester, history);

    expect(find.text('History'), findsOneWidget);
    expect(find.text('0 songs'), findsOneWidget);
    expect(find.text('No history yet'), findsOneWidget);
    expect(find.text('Find songs'), findsOneWidget);
    expect(find.byKey(const ValueKey('history-clear-button')), findsNothing);
  });
}
