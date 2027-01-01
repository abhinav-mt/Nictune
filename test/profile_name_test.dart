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

Future<_FakeSettingsRepository> _pumpProfile(WidgetTester tester) async {
  final settings = _FakeSettingsRepository(const AppSettings(userName: 'Sam'));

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

  await tester.tap(find.byTooltip('Profile'));
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const ValueKey('profile-name-tile')));
  await tester.pumpAndSettle();

  return settings;
}

void main() {
  testWidgets('saving the profile name updates Home without crashing', (
    tester,
  ) async {
    final settings = await _pumpProfile(tester);

    await tester.enterText(
      find.byKey(const ValueKey('profile-name-field')),
      'Alex',
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('profile-name-save')));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(settings.read().userName, 'Alex');
    expect(find.text('Alex'), findsOneWidget);
    expect(find.byKey(const ValueKey('profile-name-field')), findsNothing);
  });

  testWidgets('cancelling the name dialog closes it cleanly', (tester) async {
    final settings = await _pumpProfile(tester);

    await tester.enterText(
      find.byKey(const ValueKey('profile-name-field')),
      'Ignored',
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('profile-name-cancel')));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(settings.read().userName, 'Sam');
    expect(find.byKey(const ValueKey('profile-name-field')), findsNothing);
  });

  testWidgets('dismissing the name dialog by tapping outside is clean', (
    tester,
  ) async {
    final settings = await _pumpProfile(tester);

    await tester.enterText(
      find.byKey(const ValueKey('profile-name-field')),
      'Ignored',
    );
    await tester.pump();

    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(settings.read().userName, 'Sam');
    expect(find.byKey(const ValueKey('profile-name-field')), findsNothing);
  });

  testWidgets('dismissing the name dialog with the back button is clean', (
    tester,
  ) async {
    final settings = await _pumpProfile(tester);

    await tester.enterText(
      find.byKey(const ValueKey('profile-name-field')),
      'Ignored',
    );
    await tester.pump();

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(settings.read().userName, 'Sam');
    expect(find.byKey(const ValueKey('profile-name-field')), findsNothing);
  });
}
