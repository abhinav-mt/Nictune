import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:nictune/data/audio/playback_queue.dart';
import 'package:nictune/domain/models/song.dart';
import 'package:nictune/features/player/player_provider.dart';
import 'package:nictune/features/player/queue_screen.dart';

const _a = Song(
  id: 'a',
  title: 'Current Song',
  artist: 'Artist A',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);
const _b = Song(
  id: 'b',
  title: 'Manual Add',
  artist: 'Artist B',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);
const _c = Song(
  id: 'c',
  title: 'Similar Radio Song',
  artist: 'Artist C',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);

class _FakePlayerNotifier extends PlayerNotifier {
  _FakePlayerNotifier() {
    _queue.setQueue([_a, _b], startIndex: 0);
    _queue.addAllToQueue([_c], autoplay: true);
  }

  final PlaybackQueue _queue = PlaybackQueue();

  @override
  PlayerState build() => _snapshot();

  PlayerState _snapshot() {
    return PlayerState(
      song: _queue.currentSong,
      queue: _queue.songs,
      currentIndex: _queue.currentIndex,
      shuffle: _queue.shuffle,
      repeatMode: _queue.repeatMode,
      autoplayIds: _queue.autoplayIds,
    );
  }

  void _sync() => state = _snapshot();

  void clear() => state = const PlayerState();

  @override
  Future<void> removeFromQueue(int index) async {
    _queue.removeAt(index);
    _sync();
  }

  @override
  Future<void> insertInQueue(
    int index,
    Song song, {
    bool autoplay = false,
  }) async {
    _queue.insertAt(index, song, autoplay: autoplay);
    _sync();
  }

  @override
  Future<void> reorderQueue(int oldIndex, int newIndex) async {
    _queue.reorder(oldIndex, newIndex);
    _sync();
  }

  @override
  Future<void> jumpTo(int index) async {
    _queue.jumpTo(index);
    _sync();
  }
}

Future<void> _pumpQueue(WidgetTester tester, _FakePlayerNotifier fake) async {
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(path: '/', builder: (context, state) => const QueueScreen()),
    ],
  );

  await tester.pumpWidget(
    ProviderScope(
      overrides: [playerProvider.overrideWith(() => fake)],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the current song, upcoming songs and autoplay label', (
    tester,
  ) async {
    final fake = _FakePlayerNotifier();
    await _pumpQueue(tester, fake);

    expect(find.text('Queue'), findsOneWidget);
    expect(find.text('Now playing'), findsOneWidget);
    expect(find.text(_a.title), findsOneWidget);
    expect(find.text('Next up'), findsOneWidget);
    expect(find.text(_b.title), findsOneWidget);
    expect(find.text(_c.title), findsOneWidget);

    final label = find.text('Autoplay: similar songs');
    expect(label, findsOneWidget);

    // The label sits above the autoplay song, after the manual one.
    final labelY = tester.getTopLeft(label).dy;
    final autoplayY = tester.getTopLeft(find.text(_c.title)).dy;
    final manualY = tester.getTopLeft(find.text(_b.title)).dy;
    expect(labelY, lessThan(autoplayY));
    expect(manualY, lessThan(labelY));
  });

  testWidgets('removing an upcoming song keeps the current song and can undo', (
    tester,
  ) async {
    final fake = _FakePlayerNotifier();
    await _pumpQueue(tester, fake);

    await tester.tap(find.byTooltip('Remove from queue').first);
    await tester.pumpAndSettle();

    expect(fake.state.song, _a);
    expect(fake.state.currentIndex, 0);
    expect(fake.state.queue.map((song) => song.id), ['a', 'c']);
    expect(fake.state.autoplayIds, contains(_c.id));
    expect(find.text(_b.title), findsNothing);

    expect(find.text('Undo'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    expect(fake.state.song, _a);
    expect(fake.state.currentIndex, 0);
    expect(fake.state.queue.map((song) => song.id), ['a', 'b', 'c']);
  });

  testWidgets('tapping an upcoming song jumps to it', (tester) async {
    final fake = _FakePlayerNotifier();
    await _pumpQueue(tester, fake);

    await tester.tap(find.text(_c.title));
    await tester.pumpAndSettle();

    expect(fake.state.song, _c);
    expect(fake.state.currentIndex, 2);
  });

  testWidgets('empty queue shows a friendly empty state', (tester) async {
    final fake = _FakePlayerNotifier();
    await _pumpQueue(tester, fake);

    // Removing everything is only possible through the model here; the screen
    // still has to render the empty state when no song is current.
    fake.clear();
    await tester.pumpAndSettle();

    expect(find.text('Your queue is empty'), findsOneWidget);
  });
}
