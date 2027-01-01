import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nictune/core/providers/storage_providers.dart';
import 'package:nictune/domain/models/app_settings.dart';
import 'package:nictune/domain/models/content_language.dart';
import 'package:nictune/domain/models/song.dart';
import 'package:nictune/domain/repositories/settings_repository.dart';
import 'package:nictune/features/search/search_provider.dart';

const _first = Song(
  id: 'first',
  title: 'First Result',
  artist: 'Artist',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);

const _second = Song(
  id: 'second',
  title: 'Second Result',
  artist: 'Artist',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);

class _FakeSettingsRepository implements SettingsRepository {
  AppSettings _settings = const AppSettings();

  @override
  Stream<AppSettings> watchSettings() async* {
    yield _settings;
  }

  @override
  Future<AppSettings> getSettings() async => _settings;

  @override
  AppSettings read() => _settings;

  @override
  Future<void> save(AppSettings settings) async {
    _settings = settings;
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

ProviderContainer _container({
  required SongSearcher searcher,
  _FakeSettingsRepository? settings,
  Duration debounce = const Duration(milliseconds: 20),
}) {
  final container = ProviderContainer(
    overrides: [
      searchDebounceProvider.overrideWithValue(debounce),
      songSearcherProvider.overrideWithValue(searcher),
      settingsRepositoryProvider.overrideWithValue(
        settings ?? _FakeSettingsRepository(),
      ),
    ],
  );
  addTearDown(container.dispose);
  // Keep the notifier alive for the duration of the test.
  container.listen(searchProvider, (_, __) {});
  return container;
}

Future<void> _wait([int milliseconds = 40]) {
  return Future<void>.delayed(Duration(milliseconds: milliseconds));
}

void main() {
  test('debounces rapid typing and searches only the latest query', () async {
    final queries = <String>[];
    final container = _container(
      searcher: (query) async {
        queries.add(query);
        return [_first];
      },
    );

    final notifier = container.read(searchProvider.notifier);
    notifier.onQueryChanged('a');
    notifier.onQueryChanged('ab');
    notifier.onQueryChanged('abc');

    await _wait(5);
    expect(queries, isEmpty);

    await _wait();
    expect(queries, ['abc']);
    expect(container.read(searchProvider).results, [_first]);
    expect(container.read(searchProvider).status, SearchStatus.success);
  });

  test('ignores a stale response from an older query', () async {
    final pending = <String, Completer<List<Song>>>{
      'first': Completer<List<Song>>(),
      'second': Completer<List<Song>>(),
    };

    final container = _container(searcher: (query) => pending[query]!.future);
    final notifier = container.read(searchProvider.notifier);

    notifier.onQueryChanged('first');
    await _wait();
    expect(container.read(searchProvider).status, SearchStatus.loading);

    notifier.onQueryChanged('second');
    await _wait();

    pending['second']!.complete([_second]);
    await _wait(5);

    expect(container.read(searchProvider).results, [_second]);

    // The older query finishes late and must not overwrite the newer one.
    pending['first']!.complete([_first]);
    await _wait(5);

    expect(container.read(searchProvider).results, [_second]);
    expect(container.read(searchProvider).query, 'second');
  });

  test('recent searches are newest first, deduped and capped at 15', () async {
    final settings = _FakeSettingsRepository();
    final container = _container(
      searcher: (query) async => const [],
      settings: settings,
    );
    final notifier = container.read(searchProvider.notifier);

    await notifier.addRecentSearch('Alpha');
    await notifier.addRecentSearch('beta');
    await notifier.addRecentSearch('alpha');

    expect(container.read(searchProvider).recentSearches, ['alpha', 'beta']);

    for (var i = 0; i < 20; i++) {
      await notifier.addRecentSearch('query $i');
    }

    final recent = container.read(searchProvider).recentSearches;
    expect(recent, hasLength(SearchNotifier.maxRecentSearches));
    expect(recent.first, 'query 19');
    expect(recent, isNot(contains('query 4')));
    expect((await settings.getSettings()).recentSearches, recent);

    await notifier.removeRecentSearch('query 19');
    expect(
      container.read(searchProvider).recentSearches,
      isNot(contains('query 19')),
    );

    await notifier.clearRecentSearches();
    expect(container.read(searchProvider).recentSearches, isEmpty);
    expect((await settings.getSettings()).recentSearches, isEmpty);
  });
}
