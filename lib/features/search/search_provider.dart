import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/storage_providers.dart';
import '../../core/providers/youtube_providers.dart';
import '../../data/youtube/youtube_exceptions.dart';
import '../../domain/models/song.dart';

/// What the search screen should render.
enum SearchStatus { idle, loading, success, failure }

/// A single search state kept alive while the user switches tabs.
@immutable
class SearchState {
  const SearchState({
    this.query = '',
    this.results = const [],
    this.status = SearchStatus.idle,
    this.error,
    this.isOffline = false,
    this.recentSearches = const [],
  });

  final String query;
  final List<Song> results;
  final SearchStatus status;
  final String? error;

  /// True when the last search failed because there was no connection.
  final bool isOffline;
  final List<String> recentSearches;

  bool get hasQuery => query.trim().isNotEmpty;

  bool get isSearching => status == SearchStatus.loading;

  static const Object _unset = Object();

  SearchState copyWith({
    String? query,
    List<Song>? results,
    SearchStatus? status,
    Object? error = _unset,
    bool? isOffline,
    List<String>? recentSearches,
  }) {
    return SearchState(
      query: query ?? this.query,
      results: results ?? this.results,
      status: status ?? this.status,
      error: identical(error, _unset) ? this.error : error as String?,
      isOffline: isOffline ?? this.isOffline,
      recentSearches: recentSearches ?? this.recentSearches,
    );
  }
}

/// Returns results for a query. Overridable in tests without a network.
typedef SongSearcher = Future<List<Song>> Function(String query);

/// The YouTube search entry point used by [SearchNotifier].
final songSearcherProvider = Provider<SongSearcher>((ref) {
  return ref.watch(youtubeServiceProvider).search;
});

/// Debounce applied while the user is typing.
final searchDebounceProvider = Provider<Duration>((ref) {
  return const Duration(milliseconds: 400);
});

/// App-wide search state. Deliberately not auto-disposed so the query and
/// results survive tab switches.
final searchProvider = NotifierProvider<SearchNotifier, SearchState>(
  SearchNotifier.new,
);

class SearchNotifier extends Notifier<SearchState> {
  static const int maxRecentSearches = 15;

  Timer? _debounce;
  int _generation = 0;
  bool _disposed = false;
  bool _recentDirty = false;
  Future<void> _persistChain = Future<void>.value();

  @override
  SearchState build() {
    ref.onDispose(() {
      _disposed = true;
      _debounce?.cancel();
    });
    unawaited(_loadRecentSearches());
    return const SearchState();
  }

  /// Called on every keystroke. Starts a debounced search for the latest query.
  void onQueryChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    final generation = ++_generation;

    if (trimmed.isEmpty) {
      state = state.copyWith(
        query: value,
        results: const [],
        status: SearchStatus.idle,
        error: null,
        isOffline: false,
      );
      return;
    }

    state = state.copyWith(
      query: value,
      results: const [],
      status: SearchStatus.loading,
      error: null,
      isOffline: false,
    );

    _debounce = Timer(ref.read(searchDebounceProvider), () {
      unawaited(_runSearch(trimmed, generation, recordRecent: true));
    });
  }

  /// Searches immediately, used by the keyboard's search action and by
  /// tapping a recent search.
  Future<void> submit([String? value]) async {
    _debounce?.cancel();
    final raw = value ?? state.query;
    final trimmed = raw.trim();
    final generation = ++_generation;

    if (trimmed.isEmpty) {
      state = state.copyWith(
        query: raw,
        results: const [],
        status: SearchStatus.idle,
        error: null,
        isOffline: false,
      );
      return;
    }

    state = state.copyWith(
      query: raw,
      results: const [],
      status: SearchStatus.loading,
      error: null,
      isOffline: false,
    );

    await _runSearch(trimmed, generation, recordRecent: true);
  }

  /// Re-runs the current query after an error.
  Future<void> retry() async {
    final query = state.query.trim();
    if (query.isEmpty) return;

    _debounce?.cancel();
    final generation = ++_generation;
    state = state.copyWith(
      results: const [],
      status: SearchStatus.loading,
      error: null,
      isOffline: false,
    );
    await _runSearch(query, generation, recordRecent: false);
  }

  /// Adds [query] to the recent list, newest first and without duplicates.
  Future<void> addRecentSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;

    final lower = trimmed.toLowerCase();
    final next = <String>[
      trimmed,
      ...state.recentSearches.where(
        (entry) => entry.trim().toLowerCase() != lower,
      ),
    ].take(maxRecentSearches).toList(growable: false);

    _recentDirty = true;
    state = state.copyWith(recentSearches: List<String>.unmodifiable(next));
    await _enqueuePersist(next);
  }

  Future<void> removeRecentSearch(String query) async {
    final lower = query.trim().toLowerCase();
    final next = state.recentSearches
        .where((entry) => entry.trim().toLowerCase() != lower)
        .toList(growable: false);

    _recentDirty = true;
    state = state.copyWith(recentSearches: List<String>.unmodifiable(next));
    await _enqueuePersist(next);
  }

  Future<void> clearRecentSearches() async {
    _recentDirty = true;
    state = state.copyWith(recentSearches: const []);
    await _enqueuePersist(const []);
  }

  Future<void> _runSearch(
    String query,
    int generation, {
    required bool recordRecent,
  }) async {
    try {
      final results = await ref.read(songSearcherProvider)(query);
      if (_isStale(generation)) return;

      // Search results are a language-signal observation source for the
      // learned channel map, even though search itself is not filtered.
      final learner = ref.read(channelLanguageLearnerProvider);
      await learner.ensureLoaded();
      if (_isStale(generation)) return;
      for (final song in results) {
        learner.observe(song);
      }

      state = state.copyWith(
        results: results,
        status: SearchStatus.success,
        error: null,
        isOffline: false,
      );
      if (recordRecent) await addRecentSearch(query);
    } on NoNetworkException catch (error) {
      if (_isStale(generation)) return;
      state = state.copyWith(
        results: const [],
        status: SearchStatus.failure,
        error: error.message,
        isOffline: true,
      );
    } on YoutubeServiceException catch (error) {
      if (_isStale(generation)) return;
      state = state.copyWith(
        results: const [],
        status: SearchStatus.failure,
        error: error.message,
        isOffline: false,
      );
    } catch (error) {
      if (_isStale(generation)) return;
      debugPrint('Search failed: $error');
      state = state.copyWith(
        results: const [],
        status: SearchStatus.failure,
        error: 'Search failed. Check your connection and try again.',
        isOffline: false,
      );
    }
  }

  bool _isStale(int generation) => _disposed || generation != _generation;

  Future<void> _loadRecentSearches() async {
    try {
      final settings = await ref.read(settingsRepositoryProvider).getSettings();
      if (_disposed || _recentDirty) return;
      state = state.copyWith(
        recentSearches: List<String>.unmodifiable(settings.recentSearches),
      );
    } catch (error) {
      // Storage is unavailable (for example in widget tests). Search still
      // works, it just will not remember recent queries.
      debugPrint('Recent searches load skipped: $error');
    }
  }

  Future<void> _enqueuePersist(List<String> recent) {
    final next = _persistChain.then((_) => _persistRecentSearches(recent));
    _persistChain = next;
    return next;
  }

  Future<void> _persistRecentSearches(List<String> recent) async {
    try {
      final repository = ref.read(settingsRepositoryProvider);
      final current = await repository.getSettings();
      if (_disposed) return;
      await repository.save(current.copyWith(recentSearches: recent));
    } catch (error) {
      debugPrint('Recent searches persist skipped: $error');
    }
  }
}
