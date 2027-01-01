import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../core/utils/debug_log.dart';
import '../../domain/models/content_language.dart';
import '../../domain/models/song.dart';
import '../youtube/ytmusic_radio_client.dart';
import '../youtube/youtube_exceptions.dart';
import 'playback_queue.dart';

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

/// Loads the user's saved content-language setting.
typedef ContentLanguageLoader = Future<ContentLanguage> Function();

/// A candidate removed by the light language filter.
@immutable
class RadioFilterDrop {
  const RadioFilterDrop({
    required this.song,
    required this.rank,
    required this.reason,
  });

  final Song song;

  /// Zero-based rank in the raw YouTube order.
  final int rank;
  final String reason;
}

/// A song chosen for the autoplay queue and its original YouTube rank.
@immutable
class RadioAutoplayPick {
  const RadioAutoplayPick({required this.song, required this.rank});

  final Song song;

  /// Zero-based original rank in the fetched radio pages.
  final int rank;
}

/// Diagnostics for one autoplay batch appended to the queue.
@immutable
class RadioBatchRecord {
  const RadioBatchRecord({
    required this.seed,
    required this.seedType,
    required this.source,
    required this.rawCount,
    required this.dropped,
    required this.usedUnfilteredFallback,
    required this.picks,
    required this.queueLengthAfterAppend,
  });

  final Song seed;

  /// `a` for the original seed, `b` for a played radio song.
  final String seedType;

  /// `first-page`, `continuation`, or `fallback`.
  final String source;

  /// Unique songs fetched before exclusions and the language filter.
  final int rawCount;

  /// Songs actually removed by the language filter for this batch.
  final List<RadioFilterDrop> dropped;

  /// True when fewer than 8 passed and the unfiltered top 15 were used.
  final bool usedUnfilteredFallback;

  final List<RadioAutoplayPick> picks;
  final int queueLengthAfterAppend;
}

class _RankedSong {
  const _RankedSong(this.song, this.rank);

  final Song song;
  final int rank;
}

class _SeedChoice {
  const _SeedChoice(this.type, this.seed);

  final String type;
  final Song seed;
}

class _BatchBuild {
  const _BatchBuild({
    required this.choice,
    required this.source,
    required this.rawCount,
    required this.dropped,
    required this.usedUnfilteredFallback,
    required this.picks,
  });

  final _SeedChoice choice;
  final String source;
  final int rawCount;
  final List<RadioFilterDrop> dropped;
  final bool usedUnfilteredFallback;
  final List<RadioAutoplayPick> picks;
}

/// Grows the playback queue from YouTube Music's radio.
///
/// Each refill fetches a fresh radio first page, keeps the top 15 remaining
/// songs, shuffles and appends 10 (the first 3 come from the top 6). A light
/// language filter only drops songs that positively show another language;
/// when fewer than 8 pass, the unfiltered top 15 are used so the queue never
/// runs short. Refills alternate between the original seed and a recently
/// played autoplay song and never leave playback without something to play
/// while autoplay is enabled.
class RadioAutoplay {
  RadioAutoplay({
    required PlaybackQueue queue,
    required RadioPageFetcher fetchPage,
    RadioFallbackFetcher? fetchFallback,
    this.onQueueChanged,
    this.refillThreshold = 4,
    this.batchSize = 10,
    Random? random,
    this.loadContentLanguage,
    this.requestTimeout = const Duration(seconds: 10),
  }) : _queue = queue,
       _fetchPage = fetchPage,
       _fetchFallback = fetchFallback,
       _random = random ?? Random();

  /// YouTube radio can include long DJ sets; keep those out of the queue.
  static const Duration maxSongDuration = Duration(minutes: 12);

  /// A song played longer than this can seed a random-walk refill.
  static const Duration skipThreshold = Duration(seconds: 20);

  static const int candidatePoolSize = 15;
  static const int topRelevantWindow = 6;
  static const int topRelevantPicks = 3;
  static const int minPassingBeforeUnfiltered = 8;
  static const int recentRadioWindow = 10;

  final PlaybackQueue _queue;
  final RadioPageFetcher _fetchPage;
  final RadioFallbackFetcher? _fetchFallback;
  final void Function()? onQueueChanged;
  final Random _random;
  final ContentLanguageLoader? loadContentLanguage;

  /// Timeout for each individual radio call. Autoplay must never block
  /// playback or the UI.
  final Duration requestTimeout;

  /// Refill when this many songs (after the current one) are left.
  final int refillThreshold;

  /// Number of songs appended per batch.
  final int batchSize;

  final Set<String> _playedIds = {};

  /// IDs of songs appended by autoplay this session.
  final Set<String> _autoplayAddedIds = {};

  /// Last 10 autoplay-added songs that played for more than [skipThreshold].
  final List<Song> _playedRadioSeeds = [];

  final List<RadioBatchRecord> _batchRecords = [];

  Song? _originalSeed;
  ContentLanguage? _stationLanguage;
  String? _stationLanguageStep;
  String? _lastSeedType;
  bool _lastSeedUsedWasB = false;

  bool _enabled = false;
  int _generation = 0;
  bool _lastFillOffline = false;
  Future<bool>? _inFlightFill;

  bool get enabled => _enabled;

  /// True when the last refill attempt failed because there was no connection.
  bool get lastFillOffline => _lastFillOffline;

  @visibleForTesting
  String? get lastSeedType => _lastSeedType;

  @visibleForTesting
  ContentLanguage? get stationLanguage => _stationLanguage;

  @visibleForTesting
  String? get stationLanguageStep => _stationLanguageStep;

  @visibleForTesting
  List<RadioBatchRecord> get batchRecords =>
      List<RadioBatchRecord>.unmodifiable(_batchRecords);

  int get _remaining {
    if (_queue.isEmpty || _queue.currentIndex < 0) return 0;
    return _queue.length - 1 - _queue.currentIndex;
  }

  /// Turns autoplay on or off. In-flight work from the previous generation is
  /// discarded so it cannot append to a newer queue.
  void reset({required bool enabled}) {
    _generation++;
    _enabled = enabled;
    _originalSeed = null;
    _stationLanguage = null;
    _stationLanguageStep = null;
    _lastSeedType = null;
    _lastSeedUsedWasB = false;
    _inFlightFill = null;
    _lastFillOffline = false;
    _autoplayAddedIds.clear();
    _playedRadioSeeds.clear();
    _batchRecords.clear();
  }

  /// Records [song] as played in this session so it is never autoplayed again.
  void markPlayed(Song song) {
    _playedIds.add(song.id);
  }

  /// Records how long [song] played before the user advanced.
  ///
  /// Autoplay-added songs played for more than [skipThreshold] become eligible
  /// random-walk seeds.
  void recordPlayed(Song song, {required Duration played}) {
    if (played <= skipThreshold) return;
    if (!_autoplayAddedIds.contains(song.id)) return;
    _rememberPlayedSeed(song);
  }

  /// Kept for callers that reported skips; only >20s playback matters now.
  void recordSkip(Song song, {required Duration played}) {
    recordPlayed(song, played: played);
  }

  /// Records that [song] played to completion.
  void recordFullPlay(Song song) {
    if (!_autoplayAddedIds.contains(song.id)) return;
    _rememberPlayedSeed(song);
  }

  void _rememberPlayedSeed(Song song) {
    _playedRadioSeeds.removeWhere((entry) => entry.id == song.id);
    _playedRadioSeeds.add(song);
    while (_playedRadioSeeds.length > recentRadioWindow) {
      _playedRadioSeeds.removeAt(0);
    }
  }

  /// Called when [song] becomes the current song.
  void onSongStarted(Song song) {
    markPlayed(song);
    if (!_enabled) return;

    _originalSeed ??= song;
    if (_remaining <= refillThreshold) {
      unawaited(_startFill(song));
    }
  }

  /// Makes sure a next song exists, awaiting an in-flight fetch if needed.
  ///
  /// Returns `true` when the queue has a next song. It never clears the queue
  /// or stops playback.
  Future<bool> ensureNext() {
    if (!_enabled) return Future.value(false);
    if (_queue.currentIndex < _queue.length - 1) return Future.value(true);

    final current =
        _queue.currentSong ??
        (_queue.songs.isNotEmpty ? _queue.songs.last : null);
    if (current == null && _originalSeed == null) return Future.value(false);
    return _startFill(current ?? _originalSeed!);
  }

  /// Clears in-flight work and immediately refills with [seed] as the new
  /// original seed. Used after "Clear queue" leaves only the current song.
  Future<bool> refillFromSeed(Song seed) {
    if (!_enabled) return Future.value(false);
    _generation++;
    _inFlightFill = null;
    _originalSeed = seed;
    _stationLanguage = null;
    _stationLanguageStep = null;
    _lastSeedType = null;
    _lastSeedUsedWasB = false;
    return _startFill(seed, forceOriginal: true);
  }

  Future<bool> _startFill(Song seed, {bool forceOriginal = false}) {
    final inFlight = _inFlightFill;
    if (inFlight != null) return inFlight;

    final future = _fillOnce(seed, forceOriginal: forceOriginal);
    _inFlightFill = future;
    future.whenComplete(() {
      if (identical(_inFlightFill, future)) _inFlightFill = null;
    });
    return future;
  }

  Future<bool> _fillOnce(Song currentSeed, {required bool forceOriginal}) async {
    final generation = _generation;
    _originalSeed ??= currentSeed;
    final original = _originalSeed!;

    ContentLanguage? language = _stationLanguage;
    if (language == null) {
      final detected = contentLanguageForSong(original);
      if (detected != null) {
        _stationLanguage = detected;
        _stationLanguageStep = 'seed-metadata';
        language = detected;
      } else {
        final setting = await _loadSettingLanguage();
        if (_isStale(generation)) return false;
        language = _stationLanguage;
        if (language == null) {
          _stationLanguage = setting;
          _stationLanguageStep = 'settings-default';
          language = setting;
        }
      }
      if (kDebugMode) {
        debugPrint(
          '[RadioAutoplay] seedLanguage seed=${original.id} '
          'language=${language.displayName} step=$_stationLanguageStep',
        );
      }
    }

    final driftSongs = _eligibleDriftSongs();
    final choices = <_SeedChoice>[];
    if (!forceOriginal && !_lastSeedUsedWasB && driftSongs.isNotEmpty) {
      final drift = driftSongs[_random.nextInt(driftSongs.length)];
      choices.add(_SeedChoice('b', drift));
      choices.add(_SeedChoice('a', original));
    } else {
      choices.add(_SeedChoice('a', original));
      if (!forceOriginal &&
          !_lastSeedUsedWasB &&
          driftSongs.isNotEmpty) {
        final drift = driftSongs[_random.nextInt(driftSongs.length)];
        if (drift.id != original.id) choices.add(_SeedChoice('b', drift));
      }
    }

    final tokens = <String, String>{};
    final consumedContinuations = <String>{};

    // Try the preferred seed type, then the other seed type once.
    for (final choice in choices) {
      if (_isStale(generation)) return false;
      final build = await _trySeed(
        choice,
        language,
        generation,
        tokens: tokens,
        consumedContinuations: consumedContinuations,
      );
      if (_isStale(generation)) return false;
      if (build != null && build.picks.isNotEmpty) {
        if (_append(build, language, generation)) return true;
      }
    }

    // Still nothing: try a continuation page for any seed with an unused token.
    for (final choice in choices) {
      if (_isStale(generation)) return false;
      final token = tokens[choice.seed.id];
      if (token == null || consumedContinuations.contains(choice.seed.id)) {
        continue;
      }
      consumedContinuations.add(choice.seed.id);
      final build = await _trySeed(
        choice,
        language,
        generation,
        tokens: tokens,
        consumedContinuations: consumedContinuations,
        continuationOnly: token,
      );
      if (_isStale(generation)) return false;
      if (build != null && build.picks.isNotEmpty) {
        if (_append(build, language, generation)) return true;
      }
    }

    // Last resort: the older getRelated/search-by-artist fallback.
    final fallback = await _fetchFallbackSafely(original);
    if (_isStale(generation)) return false;
    if (fallback.isNotEmpty) {
      final build = _selectFromSongs(
        fallback,
        _SeedChoice('a', original),
        language,
        source: 'fallback',
      );
      if (build.picks.isNotEmpty && _append(build, language, generation)) {
        return true;
      }
    }

    debugLog('Radio source: none (queue left unchanged)');
    return false;
  }

  Future<ContentLanguage> _loadSettingLanguage() async {
    final loader = loadContentLanguage;
    if (loader == null) return ContentLanguage.malayalam;
    try {
      return await loader().timeout(requestTimeout);
    } catch (error) {
      debugLog('Radio content language setting load failed: $error');
      return ContentLanguage.malayalam;
    }
  }

  Future<_BatchBuild?> _trySeed(
    _SeedChoice choice,
    ContentLanguage language,
    int generation, {
    required Map<String, String> tokens,
    required Set<String> consumedContinuations,
    String? continuationOnly,
  }) async {
    final raw = <_RankedSong>[];
    String? token;

    if (continuationOnly != null) {
      final page = await _fetchPageSafe(
        choice.seed,
        continuation: continuationOnly,
      );
      if (_isStale(generation) || page == null) return null;
      for (var i = 0; i < page.songs.length; i++) {
        raw.add(_RankedSong(page.songs[i], i));
      }
      return _selectFromRanked(
        raw,
        choice,
        language,
        source: 'continuation',
      );
    }

    final first = await _fetchPageSafe(choice.seed);
    if (_isStale(generation) || first == null) return null;

    for (var i = 0; i < first.songs.length; i++) {
      raw.add(_RankedSong(first.songs[i], i));
    }
    token = first.continuation;
    if (token != null) tokens[choice.seed.id] = token;

    var eligible = _clean(raw, choice.seed);
    var passing = _filterPassing(eligible, language);
    var usedContinuation = false;

    if (passing.length < minPassingBeforeUnfiltered && token != null) {
      usedContinuation = true;
      consumedContinuations.add(choice.seed.id);
      final page = await _fetchPageSafe(choice.seed, continuation: token);
      if (_isStale(generation)) return null;
      if (page != null) {
        final offset = raw.length;
        for (var i = 0; i < page.songs.length; i++) {
          raw.add(_RankedSong(page.songs[i], offset + i));
        }
        eligible = _clean(raw, choice.seed);
        passing = _filterPassing(eligible, language);
      }
    }

    return _selectFromRanked(
      raw,
      choice,
      language,
      source: usedContinuation ? 'continuation' : 'first-page',
      preCleanedEligible: eligible,
      preFilteredPassing: passing,
    );
  }

  _BatchBuild _selectFromRanked(
    List<_RankedSong> raw,
    _SeedChoice choice,
    ContentLanguage language, {
    required String source,
    List<_RankedSong>? preCleanedEligible,
    List<_RankedSong>? preFilteredPassing,
  }) {
    final rawCount = _uniqueRawCount(raw);
    final eligible = preCleanedEligible ?? _clean(raw, choice.seed);
    final passing = preFilteredPassing ?? _filterPassing(eligible, language);
    final usedUnfiltered = passing.length < minPassingBeforeUnfiltered;
    final poolSource = usedUnfiltered ? eligible : passing;
    final pool = poolSource.take(candidatePoolSize).toList(growable: false);
    final picks = _pick(pool);
    final dropped = <RadioFilterDrop>[];
    if (!usedUnfiltered) {
      for (final entry in eligible) {
        if (passing.contains(entry)) continue;
        final reason = lightLanguageDropReason(entry.song, language);
        if (reason != null) {
          dropped.add(
            RadioFilterDrop(
              song: entry.song,
              rank: entry.rank,
              reason: reason,
            ),
          );
        }
      }
    }
    return _BatchBuild(
      choice: choice,
      source: source,
      rawCount: rawCount,
      dropped: dropped,
      usedUnfilteredFallback: usedUnfiltered,
      picks: picks,
    );
  }

  _BatchBuild _selectFromSongs(
    List<Song> songs,
    _SeedChoice choice,
    ContentLanguage language, {
    required String source,
  }) {
    final raw = <_RankedSong>[
      for (var i = 0; i < songs.length; i++) _RankedSong(songs[i], i),
    ];
    return _selectFromRanked(raw, choice, language, source: source);
  }

  List<_RankedSong> _clean(List<_RankedSong> raw, Song seed) {
    final excludedIds = <String>{
      seed.id,
      for (final song in _queue.songs) song.id,
      ..._playedIds,
    };
    final seenIds = <String>{};
    final cleaned = <_RankedSong>[];
    for (final entry in raw) {
      final song = entry.song;
      if (song.duration > maxSongDuration) continue;
      if (excludedIds.contains(song.id)) continue;
      if (!seenIds.add(song.id)) continue;
      cleaned.add(entry);
    }
    return cleaned;
  }

  List<_RankedSong> _filterPassing(
    List<_RankedSong> eligible,
    ContentLanguage language,
  ) {
    return [
      for (final entry in eligible)
        if (lightLanguageDropReason(entry.song, language) == null) entry,
    ];
  }

  int _uniqueRawCount(List<_RankedSong> raw) {
    final ids = <String>{};
    for (final entry in raw) {
      ids.add(entry.song.id);
    }
    return ids.length;
  }

  List<RadioAutoplayPick> _pick(List<_RankedSong> pool) {
    if (pool.isEmpty) return const [];
    final target = min(max(batchSize, 0), pool.length);
    if (target <= 0) return const [];

    final pickCount = min(topRelevantPicks, target);
    final top = pool.take(topRelevantWindow).toList()..shuffle(_random);
    final picked = <_RankedSong>[];
    final pickedRanks = <int>{};
    for (final entry in top) {
      if (picked.length >= pickCount) break;
      picked.add(entry);
      pickedRanks.add(entry.rank);
    }

    final rest = <_RankedSong>[
      for (final entry in pool)
        if (!pickedRanks.contains(entry.rank)) entry,
    ]..shuffle(_random);
    for (final entry in rest) {
      if (picked.length >= target) break;
      picked.add(entry);
    }

    return [
      for (final entry in picked)
        RadioAutoplayPick(song: entry.song, rank: entry.rank),
    ];
  }

  bool _append(_BatchBuild build, ContentLanguage language, int generation) {
    if (_isStale(generation)) return false;
    final queuedIds = {for (final song in _queue.songs) song.id};
    final picks = [
      for (final pick in build.picks)
        if (!queuedIds.contains(pick.song.id) &&
            !_playedIds.contains(pick.song.id))
          pick,
    ];
    if (picks.isEmpty) return false;

    final songs = [for (final pick in picks) pick.song];
    // Only append: never reorder or touch songs already queued.
    _queue.addAllToQueue(songs, autoplay: true);
    _rememberAutoplayAdded(songs);
    _lastSeedUsedWasB = build.choice.type == 'b';
    _lastSeedType = build.choice.type;
    _lastFillOffline = false;

    final record = RadioBatchRecord(
      seed: build.choice.seed,
      seedType: build.choice.type,
      source: build.source,
      rawCount: build.rawCount,
      dropped: List<RadioFilterDrop>.unmodifiable(build.dropped),
      usedUnfilteredFallback: build.usedUnfilteredFallback,
      picks: List<RadioAutoplayPick>.unmodifiable(picks),
      queueLengthAfterAppend: _queue.length,
    );
    _batchRecords.add(record);

    if (kDebugMode) {
      final droppedText = record.dropped.isEmpty
          ? 'none'
          : record.dropped
                .map(
                  (drop) =>
                      '"${drop.song.title}" [${drop.song.id}] '
                      '@${drop.rank} (${drop.reason})',
                )
                .join(' | ');
      final pickedText = record.picks
          .map((pick) => '${pick.song.id}@${pick.rank}')
          .join(', ');
      debugPrint(
        '[RadioAutoplay] seed=${record.seed.id} "${record.seed.title}" '
        'seedType=${record.seedType} source=${record.source} '
        'raw=${record.rawCount} '
        'unfilteredFallback=${record.usedUnfilteredFallback} '
        'droppedByLanguage=${record.dropped.length} [$droppedText] '
        'picked=${record.picks.length} [$pickedText] '
        'queueLength=${record.queueLengthAfterAppend}',
      );
    }

    onQueueChanged?.call();
    return true;
  }

  void _rememberAutoplayAdded(List<Song> songs) {
    for (final song in songs) {
      _autoplayAddedIds.add(song.id);
    }
  }

  List<Song> _eligibleDriftSongs() {
    return List<Song>.of(_playedRadioSeeds);
  }

  Future<RadioPage?> _fetchPageSafe(
    Song seed, {
    String? continuation,
  }) async {
    try {
      return await _fetchPage(
        seed,
        continuation: continuation,
      ).timeout(requestTimeout);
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

    final excludeIds = <String>{
      for (final song in _queue.songs) song.id,
      ..._playedIds,
    };
    try {
      return await fallback(
        seed,
        excludeIds: excludeIds,
      ).timeout(requestTimeout);
    } catch (error) {
      if (error is NoNetworkException) _lastFillOffline = true;
      debugLog('Radio fallback failed for ${seed.id}: $error');
      return const [];
    }
  }

  bool _isStale(int generation) => !_enabled || generation != _generation;
}
