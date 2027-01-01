import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../core/utils/debug_log.dart';
import '../../domain/models/content_language.dart';
import '../../domain/models/song.dart';
import '../../domain/models/video_metadata.dart';
import '../storage/channel_language_learner.dart';
import '../youtube/radio_service.dart';
import '../youtube/ytmusic_radio_client.dart';
import '../youtube/youtube_exceptions.dart';
import 'playback_queue.dart';
import 'radio_language_guard.dart';
import 'radio_sampler.dart';

/// The initial queue and current index for a playback request.
class QueueStart {
  const QueueStart(this.songs, this.startIndex);

  final List<Song> songs;
  final int startIndex;
}

/// Builds the starting queue for [song].
///
/// When [autoplayRelated] is true the context is ignored: a search or trending
/// result must start alone so "next" does not jump to another upload of the
/// same song. Autoplay then grows the queue from YouTube Music's radio.
QueueStart resolveQueueStart(
  Song song, {
  List<Song>? context,
  int? index,
  required bool autoplayRelated,
}) {
  if (autoplayRelated || context == null || context.isEmpty) {
    return QueueStart([song], 0);
  }

  final songs = List<Song>.of(context);
  var startIndex = index;
  if (startIndex == null ||
      startIndex < 0 ||
      startIndex >= songs.length ||
      songs[startIndex].id != song.id) {
    startIndex = songs.indexWhere((entry) => entry.id == song.id);
  }
  if (startIndex < 0) {
    songs.insert(0, song);
    startIndex = 0;
  }
  return QueueStart(songs, startIndex);
}

/// Fetches one YouTube Music radio page.
typedef RadioPageFetcher =
    Future<RadioPage> Function(Song seed, {String? continuation});

/// Fetches a fallback batch from the older radio chain.
typedef RadioFallbackFetcher =
    Future<List<Song>> Function(
      Song seed, {
      Set<String> excludeIds,
      Set<String> avoidGroupKeys,
    });

/// Loads the last-played timestamps used for recency down-weighting.
typedef RecentPlayTimesLoader = Future<Map<String, DateTime>> Function();

/// Loads the user's saved content-language setting.
typedef ContentLanguageLoader = Future<ContentLanguage> Function();

/// Fetches description/tags for one video without resolving stream URLs.
typedef VideoMetadataFetcher =
    Future<VideoMetadata?> Function(String videoId);

/// Diagnostics for one autoplay queue append.
@immutable
class RadioAppendRecord {
  const RadioAppendRecord({
    required this.batchLabel,
    required this.language,
    required this.guardApplied,
    required this.finalCheckDropped,
    required this.addedIds,
    required this.paths,
  });

  final String batchLabel;
  final ContentLanguage language;
  final bool guardApplied;
  final int finalCheckDropped;
  final List<String> addedIds;
  final List<String> paths;
}

enum _ReseedType {
  a('a'),
  b('b');

  const _ReseedType(this.label);
  final String label;
}

class _CandidatePool {
  const _CandidatePool({
    required this.songs,
    required this.lastContinuation,
    required this.pageCount,
    required this.sourcePaths,
    required this.firstPageSongs,
  });

  final List<Song> songs;
  final String? lastContinuation;
  final int pageCount;
  final Map<String, String> sourcePaths;
  final List<Song> firstPageSongs;
}

class _SampleOutcome {
  const _SampleOutcome({
    required this.result,
    required this.sourcePaths,
    required this.keepReasons,
    required this.guardApplied,
  });

  final RadioSampleResult result;
  final Map<String, String> sourcePaths;
  final Map<String, RadioGuardKeepReason> keepReasons;
  final bool guardApplied;
}

class _SampledBatch {
  const _SampledBatch({
    required this.seed,
    required this.result,
    required this.pageCount,
    required this.language,
    required this.sourcePaths,
    required this.keepReasons,
    required this.guardApplied,
  });

  final Song seed;
  final RadioSampleResult result;
  final int pageCount;
  final ContentLanguage? language;
  final Map<String, String> sourcePaths;
  final Map<String, RadioGuardKeepReason> keepReasons;
  final bool guardApplied;
}

class _RadioPlayState {
  bool fullPlayed = false;
  bool skippedEarly = false;
}

/// Grows a queue from YouTube Music's own radio queue.
///
/// Each fill collects the seed's first radio page plus up to two continuation
/// pages, drops wrong-language and over-long candidates, then samples a
/// top-heavy weighted batch from the top 40. Varied ordering comes from that
/// sampling, not from broad drift: the first picks stay in the seed's top 10,
/// and refills alternate between the original seed and a fully played radio
/// song so the queue cannot wander far from the original taste.
///
/// The older heuristic radio is only used when the InnerTube call fails or
/// returns no usable songs.
class RadioAutoplay {
  RadioAutoplay({
    required PlaybackQueue queue,
    required RadioPageFetcher fetchPage,
    RadioFallbackFetcher? fetchFallback,
    this.onQueueChanged,
    this.refillThreshold = 4,
    this.batchSize = 20,
    Random? random,
    DateTime Function()? now,
    this.loadRecentPlayTimes,
    this.channelLearner,
    this.loadContentLanguage,
    this.fetchVideoMetadata,
    this.metadataTimeout = const Duration(seconds: 4),
  }) : _queue = queue,
       _fetchPage = fetchPage,
       _fetchFallback = fetchFallback,
       _random = random ?? Random(),
       _now = now;

  /// YouTube radio can include long DJ sets; keep those out of the queue.
  static const Duration maxSongDuration = Duration(minutes: 12);

  /// First page followed by this many chained continuation pages.
  static const int continuationPages = 2;

  /// How many recent radio songs can seed a bounded-drift refill.
  static const int recentRadioWindow = 8;

  /// At most this many no-signal candidates get a light metadata verification.
  static const int maxMetadataVerifications = 5;

  /// A skip shorter than this down-weights the artist for the session.
  static const Duration skipThreshold = Duration(seconds: 20);
  static const double skipArtistFactor = 0.5;
  static const double fullPlayArtistFactor = 1.2;
  static const double maxArtistWeight = 1.6;

  final PlaybackQueue _queue;
  final RadioPageFetcher _fetchPage;
  final RadioFallbackFetcher? _fetchFallback;
  final void Function()? onQueueChanged;
  final Random _random;
  final DateTime Function()? _now;
  late final RadioSampler _sampler = RadioSampler(random: _random, now: _now);
  final RecentPlayTimesLoader? loadRecentPlayTimes;
  final ChannelLanguageLearner? channelLearner;
  final ContentLanguageLoader? loadContentLanguage;
  final VideoMetadataFetcher? fetchVideoMetadata;
  final Duration metadataTimeout;

  /// Refill when this many songs (after the current one) are left.
  final int refillThreshold;

  /// Target number of sampled picks per batch.
  final int batchSize;

  final Set<String> _playedIds = {};

  /// Session-only artist multipliers from skip/completion feedback.
  final Map<String, double> _artistWeights = {};

  /// Songs appended by autoplay in the current radio session.
  final Set<String> _radioAddedIds = {};

  /// Radio songs most recently started, capped to [recentRadioWindow].
  final List<Song> _recentRadioSongs = [];

  /// Playback outcome per radio song for bounded-drift reseed eligibility.
  final Map<String, _RadioPlayState> _radioPlayStates = {};

  /// Per-id video metadata cache for the optional light verification.
  final Map<String, VideoMetadata?> _metadataCache = {};
  final Map<String, Future<VideoMetadata?>> _inflightMetadata = {};

  /// Diagnostics for every successful autoplay append.
  final List<RadioAppendRecord> _appendRecords = [];

  Song? _originalSeed;
  ContentLanguage? _stationLanguage;
  String? _stationLanguageStep;
  bool _lastReseedWasB = false;
  String? _lastReseedLabel;
  bool _hasBuiltBatch = false;

  bool _enabled = false;
  int _generation = 0;
  bool _lastFillOffline = false;

  String? _continuation;

  Future<_CandidatePool?>? _prefetch;
  String? _prefetchId;
  Future<bool>? _inFlightFill;

  bool get enabled => _enabled;

  /// True when the last refill attempt failed because there was no connection.
  bool get lastFillOffline => _lastFillOffline;

  /// The last in-memory YouTube continuation token seen for this session.
  /// Kept for diagnostics only; refills reseed from fresh pages.
  String? get continuation => _continuation;

  /// Label of the last accepted batch: `a` (original seed) or `b` (drift).
  @visibleForTesting
  String? get lastReseedType => _lastReseedLabel;

  @visibleForTesting
  ContentLanguage? get stationLanguage => _stationLanguage;

  @visibleForTesting
  String? get stationLanguageStep => _stationLanguageStep;

  @visibleForTesting
  List<RadioAppendRecord> get appendRecords =>
      List<RadioAppendRecord>.unmodifiable(_appendRecords);

  /// Current session artist feedback multiplier for [artist].
  @visibleForTesting
  double artistWeight(String artist) =>
      _artistWeights[normalizeRadioArtist(artist)] ?? 1.0;

  int get _remaining {
    if (_queue.isEmpty || _queue.currentIndex < 0) return 0;
    return _queue.length - 1 - _queue.currentIndex;
  }

  /// Turns autoplay on or off. In-flight work from the previous generation is
  /// discarded so it cannot append to a newer queue.
  void reset({required bool enabled}) {
    _generation++;
    _enabled = enabled;
    _continuation = null;
    _originalSeed = null;
    _stationLanguage = null;
    _stationLanguageStep = null;
    _lastReseedWasB = false;
    _lastReseedLabel = null;
    _hasBuiltBatch = false;
    _prefetch = null;
    _prefetchId = null;
    _inFlightFill = null;
    _lastFillOffline = false;
    _recentRadioSongs.clear();
    _radioAddedIds.clear();
    _radioPlayStates.clear();
    _appendRecords.clear();
  }

  /// Records [song] as played in this session so it is never autoplayed again.
  void markPlayed(Song song) {
    _playedIds.add(song.id);
  }

  /// Records a skip of [song] after [played] of playback.
  ///
  /// Only skips under [skipThreshold] matter; they halve the artist's weight
  /// for later batches in this session.
  void recordSkip(Song song, {required Duration played}) {
    if (played >= skipThreshold) return;
    final state = _radioPlayStates[song.id];
    if (state != null) state.skippedEarly = true;
    _applyArtistWeight(song, skipArtistFactor, cap: double.infinity);
    debugLog(
      'Radio feedback skip video=${song.id} artist=${song.artist} '
      'played=${played.inSeconds}s weight=${artistWeight(song.artist)}',
    );
  }

  /// Records that [song] played to completion, raising its artist weight
  /// (capped at [maxArtistWeight]).
  void recordFullPlay(Song song) {
    final state = _radioPlayStates[song.id];
    if (state != null && !state.skippedEarly) state.fullPlayed = true;
    _applyArtistWeight(song, fullPlayArtistFactor, cap: maxArtistWeight);
    debugLog(
      'Radio feedback full video=${song.id} artist=${song.artist} '
      'weight=${artistWeight(song.artist)}',
    );
  }

  /// Called when [song] becomes the current song.
  ///
  /// Starts collecting the original seed's candidates immediately. Refills
  /// happen once four or fewer upcoming songs remain.
  void onSongStarted(Song song) {
    markPlayed(song);
    _noteRadioPlayStarted(song);
    if (!_enabled) return;

    if (_originalSeed == null) {
      _ensureSessionSeed(song);
      _startPrefetch(song);
    }

    if (_remaining <= refillThreshold) {
      unawaited(_startFill(song));
    }
  }

  /// Records the session's original seed. Language is resolved asynchronously
  /// once the first radio batch is available for the batch-vote fallback.
  void _ensureSessionSeed(Song seed) {
    if (_originalSeed != null) return;
    _originalSeed = seed;
    _lastReseedWasB = false;
  }

  /// Resolves the session language in a fixed order:
  /// 1. seed title/channel/tags/description (and learned channel),
  /// 2. vote across the first radio batch's clear signals (>= 40%),
  /// 3. user's contentLanguage setting (default Malayalam).
  Future<ContentLanguage> _resolveStationLanguage(
    Song seed,
    List<Song> voteBatch,
  ) async {
    final existing = _stationLanguage;
    if (existing != null) return existing;

    final learner = channelLearner;
    if (learner != null) {
      try {
        await learner.ensureLoaded();
      } catch (_) {}
    }

    var resolved =
        contentLanguageForSong(seed) ??
        learner?.learnedLanguageForChannel(seed.artist);
    var step = 'seed-metadata';

    if (resolved == null) {
      resolved = voteLanguageForSongs(
        voteBatch,
        channelLanguages: learner,
      );
      step = 'batch-vote';
    }

    if (resolved == null) {
      var setting = ContentLanguage.malayalam;
      final loader = loadContentLanguage;
      if (loader != null) {
        try {
          setting = await loader();
        } catch (error) {
          debugLog('Radio content language setting load failed: $error');
        }
      }
      resolved = setting;
      step = 'settings-default';
    }

    _stationLanguage = resolved;
    _stationLanguageStep = step;
    if (kDebugMode) {
      debugPrint(
        '[RadioLanguageGuard] seedLanguage seed=${seed.id} '
        'language=${resolved.displayName} step=$step '
        'voteBatch=${voteBatch.length}',
      );
    }
    return resolved;
  }

  /// Makes sure a next song exists, awaiting an in-flight fetch if needed.
  ///
  /// Returns `true` when the queue has a next song. It never clears the queue
  /// or stops playback; the caller pauses in place when this returns `false`.
  Future<bool> ensureNext() {
    if (!_enabled) return Future.value(false);
    if (_queue.currentIndex < _queue.length - 1) return Future.value(true);

    final seed =
        _queue.currentSong ??
        (_queue.songs.isNotEmpty ? _queue.songs.last : null);
    if (seed == null) return Future.value(false);
    return _startFill(seed);
  }

  void _startPrefetch(Song song) {
    if (_prefetchId == song.id && _prefetch != null) return;
    _prefetchId = song.id;
    _lastFillOffline = false;
    final generation = _generation;
    _prefetch = _fetchMergedPages(
      song,
      generation,
      batchLabel: 'first-page',
    );
  }

  Future<bool> _startFill(Song seed) {
    final inFlight = _inFlightFill;
    if (inFlight != null) return inFlight;

    final future = _fillOnce(seed);
    _inFlightFill = future;
    future.whenComplete(() {
      if (identical(_inFlightFill, future)) _inFlightFill = null;
    });
    return future;
  }

  Future<bool> _fillOnce(Song currentSeed) async {
    final generation = _generation;
    _ensureSessionSeed(currentSeed);
    final original = _originalSeed!;
    final initialFill = !_hasBuiltBatch;

    try {
      if (initialFill) {
        _CandidatePool? preloaded;
        final prefetch = _prefetch;
        if (prefetch != null && _prefetchId == original.id) {
          _prefetch = null;
          _prefetchId = null;
          preloaded = await prefetch;
        }
        if (_isStale(generation)) return false;

        final batch = await _buildBatch(
          original,
          generation: generation,
          allowFallback: true,
          batchLabel: 'first-page',
          preloaded: preloaded,
        );
        if (_isStale(generation)) return false;
        if (batch != null &&
            _acceptBatch(batch, type: _ReseedType.a, generation: generation)) {
          return true;
        }
        debugLog('Radio source: none (queue left unchanged)');
        return false;
      }

      // Bounded drift: after an (a) fill, try a fully played radio song as a
      // (b) seed. Never chain two (b) fills in a row.
      if (!_lastReseedWasB) {
        final driftSeed = _pickDriftSeed();
        if (driftSeed != null) {
          final driftBatch = await _buildBatch(
            driftSeed,
            generation: generation,
            allowFallback: false,
            batchLabel: 'reseed-b',
          );
          if (_isStale(generation)) return false;
          if (driftBatch != null && driftBatch.result.baseCount > 0) {
            final result = driftBatch.result;
            // >40% of eligible candidates failed the strict guard: discard
            // this drift batch and reseed from the original seed instead.
            final highDrop = result.guardCaught * 5 > result.baseCount * 2;
            if (!highDrop &&
                _acceptBatch(
                  driftBatch,
                  type: _ReseedType.b,
                  generation: generation,
                )) {
              return true;
            }
            if (highDrop) {
              debugLog(
                'Radio reseed=b seed=${driftSeed.id} discarded: '
                'guard dropped ${result.guardCaught}/${result.baseCount} '
                '(${((result.guardCaught / result.baseCount) * 100).round()}% '
                '> 40%)',
              );
            }
          }
          if (_isStale(generation)) return false;
        }
      }

      // Fresh (a) reseed: original seed, newly fetched pages, re-sampled.
      final anchorBatch = await _buildBatch(
        original,
        generation: generation,
        allowFallback: true,
        batchLabel: 'reseed-a',
      );
      if (_isStale(generation)) return false;
      if (anchorBatch != null &&
          _acceptBatch(
            anchorBatch,
            type: _ReseedType.a,
            generation: generation,
          )) {
        return true;
      }
      debugLog('Radio source: none (queue left unchanged)');
      return false;
    } catch (error) {
      debugLog('Radio autoplay error: $error');
      return false;
    }
  }

  Future<_SampledBatch?> _buildBatch(
    Song seed, {
    required int generation,
    required bool allowFallback,
    required String batchLabel,
    _CandidatePool? preloaded,
  }) async {
    var pool = preloaded;
    if (pool == null) {
      pool = await _fetchMergedPages(
        seed,
        generation,
        batchLabel: batchLabel,
      );
      if (pool == null || _isStale(generation)) return null;
    }
    if (_isStale(generation)) return null;
    _continuation = pool.lastContinuation;

    var candidates = pool.songs;
    var sourcePaths = pool.sourcePaths;
    var usedFallback = false;
    if (candidates.isEmpty && allowFallback) {
      candidates = await _fetchFallbackSafely(seed);
      usedFallback = true;
      sourcePaths = {
        for (final song in candidates) song.id: 'fallback',
      };
      if (_isStale(generation)) return null;
    }

    final voteBatch = pool.firstPageSongs.isNotEmpty
        ? pool.firstPageSongs
        : candidates;
    final language = await _resolveStationLanguage(seed, voteBatch);
    if (_isStale(generation)) return null;

    if (candidates.isEmpty) {
      return _SampledBatch(
        seed: seed,
        result: RadioSampleResult.empty,
        pageCount: pool.pageCount,
        language: language,
        sourcePaths: sourcePaths,
        keepReasons: const {},
        guardApplied: true,
      );
    }

    final recentPlays = await _loadRecentPlays();
    if (_isStale(generation)) return null;

    // Only songs already queued or already played this session are excluded.
    // Likes, playlists and listening history never remove a candidate.
    final excludedIds = <String>{
      for (final song in _queue.songs) song.id,
      ..._playedIds,
    };
    final sessionPlayedIds = Set<String>.of(_playedIds);

    // Optional light verification for up to 5 no-signal candidates outside the
    // top 5 that would otherwise be dropped by the strict no-signal rule.
    candidates = await _verifyNoSignalMetadata(
      candidates,
      language,
      excludedIds: excludedIds,
      batchLabel: batchLabel,
    );
    if (_isStale(generation)) return null;

    _SampleOutcome sample(
      List<Song> list,
      Map<String, String> paths,
      String label,
    ) {
      // The strict language guard runs on the raw source list before sampling
      // so YouTube's original ranking is preserved for the no-signal rules.
      final guard = RadioLanguageGuard.apply(
        list,
        language,
        excludedIds: excludedIds,
        maxDuration: RadioSampler.maxCandidateDuration,
        batchLabel: label,
        channelLanguages: channelLearner,
      );
      final result = _sampler.sample(
        candidates: list,
        stationLanguage: language.displayName,
        excludedIds: excludedIds,
        recentPlays: recentPlays,
        sessionPlayedIds: sessionPlayedIds,
        artistWeights: _artistWeights,
        batchSize: batchSize,
        guardResult: guard,
        channelLanguages: channelLearner,
      );
      return _SampleOutcome(
        result: result,
        sourcePaths: paths,
        keepReasons: guard.keepReasonById,
        guardApplied: true,
      );
    }

    var outcome = sample(
      candidates,
      sourcePaths,
      usedFallback ? '$batchLabel-fallback' : batchLabel,
    );
    if (outcome.result.picks.isEmpty && allowFallback && !usedFallback) {
      // Everything the radio pages offered this time is already queued or
      // played; give the older radio chain a chance instead of stalling.
      var fallback = await _fetchFallbackSafely(seed);
      if (_isStale(generation)) return null;
      if (fallback.isNotEmpty) {
        fallback = await _verifyNoSignalMetadata(
          fallback,
          language,
          excludedIds: excludedIds,
          batchLabel: '$batchLabel-fallback',
        );
        if (_isStale(generation)) return null;
        final fallbackPaths = {
          for (final song in fallback) song.id: 'fallback',
        };
        outcome = sample(fallback, fallbackPaths, '$batchLabel-fallback');
      }
    }
    return _SampledBatch(
      seed: seed,
      result: outcome.result,
      pageCount: pool.pageCount,
      language: language,
      sourcePaths: outcome.sourcePaths,
      keepReasons: outcome.keepReasons,
      guardApplied: outcome.guardApplied,
    );
  }

  Future<List<Song>> _verifyNoSignalMetadata(
    List<Song> candidates,
    ContentLanguage language, {
    required Set<String> excludedIds,
    required String batchLabel,
  }) async {
    final fetcher = fetchVideoMetadata;
    if (fetcher == null) return candidates;

    final preGuard = RadioLanguageGuard.apply(
      candidates,
      language,
      excludedIds: excludedIds,
      maxDuration: RadioSampler.maxCandidateDuration,
      batchLabel: '$batchLabel-verify',
      log: false,
      channelLanguages: channelLearner,
    );
    final verifyTargets = preGuard.dropped
        .where(
          (drop) =>
              drop.reason == RadioGuardDropReason.noSignal &&
              drop.rank >= RadioLanguageGuard.topNoSignalLimit,
        )
        .take(maxMetadataVerifications)
        .toList(growable: false);
    if (verifyTargets.isEmpty) return candidates;

    final requestedIds = <String>[];
    for (final drop in verifyTargets) {
      final id = drop.song.id;
      if (_metadataCache.containsKey(id)) continue;
      requestedIds.add(id);
    }

    await Future.wait([for (final id in requestedIds) _fetchMetadata(id)]);

    final metadataById = <String, VideoMetadata>{};
    for (final drop in verifyTargets) {
      final id = drop.song.id;
      final metadata = _metadataCache[id];
      if (metadata != null && !metadata.isEmpty) metadataById[id] = metadata;
    }

    if (metadataById.isEmpty) {
      if (kDebugMode) {
        debugPrint(
          '[RadioLanguageGuard] verify batch=$batchLabel '
          'requested=${requestedIds.length} resolved=0 '
          'candidates=${verifyTargets.length}',
        );
      }
      return candidates;
    }

    if (kDebugMode) {
      debugPrint(
        '[RadioLanguageGuard] verify batch=$batchLabel '
        'requested=${requestedIds.length} resolved=${metadataById.length} '
        'candidates=${verifyTargets.length}',
      );
    }

    return [
      for (final song in candidates)
        if (metadataById[song.id] case final metadata?)
          song.copyWith(
            description: [
              if (song.description.trim().isNotEmpty) song.description.trim(),
              if (metadata.description.trim().isNotEmpty)
                metadata.description.trim(),
            ].join(' '),
            tags: [
              ...song.tags,
              ...metadata.tags.where((tag) => !song.tags.contains(tag)),
            ],
          )
        else
          song,
    ];
  }

  Future<VideoMetadata?> _fetchMetadata(String videoId) {
    if (_metadataCache.containsKey(videoId)) {
      return Future.value(_metadataCache[videoId]);
    }
    final inflight = _inflightMetadata[videoId];
    if (inflight != null) return inflight;

    final fetcher = fetchVideoMetadata;
    if (fetcher == null) return Future.value(null);

    final future = () async {
      try {
        final metadata = await fetcher(videoId).timeout(metadataTimeout);
        _metadataCache[videoId] = metadata;
        return metadata;
      } catch (error) {
        debugLog('Radio metadata verify failed for $videoId: $error');
        // Cache the failure per id in memory too, so a later refill does not
        // repeat the same slow timeout. The strict guard applies unchanged.
        _metadataCache[videoId] = null;
        return null;
      } finally {
        _inflightMetadata.remove(videoId);
      }
    }();
    _inflightMetadata[videoId] = future;
    return future;
  }

  /// First radio page plus up to two continuation pages, merged and deduped.
  ///
  /// YouTube's continuation tokens are chained (page three needs page two's
  /// token), so the two continuation pages follow the first page back-to-back.
  Future<_CandidatePool?> _fetchMergedPages(
    Song seed,
    int generation, {
    required String batchLabel,
  }) async {
    final learner = channelLearner;
    if (learner != null) {
      try {
        await learner.ensureLoaded();
      } catch (_) {}
    }
    final pages = <RadioPage>[];
    final pagePaths = <String>[];
    final first = await _safeFetchPage(seed);
    if (_isStale(generation)) return null;
    if (first != null) {
      pages.add(first);
      pagePaths.add(batchLabel);
      _observePage(first);
    }

    var token = first?.continuation;
    for (var i = 0; i < continuationPages && token != null; i++) {
      final page = await _safeFetchPage(seed, continuation: token);
      if (_isStale(generation)) return null;
      if (page == null) break;
      pages.add(page);
      pagePaths.add('continuation');
      _observePage(page);
      token = page.continuation;
    }

    final merged = <Song>[];
    final ids = <String>{};
    final sourcePaths = <String, String>{};
    for (var i = 0; i < pages.length; i++) {
      final path = pagePaths[i];
      for (final song in pages[i].songs) {
        if (ids.add(song.id)) {
          merged.add(song);
          sourcePaths[song.id] = path;
        }
      }
    }
    String? lastContinuation;
    for (final page in pages.reversed) {
      if (page.continuation != null) {
        lastContinuation = page.continuation;
        break;
      }
    }
    return _CandidatePool(
      songs: merged,
      lastContinuation: lastContinuation,
      pageCount: pages.length,
      sourcePaths: sourcePaths,
      firstPageSongs: first?.songs ?? const [],
    );
  }

  void _observePage(RadioPage page) {
    final learner = channelLearner;
    if (learner == null) return;
    for (final song in page.songs) {
      learner.observe(song);
    }
  }

  Future<RadioPage?> _safeFetchPage(Song seed, {String? continuation}) async {
    try {
      return await _fetchPage(seed, continuation: continuation);
    } catch (error) {
      if (error is NoNetworkException) _lastFillOffline = true;
      debugLog(
        'YTMusic radio fetch failed for ${seed.id}'
        '${continuation == null ? '' : ' (continuation)'}: $error',
      );
      return null;
    }
  }

  Future<List<Song>> _fetchFallbackSafely(Song seed) async {
    final fallback = _fetchFallback;
    if (fallback == null) return const [];

    // Legacy radio already excludes the seed internally; like the primary
    // path, only queued and already-played songs are passed as exclusions.
    final excludeIds = <String>{
      for (final song in _queue.songs) song.id,
      ..._playedIds,
    };

    try {
      return await fallback(seed, excludeIds: excludeIds);
    } catch (error) {
      if (error is NoNetworkException) _lastFillOffline = true;
      debugLog('Radio fallback failed for ${seed.id}: $error');
      return const [];
    }
  }

  Future<Map<String, DateTime>> _loadRecentPlays() async {
    final loader = loadRecentPlayTimes;
    if (loader == null) return const {};
    try {
      return await loader();
    } catch (error) {
      debugLog('Radio recency lookup failed: $error');
      return const {};
    }
  }

  bool _acceptBatch(
    _SampledBatch batch, {
    required _ReseedType type,
    required int generation,
  }) {
    if (_isStale(generation)) return false;
    final picks = batch.result.picks;
    if (picks.isEmpty) return false;

    final language = _stationLanguage ?? batch.language;
    if (language == null) {
      RadioLanguageGuard.logSkipped(
        'station-language-unknown',
        batchLabel: type.label,
      );
      return false;
    }
    if (!batch.guardApplied) {
      RadioLanguageGuard.logSkipped(
        'strict-guard-not-applied',
        batchLabel: type.label,
      );
      return false;
    }

    // Final right-before-append check on every append path. Never let a song
    // that positively matches another language enter the queue.
    final pickedSongs = [for (final pick in picks) pick.song];
    final finalCheck = RadioLanguageGuard.finalCheck(
      pickedSongs,
      language,
      channelLanguages: channelLearner,
      batchLabel: type.label,
    );
    final droppedIds = {
      for (final drop in finalCheck.dropped) drop.song.id,
    };
    final keptPicks = [
      for (final pick in picks)
        if (!droppedIds.contains(pick.song.id)) pick,
    ];
    if (keptPicks.isEmpty) return false;

    final songs = [for (final pick in keptPicks) pick.song];
    // Only append: never reorder or reshuffle songs already queued.
    _queue.addAllToQueue(songs, autoplay: true);
    for (final song in songs) {
      _radioAddedIds.add(song.id);
    }
    _hasBuiltBatch = true;
    _lastReseedWasB = type == _ReseedType.b;
    _lastReseedLabel = type.label;
    _lastFillOffline = false;

    final paths = [
      for (final pick in keptPicks) batch.sourcePaths[pick.song.id] ?? 'unknown',
    ];
    _appendRecords.add(
      RadioAppendRecord(
        batchLabel: type.label,
        language: language,
        guardApplied: batch.guardApplied,
        finalCheckDropped: finalCheck.dropped.length,
        addedIds: List<String>.unmodifiable([
          for (final song in songs) song.id,
        ]),
        paths: List<String>.unmodifiable(paths),
      ),
    );

    if (kDebugMode) {
      for (final pick in keptPicks) {
        final reason =
            pick.guardReason ?? batch.keepReasons[pick.song.id];
        final path = batch.sourcePaths[pick.song.id] ?? 'unknown';
        debugPrint(
          '[RadioAutoplay] added title="${pick.song.title}" '
          'channel="${pick.song.artist}" rank=${pick.originalRank} '
          'path=$path batch=${type.label} '
          'seedLanguage=${language.displayName} '
          'kept=${reason?.label ?? 'unknown'}',
        );
      }
    }

    _logBatch(batch, type);
    onQueueChanged?.call();
    return true;
  }

  void _logBatch(_SampledBatch batch, _ReseedType type) {
    final result = batch.result;
    final picks = [
      for (final pick in result.picks)
        '${pick.song.id}@${pick.originalRank}',
    ];
    debugLog(
      'Radio reseed=${type.label} seed=${batch.seed.id} pages=${batch.pageCount} '
      'pool=${result.poolSize} raw=${result.rawCount} base=${result.baseCount} '
      'guardDropped=${result.guardDropped} relaxed=${result.guardRelaxed} '
      'picks=$picks recency=${result.recencyDownweights} '
      'artistCapRemoved=${result.artistCapRemovals}',
    );
  }

  void _noteRadioPlayStarted(Song song) {
    if (!_radioAddedIds.contains(song.id)) return;
    _recentRadioSongs.removeWhere((entry) => entry.id == song.id);
    _recentRadioSongs.add(song);
    while (_recentRadioSongs.length > recentRadioWindow) {
      _recentRadioSongs.removeAt(0);
    }
    _radioPlayStates.putIfAbsent(song.id, _RadioPlayState.new);
  }

  /// Picks a random fully played radio song from the recent radio window.
  Song? _pickDriftSeed() {
    final eligible = <Song>[];
    for (final song in _recentRadioSongs) {
      final state = _radioPlayStates[song.id];
      if (state != null && state.fullPlayed && !state.skippedEarly) {
        eligible.add(song);
      }
    }
    if (eligible.isEmpty) return null;
    return eligible[_random.nextInt(eligible.length)];
  }

  void _applyArtistWeight(Song song, double factor, {required double cap}) {
    final artist = normalizeRadioArtist(song.artist);
    if (artist.isEmpty) return;
    var next = (_artistWeights[artist] ?? 1.0) * factor;
    if (next > cap) next = cap;
    _artistWeights[artist] = next;
  }

  bool _isStale(int generation) => !_enabled || generation != _generation;
}
