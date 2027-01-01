import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:nictune/domain/models/song.dart';
import 'package:nictune/features/player/now_playing_screen.dart';
import 'package:nictune/features/player/player_provider.dart';
import 'package:nictune/features/player/widgets/mini_player.dart';
import 'package:nictune/shared/widgets/accent_play_button.dart';
import 'package:nictune/shared/widgets/floating_nav_bar.dart';
import 'package:nictune/shared/widgets/seek_bar.dart';

const _song = Song(
  id: 'test-video-id',
  title: 'Test Song',
  artist: 'Test Artist',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);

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
  Future<void> playSong(
    Song song, {
    List<Song>? context,
    int? index,
    bool autoplayRelated = false,
  }) async => showSong(song);

  @override
  Future<void> togglePlayPause() async {
    state = state.copyWith(playing: !state.playing);
  }

  @override
  Future<void> seek(Duration position) async {
    state = state.copyWith(position: position);
  }
}

class _RestoredPlayerNotifier extends PlayerNotifier {
  @override
  PlayerState build() => const PlayerState();

  void restore(Song song) {
    state = PlayerState(
      song: song,
      duration: song.duration,
    );
  }

  @override
  Future<void> togglePlayPause() async {
    if (state.playing) {
      state = state.copyWith(playing: false);
      return;
    }
    state = state.copyWith(
      playing: false,
      processingState: PlayerProcessingState.loading,
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    state = state.copyWith(
      playing: true,
      processingState: PlayerProcessingState.ready,
    );
  }
}

void main() {
  testWidgets(
    'mini player shows the song, sits above nav, and opens now playing',
    (tester) async {
      final router = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) => Scaffold(
              body: Column(
                children: [
                  const Expanded(child: SizedBox.expand()),
                  const MiniPlayer(),
                  FloatingNavBar(currentIndex: 0, onTap: (_) {}),
                ],
              ),
            ),
          ),
          GoRoute(
            path: '/now-playing',
            builder: (context, state) => const NowPlayingScreen(),
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [playerProvider.overrideWith(_FakePlayerNotifier.new)],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Test Song'), findsNothing);

      final container = ProviderScope.containerOf(
        tester.element(find.byType(MiniPlayer)),
      );
      final notifier = container.read(playerProvider.notifier);
      (notifier as _FakePlayerNotifier).showSong(_song);

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Test Song'), findsOneWidget);
      expect(find.text('Test Artist'), findsOneWidget);

      final miniRect = tester.getRect(find.byType(MiniPlayer));
      final navRect = tester.getRect(find.byType(FloatingNavBar));
      expect(miniRect.bottom, lessThanOrEqualTo(navRect.top));

      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
      await tester.tap(find.byIcon(Icons.pause_rounded));
      await tester.pump();
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);

      await tester.tap(find.text('Test Song'));
      await tester.pumpAndSettle();

      expect(find.byType(NowPlayingScreen), findsOneWidget);
      expect(find.text('Now Playing'), findsWidgets);
      expect(find.text('Test Song'), findsOneWidget);
      expect(find.text('Test Artist'), findsOneWidget);
      expect(find.text('0:30'), findsOneWidget);
      expect(find.text('-2:30'), findsOneWidget);

      final seekRect = tester.getRect(find.byType(SeekBar));
      await tester.tapAt(
        Offset(seekRect.left + seekRect.width * 0.5, seekRect.center.dy),
      );
      await tester.pump();
      expect(find.text('1:30'), findsOneWidget);
      expect(find.text('-1:30'), findsOneWidget);

      await tester.tap(find.byType(AccentPlayButton));
      await tester.pump();
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.byType(MiniPlayer), findsOneWidget);
      expect(find.text('Test Song'), findsOneWidget);
    },
  );

  testWidgets(
    'restored song shows play icon without spinner, then spinner on tap',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerProvider.overrideWith(_RestoredPlayerNotifier.new),
          ],
          child: const MaterialApp(
            home: Scaffold(body: Center(child: MiniPlayer())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(MiniPlayer)),
      );
      final notifier =
          container.read(playerProvider.notifier) as _RestoredPlayerNotifier;
      notifier.restore(_song);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Test Song'), findsOneWidget);
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        0,
      );

      await tester.tap(find.byIcon(Icons.play_arrow_rounded));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);

      await tester.pump(const Duration(milliseconds: 20));
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    },
  );
}
