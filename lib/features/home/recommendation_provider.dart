import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/history_providers.dart';
import '../../core/providers/storage_providers.dart';
import '../../core/providers/youtube_providers.dart';
import '../../core/utils/debug_log.dart';
import '../../core/utils/startup_gate.dart';
import '../../data/recommendations/recommendation_service.dart';
import '../../domain/models/song.dart';
import '../../domain/repositories/history_repository.dart';
import 'home_provider.dart';

/// What the personalised part of Home should render.
enum RecommendationStatus {
  /// No result yet. Home shows the shelf skeleton.
  loading,

  /// Songs are available.
  ready,

  /// The user has no history or likes yet, so there is nothing to seed from.
  noSeeds,

  /// Seeds existed but no clean recommendations were found. Hide silently.
  hidden,

  /// Loading failed or timed out. Home offers Retry so the skeleton can never
  /// run forever.
  failed,
}

@immutable
class RecommendationState {
  const RecommendationState({
    this.status = RecommendationStatus.loading,
    this.songs = const [],
  });

  final RecommendationStatus status;
  final List<Song> songs;

  bool get hasSongs => songs.isNotEmpty;
}

/// Timeout for one radio or related request.
final recommendationCallTimeoutProvider = Provider<Duration>(
  (ref) => RecommendationService.defaultCallTimeout,
);

/// Overall timeout for building the whole shelf, including storage reads.
final recommendationShelfTimeoutProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 20),
);

/// Builds the recommendation service from the shared YouTube clients.
final recommendationServiceProvider = Provider<RecommendationService>((ref) {
  final radio = ref.watch(ytMusicBrowseClientProvider);
  final youtube = ref.watch(youtubeServiceProvider);

  return RecommendationService(
    loadRadioPage: (seed) async => (await radio.fetchPage(seed)).songs,
    loadRelated: youtube.getRelated,
    callTimeout: ref.watch(recommendationCallTimeoutProvider),
  );
});

/// Personalised recommendations, cached in memory for the app session.
///
/// Refreshes on pull-to-refresh and in the background after five new songs
/// actually start playing.
final recommendationProvider =
    NotifierProvider<RecommendationNotifier, RecommendationState>(
      RecommendationNotifier.new,
    );

class RecommendationNotifier extends Notifier<RecommendationState> {
  bool _disposed = false;
  bool _loading = false;
  bool _loadedOnce = false;
  int _generation = 0;
  int _playsSinceRefresh = 0;

  @override
  RecommendationState build() {
    // The shelf is a session cache: keep it alive while the user is on other
    // tabs and while a background refresh is in flight.
    ref.keepAlive();
    ref.onDispose(() => _disposed = true);

    ref.listen<int>(playbackCounterProvider, (previous, next) {
      final delta = next - (previous ?? next);
      if (delta <= 0) return;

      _playsSinceRefresh += delta;
      if (_playsSinceRefresh < 5) return;

      _playsSinceRefresh = 0;
      unawaited(_load(force: true));
    });

    unawaited(_scheduleInitialLoad());
    return const RecommendationState();
  }

  /// Recommendations are the last Home section to load: wait for the first
  /// frame and then for Home to have its first content (cache or network shelf)
  /// so they never slow down the main shelves.
  Future<void> _scheduleInitialLoad() async {
    await Future<void>.microtask(() {});
    await StartupGate.firstFrameOrImmediate;
    if (_disposed) return;
    if (StartupGate.isArmed && ref.mounted) {
      try {
        await ref
            .read(homeContentSignalProvider)
            .firstContent
            .timeout(const Duration(seconds: 5));
      } catch (_) {
        // Never leave recommendations stuck if Home stalled unexpectedly.
      }
    }
    if (_disposed || !ref.mounted) return;
    await _load();
  }

  /// Recomputes the shelf for a pull-to-refresh.
  Future<void> refresh() => _load(force: true);

  /// Retries the shelf from its error card.
  Future<void> retry() => _load(force: true);

  Future<void> _load({bool force = false}) async {
    if (_disposed) return;
    if (!force && _loadedOnce) return;
    if (_loading) return;

    _loading = true;
    final generation = ++_generation;
    final keepCurrentShelf = state.hasSongs;
    final stopwatch = Stopwatch()..start();
    final shelfTimeout = ref.read(recommendationShelfTimeoutProvider);

    if (!keepCurrentShelf) {
      state = const RecommendationState();
    }

    debugLog(
      'Recommendations: load start (force=$force, '
      'cached=${state.hasSongs}, timeout=${shelfTimeout.inSeconds}s)',
    );

    try {
      // The overall deadline guarantees the shelf leaves its skeleton even if
      // a storage read or a radio request misbehaves.
      final result = await _buildResult().timeout(shelfTimeout);
      if (_disposed || generation != _generation) return;

      // Only a useful result is cached for the session. Empty/error outcomes
      // are recomputed on the next manual refresh or after more plays.
      if (result.songs.isNotEmpty) _loadedOnce = true;

      if (!result.hasSeeds) {
        state = const RecommendationState(status: RecommendationStatus.noSeeds);
      } else if (result.songs.isEmpty) {
        state = const RecommendationState(status: RecommendationStatus.hidden);
      } else {
        state = RecommendationState(
          status: RecommendationStatus.ready,
          songs: result.songs,
        );
      }

      debugLog(
        'Recommendations: shelf ${state.status.name} songs=${state.songs.length} '
        'in ${stopwatch.elapsedMilliseconds}ms',
      );
    } on TimeoutException catch (error, stackTrace) {
      if (!ref.mounted || _disposed || generation != _generation) return;

      debugLog(
        'Recommendations: shelf timed out after '
        '${shelfTimeout.inSeconds}s\n$error\n$stackTrace',
      );
      _loadedOnce = false;
      if (!state.hasSongs) {
        state = const RecommendationState(status: RecommendationStatus.failed);
      }
    } catch (error, stackTrace) {
      // Tearing down the provider cancels in-flight storage streams. That is
      // expected and must not be reported as a recommendation failure.
      if (!ref.mounted || _disposed || generation != _generation) return;

      debugLog('Recommendations failed: $error\n$stackTrace');

      _loadedOnce = false;
      if (!state.hasSongs) {
        state = const RecommendationState(status: RecommendationStatus.failed);
      }
    } finally {
      if (generation == _generation) _loading = false;
    }
  }

  Future<RecommendationResult> _buildResult() async {
    // Use one-shot reads, never provider streams: watch streams may wait for a
    // change and would leave the shelf stuck until the 20s deadline.
    final history = await _loadHistory();
    debugLog('Recommendations: history loaded: ${history.length}');

    final liked = await _loadLiked();
    debugLog('Recommendations: likes loaded: ${liked.length}');

    if (history.isEmpty && liked.isEmpty) {
      debugLog(
        'Recommendations: no history or likes; skipping network and '
        'showing the empty card',
      );
      return const RecommendationResult();
    }

    final recentPlays = await _loadRecentPlayTimes();
    debugLog(
      'Recommendations: recent play times loaded: ${recentPlays.length}',
    );

    if (!ref.mounted) return const RecommendationResult();

    debugLog(
      'Recommendations inputs: history=${history.length} '
      'liked=${liked.length} recentPlays=${recentPlays.length}',
    );

    return ref
        .read(recommendationServiceProvider)
        .build(history: history, liked: liked, recentPlays: recentPlays);
  }

  Future<List<Song>> _loadHistory() async {
    final repository = ref.read(safeHistoryRepositoryProvider);
    if (repository == null) return const [];

    try {
      // Seeds are taken from the newest ~20 inside RecommendationService.
      return await repository.getRecent(limit: 200);
    } catch (error) {
      if (ref.mounted) {
        debugLog('Recommendation history unavailable: $error');
      }
      return const [];
    }
  }

  Future<Map<String, DateTime>> _loadRecentPlayTimes() async {
    final repository = ref.read(safeHistoryRepositoryProvider);
    if (repository case RecentPlayTimes source) {
      try {
        return await source.getRecentPlayTimes();
      } catch (error) {
        if (ref.mounted) {
          debugLog('Recommendation recent play times unavailable: $error');
        }
      }
    }
    return const {};
  }

  Future<List<Song>> _loadLiked() async {
    try {
      return await ref.read(likesRepositoryProvider).getLikedSongs();
    } catch (error) {
      if (ref.mounted) {
        debugLog('Recommendation likes unavailable: $error');
      }
      return const [];
    }
  }
}
