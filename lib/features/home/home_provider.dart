import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/settings_providers.dart';
import '../../core/providers/storage_providers.dart';
import '../../core/providers/youtube_providers.dart';
import '../../core/utils/debug_log.dart';
import '../../core/utils/startup_gate.dart';
// ignore: unnecessary_import
import '../../data/youtube/home_feed_service.dart';
import '../../data/youtube/youtube_exceptions.dart';
import '../../data/storage/home_cache.dart';
import '../../domain/models/app_settings.dart';
import '../../domain/models/content_language.dart';
import '../../domain/models/song.dart';

/// What the Home screen should render.
enum HomeStatus { loading, success, failure }

/// Filter chips shown above the Home content.
enum HomeFilter {
  all('All', null),
  newRelease('New Release', 'newReleases'),
  trending('Trending', 'trending'),
  top('Top', 'top');

  const HomeFilter(this.label, this.sectionKey);

  final String label;

  /// Category key used by [HomeShelf], or `null` for All.
  final String? sectionKey;
}

/// One read-only list opened from a Home card or "Show all".
@immutable
class HomeSection {
  const HomeSection({
    required this.key,
    required this.title,
    required this.subtitle,
    required this.typeLabel,
    required this.songs,
    this.sourceId,
    this.sourceType,
    this.isLoading = false,
    this.error,
  });

  final String key;
  final String title;
  final String subtitle;
  final String typeLabel;
  final List<Song> songs;

  /// Set when the card's songs still need to be loaded.
  final String? sourceId;
  final HomeSourceType? sourceType;
  final bool isLoading;
  final String? error;

  bool get isLazy => sourceId != null && songs.isEmpty;

  HomeSection copyWith({
    String? title,
    String? subtitle,
    String? typeLabel,
    List<Song>? songs,
    String? sourceId,
    HomeSourceType? sourceType,
    bool? isLoading,
    String? error,
  }) {
    return HomeSection(
      key: key,
      title: title ?? this.title,
      subtitle: subtitle ?? this.subtitle,
      typeLabel: typeLabel ?? this.typeLabel,
      songs: songs ?? this.songs,
      sourceId: sourceId ?? this.sourceId,
      sourceType: sourceType ?? this.sourceType,
      isLoading: isLoading ?? this.isLoading,
      error: error,
    );
  }
}

/// The whole Home state, retained so tab switches do not reload anything.
@immutable
class HomeState {
  const HomeState({
    this.status = HomeStatus.loading,
    this.language = ContentLanguage.malayalam,
    this.shelves = const [],
    this.sections = const {},
    this.error,
    this.isOffline = false,
    this.filter = HomeFilter.all,
  });

  final HomeStatus status;
  final ContentLanguage language;

  /// Base shelves only (trending, playlists, new releases, top, charts).
  /// "Curated & trending" is derived from the three category shelves.
  final List<HomeShelf> shelves;
  final Map<String, HomeSection> sections;
  final String? error;

  /// True when the last load failed because the device had no connection.
  final bool isOffline;
  final HomeFilter filter;

  static const Object _unset = Object();

  HomeState copyWith({
    HomeStatus? status,
    ContentLanguage? language,
    List<HomeShelf>? shelves,
    Map<String, HomeSection>? sections,
    Object? error = _unset,
    bool? isOffline,
    HomeFilter? filter,
  }) {
    return HomeState(
      status: status ?? this.status,
      language: language ?? this.language,
      shelves: shelves ?? this.shelves,
      sections: sections ?? this.sections,
      error: identical(error, _unset) ? this.error : error as String?,
      isOffline: isOffline ?? this.isOffline,
      filter: filter ?? this.filter,
    );
  }

  HomeShelf? shelfByKey(String key) {
    if (key == 'curated') return _buildCurated(HomeFilter.all);
    return _baseShelf(key);
  }

  HomeSection? sectionByKey(String key) => sections[key];

  HomeShelf? get curatedShelf => _buildCurated(HomeFilter.all);

  /// Shelves matching the active chip. Uses loaded data only, so switching
  /// filters never starts a request.
  List<HomeShelf> get visibleShelves {
    final result = <HomeShelf>[];
    final curated = _buildCurated(filter);
    if (curated != null) result.add(curated);

    for (final shelf in _sortedShelves) {
      // The trending shelf only feeds the "Curated & trending" featured row.
      if (shelf.key == 'trending') continue;

      final include = switch (filter) {
        HomeFilter.all => true,
        HomeFilter.newRelease => shelf.key == 'newReleases',
        HomeFilter.trending => false,
        HomeFilter.top => shelf.key == 'top',
      };
      if (include) result.add(shelf);
    }
    return List<HomeShelf>.unmodifiable(result);
  }

  List<HomeShelf> get _sortedShelves {
    final sorted = [...shelves]..sort((a, b) => a.order.compareTo(b.order));
    return sorted;
  }

  HomeShelf? _baseShelf(String key) {
    for (final shelf in shelves) {
      if (shelf.key == key) return shelf;
    }
    return null;
  }

  HomeShelf? _buildCurated(HomeFilter filter) {
    final cards = <HomeCard>[];
    for (final category in HomeFeedCategory.values) {
      if (!_curatedIncludes(filter, category)) continue;
      final shelf = _baseShelf(category.key);
      if (shelf == null || shelf.songs.isEmpty) continue;

      cards.add(
        HomeCard(
          key: shelf.key,
          title: _curatedTitle(language, category),
          subtitle:
              '${shelf.songs.length} ${shelf.songs.length == 1 ? 'song' : 'songs'}'
              ' · updated today',
          typeLabel: 'Playlist',
          songs: shelf.songs,
          coverUrl: shelf.songs.first.thumbnailUrl,
        ),
      );
    }

    if (cards.isEmpty) return null;
    return HomeShelf(
      key: 'curated',
      title: 'Curated & trending',
      kind: HomeShelfKind.featured,
      order: -1,
      cards: List<HomeCard>.unmodifiable(cards),
    );
  }

  bool _curatedIncludes(HomeFilter filter, HomeFeedCategory category) {
    return switch (filter) {
      HomeFilter.all => true,
      HomeFilter.newRelease => category == HomeFeedCategory.newReleases,
      HomeFilter.trending => category == HomeFeedCategory.trending,
      HomeFilter.top => category == HomeFeedCategory.top,
    };
  }

  String _curatedTitle(ContentLanguage language, HomeFeedCategory category) {
    return switch (category) {
      HomeFeedCategory.trending => '${language.displayName} Trending',
      HomeFeedCategory.newReleases => 'New ${language.displayName} Releases',
      HomeFeedCategory.top => '${language.displayName} Top Hits',
    };
  }
}

/// Loads one Home shelf stream. Overridable in tests without touching the
/// network.
typedef HomeShelfLoader = Stream<HomeShelf> Function(ContentLanguage language);

/// Loads songs for a lazily opened cover card.
typedef HomeCollectionLoader =
    Future<List<Song>> Function(
      String sourceId,
      HomeSourceType sourceType,
      ContentLanguage language,
    );

/// Builds the feed from targeted YouTube searches in the selected language.
final homeFeedServiceProvider = Provider<HomeFeedService>((ref) {
  return HomeFeedService(
    youtube: ref.watch(youtubeServiceProvider),
    ytMusic: ref.watch(ytMusicBrowseClientProvider),
    channelLearner: ref.watch(channelLanguageLearnerProvider),
  );
});

/// The shelf stream entry point used by [HomeNotifier].
final homeShelfLoaderProvider = Provider<HomeShelfLoader>((ref) {
  return ref.watch(homeFeedServiceProvider).load;
});

/// The lazy collection loader used by [HomeNotifier].
final homeCollectionLoaderProvider = Provider<HomeCollectionLoader>((ref) {
  return ref.watch(homeFeedServiceProvider).loadCollection;
});

/// Hive-backed stale-while-revalidate cache for Home shelves.
final homeCacheProvider = Provider<HomeCacheStore>((ref) {
  return const HiveHomeCacheStore();
});

/// Signals when Home first has something to show (cache or network) or has
/// settled on a failure. Recommendations wait for this so they never compete
/// with the first Home content.
class HomeContentSignal {
  final Completer<void> _first = Completer<void>();

  bool get isReady => _first.isCompleted;

  Future<void> get firstContent => _first.future;

  void markReady() {
    if (!_first.isCompleted) _first.complete();
  }
}

final homeContentSignalProvider = Provider<HomeContentSignal>((ref) {
  return HomeContentSignal();
});

/// App-wide Home state. Deliberately not auto-disposed so loaded shelves survive
/// tab switches and are only refreshed explicitly or when the language changes.
final homeProvider = NotifierProvider<HomeNotifier, HomeState>(
  HomeNotifier.new,
);

class HomeNotifier extends Notifier<HomeState> {
  /// Safety net beyond the per-request timeouts inside [HomeFeedService].
  /// Home must never stay on its skeleton if a shelf stream stalls.
  static const Duration _shelfSafetyTimeout = Duration(seconds: 20);

  bool _disposed = false;
  int _generation = 0;
  ContentLanguage _language = ContentLanguage.malayalam;
  StreamSubscription<HomeShelf>? _subscription;

  final Map<String, HomeShelf> _shelves = {};
  final Map<String, HomeSection> _sections = {};
  final Map<String, List<Song>> _lazySongs = {};
  final Set<String> _lazyLoading = {};

  @override
  HomeState build() {
    ref.onDispose(() {
      _disposed = true;
      unawaited(_subscription?.cancel());
    });

    ref.listen<AsyncValue<AppSettings>>(settingsProvider, (previous, next) {
      final language = next.value?.contentLanguage ?? ContentLanguage.malayalam;
      if (language == _language) return;
      _language = language;
      unawaited(_load(language, reset: true));
    });

    final initial =
        ref.read(settingsProvider).value?.contentLanguage ??
        ContentLanguage.malayalam;
    _language = initial;
    // Let the provider finish building before the first state assignment.
    unawaited(Future<void>.microtask(() => _load(initial, reset: true)));
    return HomeState(language: initial);
  }

  /// Persists the language and rebuilds every shelf for it.
  Future<void> setLanguage(ContentLanguage language) async {
    if (language == _language) return;

    _language = language;
    try {
      await ref.read(settingsRepositoryProvider).setContentLanguage(language);
    } catch (error) {
      debugLog('Saving content language failed: $error');
    }
    await _load(language, reset: true);
  }

  /// Reloads the current language. Existing shelves stay visible while the
  /// stream refreshes.
  Future<void> refresh() => _load(_language, reset: false);

  /// Alias used by the error state's Retry button.
  Future<void> retry() => _load(_language, reset: true);

  /// Loads songs for a card that was shown without them.
  Future<void> ensureSectionLoaded(String key) async {
    final section = _sections[key];
    if (section == null || !section.isLazy || section.isLoading) return;
    if (_lazySongs.containsKey(key)) return;

    final sourceId = section.sourceId;
    final sourceType = section.sourceType;
    if (sourceId == null || sourceType == null) return;

    _lazyLoading.add(key);
    _sections[key] = section.copyWith(isLoading: true, error: null);
    _publish(_generation);

    try {
      final songs = await ref.read(homeCollectionLoaderProvider)(
        sourceId,
        sourceType,
        state.language,
      );
      if (_disposed || !_sections.containsKey(key)) return;

      final loaded = List<Song>.unmodifiable(songs);
      _lazySongs[key] = loaded;
      _lazyLoading.remove(key);
      _sections[key] = section.copyWith(
        songs: loaded,
        isLoading: false,
        error: loaded.isEmpty ? 'No songs found in this list.' : null,
      );
      _publish(_generation);
    } catch (error) {
      if (_disposed || !_sections.containsKey(key)) return;
      debugLog('Home section $key load failed: $error');
      _lazyLoading.remove(key);
      _sections[key] = section.copyWith(
        isLoading: false,
        error: 'Could not load this list. Try again.',
      );
      _publish(_generation);
    }
  }

  /// Retries a lazy card after it failed or came back empty.
  Future<void> retrySection(String key) async {
    _lazySongs.remove(key);
    _lazyLoading.remove(key);
    await ensureSectionLoaded(key);
  }

  /// Switches the active chip instantly using already loaded data.
  void setFilter(HomeFilter filter) {
    if (filter == state.filter) return;
    state = state.copyWith(filter: filter);
  }

  Future<void> _load(ContentLanguage language, {required bool reset}) async {
    final loadWatch = Stopwatch()..start();
    final generation = ++_generation;
    final previous = _subscription;
    _subscription = null;

    if (reset) {
      _shelves.clear();
      _sections.clear();
      _lazySongs.clear();
      _lazyLoading.clear();
    }

    // Publish the loading state before cancelling the previous stream so a
    // pull-to-refresh keeps old shelves visible immediately.
    state = state.copyWith(
      status: HomeStatus.loading,
      language: language,
      shelves: reset ? const [] : state.shelves,
      sections: reset ? const {} : state.sections,
      error: null,
      isOffline: false,
    );

    await previous?.cancel();
    if (_isStale(generation)) return;

    // Stale-while-revalidate: show the last successful shelves for this
    // language immediately, then refresh silently in the background. Cache
    // reads start after the first frame so no Hive work or history cleanup
    // runs before the native splash is replaced by Home.
    if (reset) {
      await StartupGate.firstFrameOrImmediate;
      if (_isStale(generation)) return;
      List<HomeShelf>? cached;
      try {
        cached = await ref.read(homeCacheProvider).read(language);
      } catch (error) {
        debugLog('[Home] cache read failed: $error');
      }
      if (_isStale(generation)) return;

      if (cached != null && cached.isNotEmpty) {
        for (final shelf in cached) {
          if (shelf.isEmpty) continue;
          _shelves[shelf.key] = shelf;
          _addSections(shelf);
        }
        if (_shelves.isNotEmpty) {
          _publish(generation);
          StartupTimings.log(
            'home-cache-shown language=${language.name} '
            'shelves=${_shelves.length}',
          );
          debugLog(
            '[Home] cache hit language=${language.name} '
            'shelves=${_shelves.length} '
            'elapsed=${loadWatch.elapsedMilliseconds}ms',
          );
        } else {
          debugLog(
            '[Home] cache empty language=${language.name} '
            'elapsed=${loadWatch.elapsedMilliseconds}ms',
          );
        }
      } else {
        debugLog(
          '[Home] cache miss language=${language.name} '
          'elapsed=${loadWatch.elapsedMilliseconds}ms',
        );
      }
    }

    // Never start network work before the first frame is on screen.
    await StartupGate.firstFrameOrImmediate;
    if (_isStale(generation)) return;

    final Stream<HomeShelf> stream;
    try {
      stream = ref.read(homeShelfLoaderProvider)(language);
    } catch (error) {
      if (_isStale(generation)) return;
      _fail(error);
      return;
    }

    final networkWatch = Stopwatch()..start();
    var loggedFirstShelf = false;
    _subscription = stream
        .timeout(
          _shelfSafetyTimeout,
          onTimeout: (sink) {
            debugLog(
              'Home shelf stream stalled for '
              '${_shelfSafetyTimeout.inSeconds}s; showing error state',
            );
            sink.addError(
              TimeoutException(
                'Home shelves took too long to load.',
                _shelfSafetyTimeout,
              ),
            );
            sink.close();
          },
        )
        .listen(
          (shelf) {
            if (_isStale(generation)) return;
            if (shelf.isEmpty) return;
            _shelves[shelf.key] = shelf;
            _addSections(shelf);
            _publish(generation);
            if (!loggedFirstShelf) {
              loggedFirstShelf = true;
              StartupTimings.log(
                'home-network-first-shelf=${shelf.key} '
                'shelves=${_shelves.length}',
              );
              debugLog(
                '[Home] network shelf=${shelf.key} '
                'shelves=${_shelves.length} '
                'elapsed=${networkWatch.elapsedMilliseconds}ms',
              );
            }
          },
          onError: (Object error) {
            if (_isStale(generation)) return;
            debugLog('Home shelf stream error: $error');
            if (_shelves.isEmpty) _fail(error);
          },
          onDone: () {
            if (_isStale(generation)) return;
            if (_shelves.isEmpty) {
              // Keep a more specific stream error if one was already reported.
              if (state.error != null) return;
              final offline = ref
                  .read(homeFeedServiceProvider)
                  .lastLoadSawNetworkError;
              state = state.copyWith(
                status: HomeStatus.failure,
                error: offline
                    ? 'You are offline. Check your network and try again.'
                    : 'No songs found. Check your connection and try again.',
                isOffline: offline,
                shelves: const [],
                sections: const {},
              );
              ref.read(homeContentSignalProvider).markReady();
            } else {
              _publish(generation);
              _writeCache(language);
              debugLog(
                '[Home] network done language=${language.name} '
                'shelves=${_shelves.length} '
                'elapsed=${networkWatch.elapsedMilliseconds}ms',
              );
            }
          },
          cancelOnError: false,
        );
  }

  void _writeCache(ContentLanguage language) {
    final snapshot = _shelves.values.toList()
      ..sort((a, b) => a.order.compareTo(b.order));
    if (snapshot.isEmpty) return;
    final immutable = List<HomeShelf>.unmodifiable(snapshot);
    final cache = ref.read(homeCacheProvider);
    unawaited(
      cache.write(language, immutable).catchError((Object error) {
        debugLog('[Home] cache write failed: $error');
      }),
    );
  }

  void _addSections(HomeShelf shelf) {
    switch (shelf.kind) {
      case HomeShelfKind.songs:
        _sections[shelf.key] = HomeSection(
          key: shelf.key,
          title: shelf.title,
          subtitle:
              '${state.language.displayName} · '
              '${shelf.songs.length} ${shelf.songs.length == 1 ? 'song' : 'songs'}',
          typeLabel: 'Playlist',
          songs: shelf.songs,
        );
      case HomeShelfKind.playlists:
      case HomeShelfKind.charts:
        for (final card in shelf.cards) {
          final lazy = _lazySongs[card.key];
          _sections[card.key] = HomeSection(
            key: card.key,
            title: card.title,
            subtitle: card.subtitle,
            typeLabel: card.typeLabel,
            songs: lazy ?? card.songs,
            sourceId: lazy == null && card.isLazy ? card.sourceId : null,
            sourceType: card.sourceType,
            isLoading: _lazyLoading.contains(card.key),
          );
        }
      case HomeShelfKind.featured:
        break;
    }
  }

  void _publish(int generation) {
    if (_isStale(generation)) return;
    final sorted = _shelves.values.toList()
      ..sort((a, b) => a.order.compareTo(b.order));
    state = state.copyWith(
      status: HomeStatus.success,
      shelves: List<HomeShelf>.unmodifiable(sorted),
      sections: Map<String, HomeSection>.unmodifiable(_sections),
      error: null,
      isOffline: false,
    );
    if (sorted.isNotEmpty) ref.read(homeContentSignalProvider).markReady();
  }

  void _fail(Object error) {
    final offline = error is NoNetworkException;
    final message = error is YoutubeServiceException
        ? error.message
        : 'Could not load Home. Check your connection and try again.';
    state = state.copyWith(
      status: HomeStatus.failure,
      error: message,
      isOffline: offline,
    );
    ref.read(homeContentSignalProvider).markReady();
  }

  bool _isStale(int generation) => _disposed || generation != _generation;
}
