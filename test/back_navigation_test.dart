import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nictune/app.dart';
import 'package:nictune/core/providers/history_providers.dart';
import 'package:nictune/core/providers/storage_providers.dart';
import 'package:nictune/core/theme/app_colors.dart';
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
import 'package:nictune/features/library/playlist_detail_screen.dart';
import 'package:nictune/shared/widgets/floating_nav_bar.dart';

const _song = Song(
  id: 'trending',
  title: 'Trending Song',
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

final _playlist = Playlist(
  id: 'road-trip',
  name: 'Road Trip',
  songIds: const ['trending'],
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

class _EmptyHistoryRepository implements HistoryRepository {
  @override
  Future<void> addEntry(Song song) async {}

  @override
  Future<List<Song>> getRecent({int limit = 50}) async => const [];

  @override
  Stream<List<Song>> watchRecent({int limit = 50}) =>
      Stream<List<Song>>.value(const []);

  @override
  Future<RemovedHistoryEntry?> removeSong(String songId) async => null;

  @override
  Future<void> restoreEntry(RemovedHistoryEntry entry) async {}

  @override
  Future<void> clear() async {}
}

class _EmptyLikesRepository implements LikesRepository {
  @override
  Stream<List<Song>> watchLikedSongs() => Stream<List<Song>>.value(const []);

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
  Future<List<Song>> getPlaylistSongs(String playlistId) async => [_song];

  @override
  Future<List<Song>> getSongsByIds(List<String> songIds) async {
    return [_song];
  }
}

Future<void> _pumpApp(
  WidgetTester tester, {
  _FakeSettingsRepository? settings,
  HomeShelfLoader? shelfLoader,
}) async {
  final settingsRepository =
      settings ?? _FakeSettingsRepository(const AppSettings(userName: 'Sam'));

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(settingsRepository),
        homeShelfLoaderProvider.overrideWithValue(
          shelfLoader ?? (_) => Stream<HomeShelf>.value(_trendingShelf),
        ),
        safeHistoryRepositoryProvider.overrideWithValue(
          _EmptyHistoryRepository(),
        ),
        likesRepositoryProvider.overrideWithValue(_EmptyLikesRepository()),
        playlistRepositoryProvider.overrideWithValue(_FakePlaylistRepository()),
      ],
      child: const NictuneApp(),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tapTab(WidgetTester tester, IconData icon) async {
  await tester.tap(
    find.descendant(
      of: find.byType(FloatingNavBar),
      matching: find.byIcon(icon),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pressBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

Color? _tabColor(WidgetTester tester, IconData icon) {
  final container = tester.widget<AnimatedContainer>(
    find
        .ancestor(
          of: find.descendant(
            of: find.byType(FloatingNavBar),
            matching: find.byIcon(icon),
          ),
          matching: find.byType(AnimatedContainer),
        )
        .first,
  );
  return (container.decoration as BoxDecoration?)?.color;
}

void _expectHomeSelected(WidgetTester tester, {IconData? previousTab}) {
  expect(find.text('Hi, Sam'), findsOneWidget);
  expect(_tabColor(tester, Icons.home_rounded), AppColors.accentLime);
  if (previousTab != null) {
    expect(_tabColor(tester, previousTab), isNot(AppColors.accentLime));
  }
}

void main() {
  testWidgets('Library -> back -> Home', (tester) async {
    await _pumpApp(tester);
    await _tapTab(tester, Icons.library_music_rounded);
    expect(find.text('My Music'), findsOneWidget);

    await _pressBack(tester);

    _expectHomeSelected(tester, previousTab: Icons.library_music_rounded);
  });

  testWidgets('Search -> back -> Home', (tester) async {
    await _pumpApp(tester);
    await _tapTab(tester, Icons.search_rounded);
    expect(find.byType(TextField), findsOneWidget);

    await _pressBack(tester);

    _expectHomeSelected(tester, previousTab: Icons.search_rounded);
  });

  testWidgets('History -> back -> Home', (tester) async {
    await _pumpApp(tester);
    await _tapTab(tester, Icons.history_rounded);
    expect(find.text('History'), findsOneWidget);

    await _pressBack(tester);

    _expectHomeSelected(tester, previousTab: Icons.history_rounded);
  });

  testWidgets('Liked -> back -> Home', (tester) async {
    await _pumpApp(tester);
    await _tapTab(tester, Icons.favorite_rounded);
    expect(find.text('Liked Songs'), findsOneWidget);

    await _pressBack(tester);

    _expectHomeSelected(tester, previousTab: Icons.favorite_rounded);
  });

  testWidgets('Home avatar -> Profile (full screen) -> back -> Home', (
    tester,
  ) async {
    await _pumpApp(tester);
    await tester.tap(find.byTooltip('Profile'));
    await tester.pumpAndSettle();
    expect(find.text('Your Nictune space'), findsOneWidget);
    expect(find.byType(FloatingNavBar), findsNothing);

    await _pressBack(tester);

    _expectHomeSelected(tester);
  });

  testWidgets('Search: back unfocuses the field, then returns Home', (
    tester,
  ) async {
    await _pumpApp(tester);
    await _tapTab(tester, Icons.search_rounded);

    await tester.tap(find.byType(TextField));
    await tester.pump();
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.focusNode!.hasFocus, isTrue);

    await _pressBack(tester);
    expect(field.focusNode!.hasFocus, isFalse);
    expect(_tabColor(tester, Icons.search_rounded), AppColors.accentLime);
    expect(_tabColor(tester, Icons.home_rounded), isNot(AppColors.accentLime));

    await _pressBack(tester);
    _expectHomeSelected(tester, previousTab: Icons.search_rounded);
  });

  testWidgets('Search: closing the keyboard clears focus for the next back', (
    tester,
  ) async {
    addTearDown(tester.view.resetViewInsets);
    await _pumpApp(tester);
    await _tapTab(tester, Icons.search_rounded);
    await tester.tap(find.byType(TextField));
    await tester.pump();

    tester.view.viewInsets = const FakeViewPadding(bottom: 900);
    await tester.pump();
    expect(
      View.of(tester.element(find.byType(TextField))).viewInsets.bottom,
      greaterThan(0),
    );
    tester.view.viewInsets = const FakeViewPadding(bottom: 0);
    await tester.pumpAndSettle();
    expect(
      View.of(tester.element(find.byType(TextField))).viewInsets.bottom,
      0,
    );

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.focusNode!.hasFocus, isFalse);

    await _pressBack(tester);
    _expectHomeSelected(tester, previousTab: Icons.search_rounded);
  });

  testWidgets('Profile dialog closes before returning Home', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.byTooltip('Profile'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Your name'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);

    await _pressBack(tester);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Your Nictune space'), findsOneWidget);
    expect(find.byType(FloatingNavBar), findsNothing);

    await _pressBack(tester);
    _expectHomeSelected(tester);
  });

  testWidgets('Content language screen saves the choice and refreshes Home', (
    tester,
  ) async {
    final settings = _FakeSettingsRepository(
      const AppSettings(userName: 'Sam'),
    );
    final requested = <ContentLanguage>[];
    await _pumpApp(
      tester,
      settings: settings,
      shelfLoader: (language) {
        requested.add(language);
        return Stream<HomeShelf>.value(_trendingShelf);
      },
    );
    expect(requested, [ContentLanguage.malayalam]);

    await tester.tap(find.byTooltip('Profile'));
    await tester.pumpAndSettle();
    expect(find.text('Content language'), findsOneWidget);
    expect(find.text('Malayalam'), findsOneWidget);
    expect(find.byIcon(Icons.language_rounded), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);
    expect(find.byIcon(Icons.check_rounded), findsNothing);

    await tester.tap(find.byKey(const ValueKey('content-language-row')));
    await tester.pumpAndSettle();
    expect(find.text('Content language'), findsOneWidget);
    expect(find.byType(FloatingNavBar), findsNothing);
    for (final language in ContentLanguage.values) {
      expect(find.byKey(ValueKey('language-${language.name}')), findsOneWidget);
    }
    expect(
      find.byKey(const ValueKey('language-check-malayalam')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('language-check-tamil')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('language-tamil')));
    await tester.pumpAndSettle();
    // Let the Home reload finish past the old shelf stream cancellation.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pumpAndSettle();
    expect(settings.read().contentLanguage, ContentLanguage.tamil);
    expect(find.byKey(const ValueKey('language-check-tamil')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('language-check-malayalam')),
      findsNothing,
    );
    expect(requested.last, ContentLanguage.tamil);

    await _pressBack(tester);
    expect(find.text('Your Nictune space'), findsOneWidget);
    expect(find.text('Tamil'), findsOneWidget);

    await _pressBack(tester);
    _expectHomeSelected(tester);
  });

  testWidgets('Library -> playlist detail -> back -> Library -> back -> Home', (
    tester,
  ) async {
    await _pumpApp(tester);
    await _tapTab(tester, Icons.library_music_rounded);
    expect(find.text('Road Trip'), findsOneWidget);

    await tester.tap(find.text('Road Trip'));
    await tester.pumpAndSettle();
    expect(find.byType(PlaylistDetailScreen), findsOneWidget);

    await _pressBack(tester);
    expect(find.byType(PlaylistDetailScreen), findsNothing);
    expect(find.text('My Music'), findsOneWidget);
    expect(
      _tabColor(tester, Icons.library_music_rounded),
      AppColors.accentLime,
    );

    await _pressBack(tester);
    _expectHomeSelected(tester, previousTab: Icons.library_music_rounded);
  });

  testWidgets('Home -> back -> app exits', (tester) async {
    final platformCalls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        platformCalls.add(call);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await _pumpApp(tester);
    expect(find.text('Hi, Sam'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(
      platformCalls.where((call) => call.method == 'SystemNavigator.pop'),
      hasLength(1),
    );
    expect(find.text('Hi, Sam'), findsOneWidget);
  });
}
