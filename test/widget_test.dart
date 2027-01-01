import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nictune/app.dart';
import 'package:nictune/core/providers/history_providers.dart';
import 'package:nictune/core/providers/storage_providers.dart';
import 'package:nictune/data/youtube/home_feed_service.dart';
import 'package:nictune/domain/models/app_settings.dart';
import 'package:nictune/domain/models/content_language.dart';
import 'package:nictune/domain/models/song.dart';
import 'package:nictune/domain/repositories/history_repository.dart';
import 'package:nictune/domain/repositories/settings_repository.dart';
import 'package:nictune/features/home/home_provider.dart';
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

void main() {
  testWidgets('app renders the floating navigation bar', (tester) async {
    final settings = _FakeSettingsRepository(
      const AppSettings(userName: 'Sam'),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          homeShelfLoaderProvider.overrideWithValue(
            (_) => Stream<HomeShelf>.value(_trendingShelf),
          ),
        ],
        child: const NictuneApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(FloatingNavBar), findsOneWidget);
    expect(find.text('Hi, Sam'), findsOneWidget);

    for (final icon in const [
      Icons.home_rounded,
      Icons.search_rounded,
      Icons.library_music_rounded,
      Icons.history_rounded,
      Icons.favorite_rounded,
    ]) {
      expect(
        find.descendant(
          of: find.byType(FloatingNavBar),
          matching: find.byIcon(icon),
        ),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(
        of: find.byType(FloatingNavBar),
        matching: find.byIcon(Icons.person_rounded),
      ),
      findsNothing,
    );
  });

  testWidgets('history tab opens from the navigation bar', (tester) async {
    final settings = _FakeSettingsRepository(
      const AppSettings(userName: 'Sam'),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          homeShelfLoaderProvider.overrideWithValue(
            (_) => Stream<HomeShelf>.value(_trendingShelf),
          ),
          safeHistoryRepositoryProvider.overrideWithValue(
            _EmptyHistoryRepository(),
          ),
        ],
        child: const NictuneApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: find.byType(FloatingNavBar),
        matching: find.byIcon(Icons.history_rounded),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('History'), findsOneWidget);
    expect(find.text('No history yet'), findsOneWidget);
  });
}
