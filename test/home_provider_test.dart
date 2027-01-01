import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nictune/core/providers/storage_providers.dart';
import 'package:nictune/data/storage/home_cache.dart';
import 'package:nictune/data/youtube/home_feed_service.dart';
import 'package:nictune/data/youtube/youtube_exceptions.dart';
import 'package:nictune/domain/models/app_settings.dart';
import 'package:nictune/domain/models/content_language.dart';
import 'package:nictune/domain/models/song.dart';
import 'package:nictune/domain/repositories/settings_repository.dart';
import 'package:nictune/features/home/home_provider.dart';

const _trendingSong = Song(
  id: 'trending',
  title: 'Trending Song',
  artist: 'Artist',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);

const _newSong = Song(
  id: 'new',
  title: 'New Song',
  artist: 'Artist',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);

const _topSong = Song(
  id: 'top',
  title: 'Top Song',
  artist: 'Artist',
  thumbnailUrl: '',
  duration: Duration(minutes: 4),
);

const _hindiSong = Song(
  id: 'hindi',
  title: 'Hindi Bollywood Song',
  artist: 'T-Series',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);

const _malayalamSong = Song(
  id: 'malayalam',
  title: 'Malayalam Song',
  artist: 'Muzik247',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);

class _FakeSettingsRepository implements SettingsRepository {
  AppSettings _settings = const AppSettings();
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

HomeShelf _shelf({
  required String key,
  required String title,
  required HomeShelfKind kind,
  required int order,
  HomeFeedCategory? category,
  List<Song> songs = const [],
  List<HomeCard> cards = const [],
}) {
  return HomeShelf(
    key: key,
    title: title,
    kind: kind,
    order: order,
    category: category,
    songs: songs,
    cards: cards,
  );
}

HomeShelf _songShelf(
  String key,
  String title,
  HomeFeedCategory category,
  int order,
  Song song,
) {
  return _shelf(
    key: key,
    title: title,
    kind: HomeShelfKind.songs,
    order: order,
    category: category,
    songs: [song],
    cards: [
      HomeCard(
        key: 'song:${song.id}',
        title: song.title,
        subtitle: song.artist,
        typeLabel: 'Song',
        songs: [song],
        singleSong: true,
      ),
    ],
  );
}

List<HomeShelf> _baseShelves() {
  return [
    _songShelf(
      'trending',
      'Trending now',
      HomeFeedCategory.trending,
      0,
      _trendingSong,
    ),
    _shelf(
      key: 'playlists',
      title: 'Top daily playlists',
      kind: HomeShelfKind.playlists,
      order: 3,
      cards: const [
        HomeCard(
          key: 'collection:melody',
          title: 'Malayalam Melody',
          subtitle: 'Malayalam · 1 song',
          typeLabel: 'Playlist',
          songs: [_malayalamSong],
        ),
      ],
    ),
    _songShelf(
      'newReleases',
      'New releases',
      HomeFeedCategory.newReleases,
      1,
      _newSong,
    ),
    _songShelf('top', 'Top hits', HomeFeedCategory.top, 2, _topSong),
  ];
}

Stream<HomeShelf> _stream(List<HomeShelf> shelves) {
  return Stream<HomeShelf>.fromIterable(shelves);
}

class _MemoryHomeCache implements HomeCacheStore {
  final Map<ContentLanguage, List<HomeShelf>> _entries = {};
  final List<ContentLanguage> reads = [];
  final List<ContentLanguage> writes = [];

  @override
  Future<List<HomeShelf>?> read(ContentLanguage language) async {
    reads.add(language);
    return _entries[language];
  }

  @override
  Future<void> write(ContentLanguage language, List<HomeShelf> shelves) async {
    writes.add(language);
    _entries[language] = shelves;
  }
}

ProviderContainer _container(
  HomeShelfLoader loader, {
  _FakeSettingsRepository? settings,
  HomeCacheStore? cache,
}) {
  final container = ProviderContainer(
    overrides: [
      homeShelfLoaderProvider.overrideWithValue(loader),
      settingsRepositoryProvider.overrideWithValue(
        settings ?? _FakeSettingsRepository(),
      ),
      homeCacheProvider.overrideWithValue(cache ?? _MemoryHomeCache()),
    ],
  );
  addTearDown(container.dispose);
  container.listen(homeProvider, (_, __) {});
  return container;
}

Future<void> _wait([int milliseconds = 30]) {
  return Future<void>.delayed(Duration(milliseconds: milliseconds));
}

void main() {
  test('starts loading and then exposes shelves and sections', () async {
    final completer = Completer<HomeShelf>();
    final container = _container((_) => Stream.fromFuture(completer.future));

    expect(container.read(homeProvider).status, HomeStatus.loading);

    completer.complete(
      _songShelf(
        'trending',
        'Trending now',
        HomeFeedCategory.trending,
        0,
        _trendingSong,
      ),
    );
    await _wait();

    final state = container.read(homeProvider);
    expect(state.status, HomeStatus.success);
    expect(state.shelves.map((shelf) => shelf.key), ['trending']);
    expect(state.sections['trending']?.songs, [_trendingSong]);
    expect(state.visibleShelves.first.title, 'Curated & trending');
  });

  test(
    'shows cached shelves immediately and refreshes in the background',
    () async {
      final cache = _MemoryHomeCache();
      await cache.write(ContentLanguage.malayalam, [
        _songShelf(
          'trending',
          'Trending now',
          HomeFeedCategory.trending,
          0,
          _malayalamSong,
        ),
      ]);
      cache.writes.clear();

      final refresh = StreamController<HomeShelf>();
      final loads = <ContentLanguage>[];
      final container = _container((language) {
        loads.add(language);
        return refresh.stream;
      }, cache: cache);

      await _wait();
      var state = container.read(homeProvider);
      expect(state.status, HomeStatus.success);
      expect(state.sections['trending']?.songs, [_malayalamSong]);
      expect(loads, [ContentLanguage.malayalam]);

      refresh.add(
        _songShelf(
          'trending',
          'Trending now',
          HomeFeedCategory.trending,
          0,
          _trendingSong,
        ),
      );
      await refresh.close();
      await _wait();

      state = container.read(homeProvider);
      expect(state.status, HomeStatus.success);
      expect(state.sections['trending']?.songs, [_trendingSong]);
      expect(cache.reads, [ContentLanguage.malayalam]);
      expect(cache.writes, [ContentLanguage.malayalam]);
    },
  );

  test('one failing shelf does not break Home', () async {
    final controller = StreamController<HomeShelf>();
    final container = _container((_) => controller.stream);
    await _wait();

    controller.add(
      _songShelf(
        'trending',
        'Trending now',
        HomeFeedCategory.trending,
        0,
        _trendingSong,
      ),
    );
    await _wait();
    controller.addError(const NoNetworkException());
    await _wait();

    var state = container.read(homeProvider);
    expect(state.status, HomeStatus.success);
    expect(state.shelves.map((shelf) => shelf.key), ['trending']);

    controller.add(
      _songShelf('top', 'Top hits', HomeFeedCategory.top, 2, _topSong),
    );
    await controller.close();
    await _wait();

    state = container.read(homeProvider);
    expect(state.status, HomeStatus.success);
    expect(state.shelves.map((shelf) => shelf.key), ['trending', 'top']);
  });

  test('language switch reloads Home with the new language', () async {
    final requested = <ContentLanguage>[];
    final settings = _FakeSettingsRepository();
    final container = _container((language) {
      requested.add(language);
      return _stream([
        _songShelf(
          'trending',
          'Trending now',
          HomeFeedCategory.trending,
          0,
          language == ContentLanguage.malayalam
              ? _malayalamSong
              : _trendingSong,
        ),
      ]);
    }, settings: settings);

    await _wait();
    expect(container.read(homeProvider).language, ContentLanguage.malayalam);
    expect(requested, [ContentLanguage.malayalam]);

    await container
        .read(homeProvider.notifier)
        .setLanguage(ContentLanguage.tamil);
    await _wait();

    final state = container.read(homeProvider);
    expect(requested, [ContentLanguage.malayalam, ContentLanguage.tamil]);
    expect(state.language, ContentLanguage.tamil);
    expect(state.sections['trending']?.songs, [_trendingSong]);
  });

  test('Malayalam language filter drops Hindi results', () {
    expect(matchesLanguage(_malayalamSong, ContentLanguage.malayalam), isTrue);
    expect(matchesLanguage(_hindiSong, ContentLanguage.malayalam), isFalse);
  });

  test('filtering uses loaded data without reloading', () async {
    var loads = 0;
    final container = _container((_) {
      loads += 1;
      return _stream(_baseShelves());
    });

    await _wait();
    expect(loads, 1);

    var state = container.read(homeProvider);
    expect(state.visibleShelves.map((shelf) => shelf.key), [
      'curated',
      'newReleases',
      'top',
      'playlists',
    ]);

    final notifier = container.read(homeProvider.notifier);
    notifier.setFilter(HomeFilter.trending);
    state = container.read(homeProvider);
    expect(state.visibleShelves.map((shelf) => shelf.key), ['curated']);
    expect(state.visibleShelves.single.cards, hasLength(1));

    notifier.setFilter(HomeFilter.newRelease);
    state = container.read(homeProvider);
    expect(state.visibleShelves.map((shelf) => shelf.key), [
      'curated',
      'newReleases',
    ]);

    notifier.setFilter(HomeFilter.top);
    state = container.read(homeProvider);
    expect(state.visibleShelves.map((shelf) => shelf.key), ['curated', 'top']);

    notifier.setFilter(HomeFilter.all);
    state = container.read(homeProvider);
    expect(state.visibleShelves.map((shelf) => shelf.key), [
      'curated',
      'newReleases',
      'top',
      'playlists',
    ]);
    expect(loads, 1);
  });

  test('maps a YouTube failure to the failure state', () async {
    final container = _container(
      (_) => Stream<HomeShelf>.error(const NoNetworkException()),
    );

    await _wait();

    final state = container.read(homeProvider);
    expect(state.status, HomeStatus.failure);
    expect(state.error, contains('No internet connection'));
    expect(state.shelves, isEmpty);
  });

  test('maps an empty stream to a friendly failure message', () async {
    final container = _container((_) => const Stream<HomeShelf>.empty());

    await _wait();

    final state = container.read(homeProvider);
    expect(state.status, HomeStatus.failure);
    expect(state.error, contains('No songs found'));
  });

  test('refresh reloads while keeping existing content visible', () async {
    final secondLoad = Completer<HomeShelf>();
    var loads = 0;
    final container = _container((_) {
      loads += 1;
      if (loads == 1) return _stream(_baseShelves());
      return Stream.fromFuture(secondLoad.future);
    });

    await _wait();
    expect(container.read(homeProvider).shelves, hasLength(4));

    final refreshing = container.read(homeProvider.notifier).refresh();
    final during = container.read(homeProvider);
    expect(during.status, HomeStatus.loading);
    expect(during.shelves, hasLength(4));

    secondLoad.complete(
      _songShelf(
        'newReleases',
        'New releases',
        HomeFeedCategory.newReleases,
        1,
        _topSong,
      ),
    );
    await refreshing;
    await _wait();

    final state = container.read(homeProvider);
    expect(state.status, HomeStatus.success);
    expect(state.shelves.map((shelf) => shelf.key), contains('newReleases'));
    expect(loads, 2);
  });
}
