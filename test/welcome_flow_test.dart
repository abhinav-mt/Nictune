import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nictune/app.dart';
import 'package:nictune/core/providers/storage_providers.dart';
import 'package:nictune/data/youtube/home_feed_service.dart';
import 'package:nictune/domain/models/app_settings.dart';
import 'package:nictune/domain/models/content_language.dart';
import 'package:nictune/domain/models/song.dart';
import 'package:nictune/domain/repositories/settings_repository.dart';
import 'package:nictune/features/home/home_provider.dart';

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
  _FakeSettingsRepository([this._settings = const AppSettings()]);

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

Widget _app(_FakeSettingsRepository settings) {
  return ProviderScope(
    overrides: [
      settingsRepositoryProvider.overrideWithValue(settings),
      homeShelfLoaderProvider.overrideWithValue(
        (_) => Stream<HomeShelf>.value(_trendingShelf),
      ),
    ],
    child: const NictuneApp(),
  );
}

void main() {
  testWidgets('first launch captures and validates the name', (tester) async {
    final settings = _FakeSettingsRepository();

    await tester.pumpWidget(_app(settings));
    await tester.pumpAndSettle();

    expect(find.text('What should we call you?'), findsOneWidget);

    final continueButton = find.byKey(const ValueKey('welcome-continue'));
    final field = find.byKey(const ValueKey('welcome-name-field'));
    expect(continueButton, findsOneWidget);
    expect(field, findsOneWidget);
    expect(tester.widget<FilledButton>(continueButton).onPressed, isNull);

    await tester.enterText(field, '   ');
    await tester.pump();
    expect(tester.widget<FilledButton>(continueButton).onPressed, isNull);

    await tester.enterText(field, 'A' * 30);
    await tester.pump();
    expect(tester.widget<TextField>(field).controller?.text.length, 24);

    await tester.enterText(field, '  Alex  ');
    await tester.pump();
    expect(tester.widget<FilledButton>(continueButton).onPressed, isNotNull);

    await tester.tap(continueButton);
    await tester.pumpAndSettle();

    expect(settings.read().userName, 'Alex');
    expect(find.text('Hi, Alex'), findsOneWidget);
    expect(find.text('What should we call you?'), findsNothing);
  });

  testWidgets('a saved name skips the welcome screen', (tester) async {
    final settings = _FakeSettingsRepository(
      const AppSettings(userName: 'Maya'),
    );

    await tester.pumpWidget(_app(settings));
    await tester.pumpAndSettle();

    expect(find.text('What should we call you?'), findsNothing);
    expect(find.text('Hi, Maya'), findsOneWidget);
  });
}
