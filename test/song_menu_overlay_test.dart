import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nictune/app.dart';
import 'package:nictune/core/providers/history_providers.dart';
import 'package:nictune/core/providers/storage_providers.dart';
import 'package:nictune/core/theme/app_colors.dart';
import 'package:nictune/data/recommendations/recommendation_service.dart';
import 'package:nictune/data/storage/home_cache.dart';
import 'package:nictune/data/youtube/home_feed_service.dart';
import 'package:nictune/domain/models/app_settings.dart';
import 'package:nictune/domain/models/content_language.dart';
import 'package:nictune/domain/models/playlist.dart';
import 'package:nictune/domain/models/song.dart';
import 'package:nictune/domain/repositories/history_repository.dart';
import 'package:nictune/domain/repositories/likes_repository.dart';
import 'package:nictune/domain/repositories/playlist_repository.dart';
import 'package:nictune/domain/repositories/settings_repository.dart';
import 'package:nictune/features/home/home_provider.dart';
import 'package:nictune/features/home/recommendation_provider.dart';
import 'package:nictune/features/library/playlist_detail_screen.dart';
import 'package:nictune/features/search/search_provider.dart';
import 'package:nictune/shared/widgets/floating_nav_bar.dart';
import 'package:nictune/shared/widgets/song_actions.dart';

const _song = Song(
  id: 'menu-song',
  title: 'Menu Song',
  artist: 'Artist',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);

const _trendingShelf = HomeShelf(
  key: 'trending',
  title: 'Trending now',
  kind: HomeShelfKind.songs,
  order: 0,
  category: HomeFeedCategory.trending,
  songs: [_song],
);

const _featuredShelf = HomeShelf(
  key: 'featured',
  title: 'Featured',
  kind: HomeShelfKind.featured,
  order: 1,
  cards: [
    HomeCard(
      key: 'featured-card',
      title: 'Featured Mix',
      subtitle: 'Great songs',
      typeLabel: 'Playlist',
      songs: [_song],
    ),
  ],
);

final _playlist = Playlist(
  id: 'road-trip',
  name: 'Road Trip',
  songIds: const ['menu-song'],
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

class _FakeSettingsRepository implements SettingsRepository {
  _FakeSettingsRepository(this._settings);

  AppSettings _settings;
  final _controller = StreamController<AppSettings>.broadcast();

  @override
  Stream<AppSettings> watchSettings() async* {
    yield _settings;
    yield* _controller.stream;
  }

  @override
  Future<AppSettings> getSettings() async => _settings;

  @override
  AppSettings read() => _settings;

  @override
  Future<void> save(AppSettings settings) async {
    _settings = settings;
    if (!_controller.isClosed) _controller.add(settings);
  }

  @override
  Future<void> setUserName(String userName) async {
    await save(_settings.copyWith(userName: userName));
  }

  @override
  Future<void> setShuffle(bool shuffle) async {
    await save(_settings.copyWith(shuffle: shuffle));
  }

  @override
  Future<void> setRepeatMode(RepeatMode repeatMode) async {
    await save(_settings.copyWith(repeatMode: repeatMode));
  }

  @override
  Future<void> setContentLanguage(ContentLanguage language) async {
    await save(_settings.copyWith(contentLanguage: language));
  }
}

class _FakeHistoryRepository implements HistoryRepository {
  @override
  Future<void> addEntry(Song song) async {}

  @override
  Future<List<Song>> getRecent({int limit = 50}) async => [_song];

  @override
  Stream<List<Song>> watchRecent({int limit = 50}) =>
      Stream<List<Song>>.value(const [_song]);

  @override
  Future<RemovedHistoryEntry?> removeSong(String songId) async => null;

  @override
  Future<void> restoreEntry(RemovedHistoryEntry entry) async {}

  @override
  Future<void> clear() async {}
}

class _FakeLikesRepository implements LikesRepository {
  @override
  Stream<List<Song>> watchLikedSongs() =>
      Stream<List<Song>>.value(const [_song]);

  @override
  Future<List<Song>> getLikedSongs() async => const [_song];

  @override
  Future<bool> isLiked(String songId) async => songId == _song.id;

  @override
  Stream<bool> watchIsLiked(String songId) =>
      Stream<bool>.value(songId == _song.id);

  @override
  Future<void> like(Song song) async {}

  @override
  Future<void> unlike(String songId) async {}
}

class _FakePlaylistRepository implements PlaylistRepository {
  @override
  Stream<List<Playlist>> watchPlaylists() =>
      Stream<List<Playlist>>.value([_playlist]);

  @override
  Future<List<Playlist>> getPlaylists() async => [_playlist];

  @override
  Future<Playlist?> getPlaylist(String id) async =>
      id == _playlist.id ? _playlist : null;

  @override
  Future<Playlist> createPlaylist(String name, {String? coverUrl}) async {
    throw UnimplementedError();
  }

  @override
  Future<void> renamePlaylist(String playlistId, String name) async {}

  @override
  Future<void> setCover(String playlistId, String? coverUrl) async {}

  @override
  Future<void> deletePlaylist(String playlistId) async {}

  @override
  Future<void> addSong(String playlistId, Song song) async {}

  @override
  Future<void> removeSong(String playlistId, String songId) async {}

  @override
  Future<void> reorderSongs(
    String playlistId,
    int oldIndex,
    int newIndex,
  ) async {}

  @override
  Future<List<Song>> getPlaylistSongs(String playlistId) async => const [_song];

  @override
  Future<List<Song>> getSongsByIds(List<String> songIds) async => const [_song];
}

class _MemoryHomeCache implements HomeCacheStore {
  final Map<ContentLanguage, List<HomeShelf>> _entries = {};

  @override
  Future<List<HomeShelf>?> read(ContentLanguage language) async =>
      _entries[language];

  @override
  Future<void> write(ContentLanguage language, List<HomeShelf> shelves) async {
    _entries[language] = shelves;
  }
}

class _EmptyRecommendationService extends RecommendationService {
  _EmptyRecommendationService()
    : super(
        loadRadioPage: (_) async => const [],
        loadRelated: (_) async => const [],
      );

  @override
  Future<RecommendationResult> build({
    required List<Song> history,
    required List<Song> liked,
    List<Song> playlistSongs = const [],
    Map<String, DateTime> recentPlays = const {},
  }) async {
    return const RecommendationResult();
  }
}

Future<void> _pumpApp(
  WidgetTester tester, {
  List<HomeShelf> shelves = const [_trendingShelf],
}) async {
  // Use a typical portrait phone viewport. The popup menu opens downward from
  // a list row and must not cover the bottom navigation icon positions.
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(
          _FakeSettingsRepository(const AppSettings(userName: 'Sam')),
        ),
        homeShelfLoaderProvider.overrideWithValue(
          (_) => Stream<HomeShelf>.fromIterable(shelves),
        ),
        homeCacheProvider.overrideWithValue(_MemoryHomeCache()),
        safeHistoryRepositoryProvider.overrideWithValue(
          _FakeHistoryRepository(),
        ),
        likesRepositoryProvider.overrideWithValue(_FakeLikesRepository()),
        playlistRepositoryProvider.overrideWithValue(_FakePlaylistRepository()),
        songSearcherProvider.overrideWithValue((_) async => const [_song]),
        searchDebounceProvider.overrideWithValue(Duration.zero),
        recommendationServiceProvider.overrideWithValue(
          _EmptyRecommendationService(),
        ),
      ],
      child: const NictuneApp(),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _navIcon(IconData icon) {
  return find.descendant(
    of: find.byType(FloatingNavBar),
    matching: find.byIcon(icon),
  );
}

Future<void> _tapTab(WidgetTester tester, IconData icon) async {
  await tester.tap(_navIcon(icon));
  await tester.pumpAndSettle();
}

Future<void> _openSongMenu(WidgetTester tester) async {
  await tester.tap(find.byType(SongActionsMenuButton).first);
  await tester.pumpAndSettle();
  expect(find.text('Play next'), findsOneWidget);
}

Color? _tabColor(WidgetTester tester, IconData icon) {
  final container = tester.widget<AnimatedContainer>(
    find
        .ancestor(of: _navIcon(icon), matching: find.byType(AnimatedContainer))
        .first,
  );
  return (container.decoration as BoxDecoration?)?.color;
}

int _barrierCount(WidgetTester tester) {
  // Non-modal pages also put transparent barriers in the overlay, so
  // assertions compare against the count before a menu/sheet is opened.
  return find.byType(ModalBarrier).evaluate().length;
}

void _expectFullScreenBarrier(WidgetTester tester) {
  final screenSize = tester.view.physicalSize / tester.view.devicePixelRatio;
  final barrier = find.byType(ModalBarrier).last;
  expect(tester.getSize(barrier), screenSize);
  final widget = tester.widget<ModalBarrier>(barrier);
  if (widget.color != null) {
    // Transparent or subtle dark barrier only; never white or grey.
    expect(widget.color!.a, greaterThan(0));
    expect(widget.color!.computeLuminance(), lessThan(0.2));
  }
}

List<MapEntry<IconData, Offset>> _tabIconPoints(WidgetTester tester) {
  const icons = [
    Icons.home_rounded,
    Icons.search_rounded,
    Icons.library_music_rounded,
    Icons.history_rounded,
    Icons.favorite_rounded,
  ];
  return [
    for (final icon in icons) MapEntry(icon, tester.getCenter(_navIcon(icon))),
  ];
}

/// Opens the menu and taps each recorded tab-icon location. Each tap (and only
/// that tap) must dismiss the menu without switching tabs.
Future<void> _expectTabPointsOnlyDismissMenu(
  WidgetTester tester,
  List<MapEntry<IconData, Offset>> tabPoints,
  Future<void> Function() openMenu, {
  required void Function() expectStillOnScreen,
}) async {
  for (final entry in tabPoints) {
    final baselineBarriers = _barrierCount(tester);
    await openMenu();
    expect(_barrierCount(tester), baselineBarriers + 1);
    _expectFullScreenBarrier(tester);

    await tester.tapAt(entry.value);
    await tester.pumpAndSettle();

    expect(
      find.text('Play next'),
      findsNothing,
      reason: 'menu should close after tapping ${entry.key} position',
    );
    expect(_barrierCount(tester), baselineBarriers);
    expectStillOnScreen();
  }
}

void main() {
  testWidgets('History song menu closes when tapping any tab icon', (
    tester,
  ) async {
    await _pumpApp(tester);
    await _tapTab(tester, Icons.history_rounded);
    expect(find.text('History'), findsOneWidget);

    await _expectTabPointsOnlyDismissMenu(
      tester,
      _tabIconPoints(tester),
      () => _openSongMenu(tester),
      expectStillOnScreen: () {
        expect(find.text('History'), findsOneWidget);
        expect(_tabColor(tester, Icons.history_rounded), AppColors.accentLime);
        expect(
          _tabColor(tester, Icons.home_rounded),
          isNot(AppColors.accentLime),
        );
      },
    );
  });

  testWidgets('Liked song menu closes when tapping any tab icon', (
    tester,
  ) async {
    await _pumpApp(tester);
    await _tapTab(tester, Icons.favorite_rounded);
    expect(find.text('Liked Songs'), findsOneWidget);

    await _expectTabPointsOnlyDismissMenu(
      tester,
      _tabIconPoints(tester),
      () => _openSongMenu(tester),
      expectStillOnScreen: () {
        expect(find.text('Liked Songs'), findsOneWidget);
        expect(_tabColor(tester, Icons.favorite_rounded), AppColors.accentLime);
        expect(
          _tabColor(tester, Icons.home_rounded),
          isNot(AppColors.accentLime),
        );
      },
    );
  });

  testWidgets('Search result song menu closes when tapping any tab icon', (
    tester,
  ) async {
    await _pumpApp(tester);
    await _tapTab(tester, Icons.search_rounded);
    await tester.enterText(find.byType(TextField), 'test');
    await tester.pumpAndSettle();
    expect(find.text(_song.title), findsOneWidget);
    final tabPoints = _tabIconPoints(tester);

    await _expectTabPointsOnlyDismissMenu(
      tester,
      tabPoints,
      () => _openSongMenu(tester),
      expectStillOnScreen: () {
        expect(find.text(_song.title), findsOneWidget);
        expect(_tabColor(tester, Icons.search_rounded), AppColors.accentLime);
        expect(
          _tabColor(tester, Icons.home_rounded),
          isNot(AppColors.accentLime),
        );
      },
    );
  });

  testWidgets('Playlist detail song menu closes when tapping tab icon areas', (
    tester,
  ) async {
    await _pumpApp(tester);
    await _tapTab(tester, Icons.library_music_rounded);
    final tabPoints = _tabIconPoints(tester);

    await tester.tap(find.text('Road Trip'));
    await tester.pumpAndSettle();
    expect(find.byType(PlaylistDetailScreen), findsOneWidget);
    expect(find.byType(FloatingNavBar), findsNothing);

    await _expectTabPointsOnlyDismissMenu(
      tester,
      tabPoints,
      () => _openSongMenu(tester),
      expectStillOnScreen: () {
        expect(find.byType(PlaylistDetailScreen), findsOneWidget);
        expect(find.text(_song.title), findsOneWidget);
      },
    );
  });

  testWidgets('Home card menu closes when tapping any tab icon', (
    tester,
  ) async {
    await _pumpApp(tester, shelves: const [_trendingShelf, _featuredShelf]);
    expect(find.text('Hi, Sam'), findsOneWidget);
    expect(find.byTooltip('List options'), findsOneWidget);

    await _expectTabPointsOnlyDismissMenu(
      tester,
      _tabIconPoints(tester),
      () async {
        await tester.tap(find.byTooltip('List options'));
        await tester.pumpAndSettle();
        expect(find.text('Play next'), findsOneWidget);
      },
      expectStillOnScreen: () {
        expect(find.text('Hi, Sam'), findsOneWidget);
        expect(_tabColor(tester, Icons.home_rounded), AppColors.accentLime);
      },
    );
  });

  testWidgets('Home section song menu closes when tapping tab icon areas', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      shelves: const [
        HomeShelf(
          key: 'freshSongs',
          title: 'Fresh songs',
          kind: HomeShelfKind.songs,
          order: 1,
          category: HomeFeedCategory.newReleases,
          songs: [_song],
        ),
      ],
    );
    final tabPoints = _tabIconPoints(tester);
    expect(find.text('Fresh songs'), findsOneWidget);

    await tester.tap(find.text('Show all').first);
    await tester.pumpAndSettle();
    expect(find.text('Fresh songs'), findsWidgets);
    expect(find.byType(SongActionsMenuButton), findsOneWidget);
    expect(find.byType(FloatingNavBar), findsNothing);

    await _expectTabPointsOnlyDismissMenu(
      tester,
      tabPoints,
      () => _openSongMenu(tester),
      expectStillOnScreen: () {
        expect(find.text('Fresh songs'), findsWidgets);
        expect(find.byType(SongActionsMenuButton), findsOneWidget);
      },
    );
  });

  testWidgets('Android back closes the song menu before leaving History', (
    tester,
  ) async {
    await _pumpApp(tester);
    await _tapTab(tester, Icons.history_rounded);
    final baselineBarriers = _barrierCount(tester);
    await _openSongMenu(tester);
    expect(_barrierCount(tester), baselineBarriers + 1);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('Play next'), findsNothing);
    expect(_barrierCount(tester), baselineBarriers);
    expect(find.text('History'), findsOneWidget);
    expect(_tabColor(tester, Icons.history_rounded), AppColors.accentLime);

    // The next back still behaves as before and returns to Home.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Hi, Sam'), findsOneWidget);
  });

  testWidgets('Long-press sheet uses the root navigator overlay', (
    tester,
  ) async {
    await _pumpApp(tester);
    await _tapTab(tester, Icons.history_rounded);
    final baselineBarriers = _barrierCount(tester);
    final screenSize = tester.view.physicalSize / tester.view.devicePixelRatio;

    await tester.longPress(find.text(_song.title));
    await tester.pumpAndSettle();
    expect(find.text('Add to playlist'), findsOneWidget);
    expect(find.text('Remove from history'), findsOneWidget);
    expect(_barrierCount(tester), baselineBarriers + 1);
    _expectFullScreenBarrier(tester);
    // The sheet sits above the root shell, covering the bottom navigation area.
    final sheetRect = tester.getRect(find.byType(BottomSheet));
    expect(sheetRect.bottom, closeTo(screenSize.height, 0.01));
    expect(sheetRect.top, lessThan(screenSize.height - 68));

    // Tapping the barrier outside the sheet dismisses it only.
    await tester.tapAt(Offset(screenSize.width / 2, sheetRect.top - 24));
    await tester.pumpAndSettle();
    expect(find.text('Add to playlist'), findsNothing);
    expect(_barrierCount(tester), baselineBarriers);
    expect(find.text('History'), findsOneWidget);
    expect(_tabColor(tester, Icons.history_rounded), AppColors.accentLime);

    // Android back closes the sheet first and stays on History.
    await tester.longPress(find.text(_song.title));
    await tester.pumpAndSettle();
    expect(find.text('Add to playlist'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Add to playlist'), findsNothing);
    expect(_barrierCount(tester), baselineBarriers);
    expect(find.text('History'), findsOneWidget);
    expect(_tabColor(tester, Icons.history_rounded), AppColors.accentLime);
  });

  testWidgets('Add to playlist sheet uses the root navigator overlay', (
    tester,
  ) async {
    await _pumpApp(tester);
    await _tapTab(tester, Icons.history_rounded);
    final baselineBarriers = _barrierCount(tester);
    final screenSize = tester.view.physicalSize / tester.view.devicePixelRatio;

    await _openSongMenu(tester);
    await tester.tap(find.text('Add to playlist'));
    await tester.pumpAndSettle();
    expect(find.text('Add to playlist'), findsOneWidget);
    expect(find.text('Road Trip'), findsOneWidget);
    expect(_barrierCount(tester), baselineBarriers + 1);
    _expectFullScreenBarrier(tester);
    // The sheet sits above the root shell, covering the bottom navigation area.
    final sheetRect = tester.getRect(find.byType(BottomSheet));
    expect(sheetRect.bottom, closeTo(screenSize.height, 0.01));
    expect(sheetRect.top, lessThan(screenSize.height - 68));

    // Tapping the barrier outside the sheet dismisses it only.
    await tester.tapAt(Offset(screenSize.width / 2, sheetRect.top - 24));
    await tester.pumpAndSettle();
    expect(find.text('Add to playlist'), findsNothing);
    expect(_barrierCount(tester), baselineBarriers);
    expect(find.text('History'), findsOneWidget);
    expect(_tabColor(tester, Icons.history_rounded), AppColors.accentLime);

    // Android back closes the sheet first and stays on History.
    await _openSongMenu(tester);
    await tester.tap(find.text('Add to playlist'));
    await tester.pumpAndSettle();
    expect(find.text('Add to playlist'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Add to playlist'), findsNothing);
    expect(_barrierCount(tester), baselineBarriers);
    expect(find.text('History'), findsOneWidget);
    expect(_tabColor(tester, Icons.history_rounded), AppColors.accentLime);
  });

  testWidgets('History dialog uses the root navigator overlay', (tester) async {
    await _pumpApp(tester);
    await _tapTab(tester, Icons.history_rounded);
    final baselineBarriers = _barrierCount(tester);
    final tabPoints = _tabIconPoints(tester);
    final clearButton = find.byKey(const ValueKey('history-clear-button'));

    await tester.tap(clearButton);
    await tester.pumpAndSettle();
    expect(find.text('Clear history?'), findsOneWidget);
    expect(_barrierCount(tester), baselineBarriers + 1);
    _expectFullScreenBarrier(tester);

    // Tapping a tab icon dismisses the dialog only and must not switch tabs.
    await tester.tapAt(tabPoints.first.value);
    await tester.pumpAndSettle();
    expect(find.text('Clear history?'), findsNothing);
    expect(_barrierCount(tester), baselineBarriers);
    expect(find.text('History'), findsOneWidget);
    expect(_tabColor(tester, Icons.history_rounded), AppColors.accentLime);

    // Android back closes the dialog first and stays on History.
    await tester.tap(clearButton);
    await tester.pumpAndSettle();
    expect(find.text('Clear history?'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Clear history?'), findsNothing);
    expect(_barrierCount(tester), baselineBarriers);
    expect(find.text('History'), findsOneWidget);
    expect(_tabColor(tester, Icons.history_rounded), AppColors.accentLime);
  });
}
