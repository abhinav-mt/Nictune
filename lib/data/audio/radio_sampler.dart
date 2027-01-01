import 'dart:math';

import '../../domain/models/content_language.dart';
import '../../domain/models/song.dart';
import '../youtube/radio_service.dart';
import 'radio_language_guard.dart';

/// Songs played this session or in history within this window are
/// down-weighted (never excluded).
const Duration recentPlayWindow = Duration(hours: 24);

/// Multiplier applied to songs played this session or within
/// [recentPlayWindow]. Likes and playlists get no penalty and no boost.
const double recentPlayFactor = 0.5;

/// One sampled radio pick and the diagnostics used for logging.
class RadioPick {
  const RadioPick({
    required this.song,
    required this.rank,
    required this.weight,
    required this.recencyWeight,
    required this.artistWeight,
    this.sourceRank,
    this.guardReason,
  });

  final Song song;

  /// Zero-based rank in the filtered pool before sampling.
  final int rank;

  /// Zero-based original YouTube source rank, when known.
  final int? sourceRank;

  /// Why the strict language guard kept this song, when the guard ran.
  final RadioGuardKeepReason? guardReason;

  /// Final sampling weight: rank weight × recency × artist feedback.
  final double weight;

  final double recencyWeight;
  final double artistWeight;

  int get originalRank => sourceRank ?? rank;
}

/// Result of filtering and weighted sampling one candidate pool.
class RadioSampleResult {
  const RadioSampleResult({
    required this.picks,
    required this.rawCount,
    required this.baseCount,
    required this.poolSize,
    required this.guardCaught,
    required this.guardDropped,
    required this.guardRelaxed,
    required this.recencyDownweights,
    required this.artistCapRemovals,
    this.guardOtherScript = 0,
    this.guardOtherKeyword = 0,
    this.guardOtherChannel = 0,
    this.guardOtherLearnedChannel = 0,
    this.guardNoSignal = 0,
  });

  static const RadioSampleResult empty = RadioSampleResult(
    picks: [],
    rawCount: 0,
    baseCount: 0,
    poolSize: 0,
    guardCaught: 0,
    guardDropped: 0,
    guardRelaxed: 0,
    recencyDownweights: [],
    artistCapRemovals: 0,
  );

  final List<RadioPick> picks;

  /// Unique candidates supplied by the source.
  final int rawCount;

  /// Candidates left after queue/played exclusion, duration cap and the
  /// language guard's relaxation.
  final int baseCount;

  /// Candidates in the ranked sampling pool (at most [RadioSampler.maxPoolSize]).
  final int poolSize;

  /// Strict-guard failures before relaxation (positive other-language matches
  /// plus no-signal candidates outside the allowed ranks).
  final int guardCaught;

  /// Guard failures actually dropped after relaxation.
  final int guardDropped;

  /// No-signal candidates restored from the top 15 ranks to keep at least
  /// [RadioLanguageGuard.minKept] candidates.
  final int guardRelaxed;

  /// Song ids that received a recency multiplier below 1.0.
  final List<String> recencyDownweights;

  /// Candidates skipped during sampling because of the artist caps.
  final int artistCapRemovals;

  final int guardOtherScript;
  final int guardOtherKeyword;
  final int guardOtherChannel;
  final int guardOtherLearnedChannel;
  final int guardNoSignal;

  List<Song> get songs => [for (final pick in picks) pick.song];
}

/// Top-heavy, similarity-guarded sampler for YouTube Music radio candidates.
///
/// Ordering in the candidate list is treated as relevance rank: the first
/// songs of the seed's radio page are the strongest matches. Sampling is
/// weighted without replacement so two runs on the same seed differ while
/// every pick still comes from the top of the similar pool.
class RadioSampler {
  RadioSampler({Random? random, DateTime Function()? now})
    : _random = random ?? Random(),
      _now = now ?? DateTime.now;

  static const int maxPoolSize = 40;
  static const int topWindowSize = 10;
  static const int firstPickCount = 5;

  /// Zero-based index of 1-based rank 25; exploration covers ranks 25-40.
  static const int explorationStartIndex = 24;
  static const int explorationEndIndex = 40;
  static const double explorationShare = 0.10;

  static const Duration maxCandidateDuration = Duration(minutes: 12);
  static const int minPoolAfterGuard = RadioLanguageGuard.minKept;
  static const int maxPerArtistPerBatch = 3;
  static const int artistWindowSize = 10;
  static const int maxPerArtistPerWindow = 2;

  static const double rankDecay = 0.25;

  final Random _random;
  final DateTime Function() _now;

  RadioSampleResult sample({
    required List<Song> candidates,
    String? stationLanguage,
    Set<String> excludedIds = const {},
    Map<String, DateTime> recentPlays = const {},
    Set<String> sessionPlayedIds = const {},
    Map<String, double> artistWeights = const {},
    int batchSize = 20,
    RadioLanguageGuardResult? guardResult,
    ChannelLanguageLookup? channelLanguages,
  }) {
    // Dedupe by id while keeping the source order as the relevance ranking.
    final raw = <Song>[];
    final rawIds = <String>{};
    for (final song in candidates) {
      if (rawIds.add(song.id)) raw.add(song);
    }

    final language =
        guardResult?.language ?? contentLanguageFromName(stationLanguage);
    RadioLanguageGuardResult? guard = guardResult;
    if (guard == null && language != null) {
      // Strict guard runs on the candidate list before sampling, preserving
      // original source ranks for the top-5/top-15 no-signal rules.
      guard = RadioLanguageGuard.apply(
        candidates,
        language,
        excludedIds: excludedIds,
        maxDuration: maxCandidateDuration,
        batchLabel: 'sampler',
        channelLanguages: channelLanguages,
      );
    } else if (guard == null && language == null) {
      RadioLanguageGuard.logSkipped('station-language-unknown', batchLabel: 'sampler');
    }

    final List<Song> base;
    if (guard != null) {
      base = [
        for (final song in guard.kept)
          if (!excludedIds.contains(song.id) &&
              song.duration <= maxCandidateDuration)
            song,
      ];
    } else {
      base = [
        for (final song in raw)
          if (!excludedIds.contains(song.id) &&
              song.duration <= maxCandidateDuration)
            song,
      ];
    }

    final keepReasons = guard?.keepReasonById ?? const {};
    final poolRanks = [
      for (final song in base) guard?.sourceRankById[song.id],
    ];
    final pool = base.take(maxPoolSize).toList(growable: false);

    final now = _now();
    final artists = <String>[
      for (final song in pool) normalizeRadioArtist(song.artist),
    ];
    final recencyWeights = <double>[];
    final recencyDownweights = <String>[];
    for (final song in pool) {
      final factor = recencyFactorFor(
        song.id,
        now,
        recentPlays,
        sessionPlayedIds: sessionPlayedIds,
      );
      recencyWeights.add(factor);
      if (factor < 1.0) recencyDownweights.add(song.id);
    }
    final feedbackWeights = <double>[
      for (final artist in artists)
        artist.isEmpty ? 1.0 : max(0.05, artistWeights[artist] ?? 1.0),
    ];

    double weightAt(int index) {
      final rankWeight = 1.0 / (1.0 + index * rankDecay);
      return rankWeight * recencyWeights[index] * feedbackWeights[index];
    }

    final picks = <RadioPick>[];
    final picked = <bool>[for (final _ in pool) false];
    final pickedArtistHistory = <String>[];
    final artistBatchCounts = <String, int>{};
    var artistCapRemovals = 0;

    bool artistAllowed(int index) {
      final artist = artists[index];
      if (artist.isEmpty) return true;
      if ((artistBatchCounts[artist] ?? 0) >= maxPerArtistPerBatch) {
        return false;
      }
      final windowStart = max(
        0,
        pickedArtistHistory.length - (artistWindowSize - 1),
      );
      var inWindow = 0;
      for (var i = windowStart; i < pickedArtistHistory.length; i++) {
        if (pickedArtistHistory[i] == artist) inWindow++;
      }
      return inWindow < maxPerArtistPerWindow;
    }

    /// Picks one weighted candidate from [indices], or null when none is
    /// available under the artist caps.
    int? pickFrom(List<int> indices) {
      final eligible = <int>[];
      var total = 0.0;
      final weights = <double>[];
      for (final index in indices) {
        if (picked[index]) continue;
        if (!artistAllowed(index)) {
          artistCapRemovals++;
          continue;
        }
        final weight = weightAt(index);
        eligible.add(index);
        weights.add(weight);
        total += weight;
      }
      if (eligible.isEmpty || total <= 0) return null;

      var roll = _random.nextDouble() * total;
      var chosen = eligible.length - 1;
      for (var i = 0; i < eligible.length; i++) {
        roll -= weights[i];
        if (roll < 0) {
          chosen = i;
          break;
        }
      }
      return eligible[chosen];
    }

    void take(int index) {
      picked[index] = true;
      final artist = artists[index];
      if (artist.isNotEmpty) {
        artistBatchCounts[artist] = (artistBatchCounts[artist] ?? 0) + 1;
        pickedArtistHistory.add(artist);
      } else {
        pickedArtistHistory.add('');
      }
      picks.add(
        RadioPick(
          song: pool[index],
          rank: index,
          sourceRank: poolRanks[index],
          guardReason: keepReasons[pool[index].id],
          weight: weightAt(index),
          recencyWeight: recencyWeights[index],
          artistWeight: feedbackWeights[index],
        ),
      );
    }

    final target = min(max(batchSize, 0), pool.length);
    if (target > 0) {
      List<int> range(int start, int end) => [
        for (var i = start; i < end && i < pool.length; i++) i,
      ];

      // Phase 1: the first picks must come from the top 10.
      final firstSlots = min(firstPickCount, target);
      for (var i = 0; i < firstSlots && picks.length < target; i++) {
        var pickedIndex = pickFrom(range(0, min(topWindowSize, pool.length)));
        // The top 10 may be exhausted or blocked by the artist caps; widen to
        // the core pool, then the whole pool, so small pools still fill.
        pickedIndex ??= pickFrom(
          range(0, min(explorationStartIndex, pool.length)),
        );
        pickedIndex ??= pickFrom(range(0, pool.length));
        if (pickedIndex == null) break;
        take(pickedIndex);
      }

      final remaining = target - picks.length;
      if (remaining > 0) {
        final explorationAvailable = max(
          0,
          min(explorationEndIndex, pool.length) - explorationStartIndex,
        );
        final explorationSlots = min(
          min(explorationAvailable, (target * explorationShare).floor()),
          remaining,
        );
        final coreSlots = remaining - explorationSlots;

        // Phase 2: core picks from ranks 1-24 (indices 0-23).
        for (var i = 0; i < coreSlots && picks.length < target; i++) {
          final pickedIndex = pickFrom(
            range(0, min(explorationStartIndex, pool.length)),
          );
          if (pickedIndex == null) break;
          take(pickedIndex);
        }

        // Phase 3: the exploration slice, only ranks 25-40.
        for (var i = 0; i < explorationSlots && picks.length < target; i++) {
          final pickedIndex = pickFrom(
            range(
              min(explorationStartIndex, pool.length),
              min(explorationEndIndex, pool.length),
            ),
          );
          if (pickedIndex == null) break;
          take(pickedIndex);
        }

        // Phase 4: small pools or artist-capped pools still fill from whatever
        // eligible candidates remain.
        while (picks.length < target) {
          final pickedIndex = pickFrom(range(0, pool.length));
          if (pickedIndex == null) break;
          take(pickedIndex);
        }
      }
    }

    return RadioSampleResult(
      picks: picks,
      rawCount: guard?.rawCount ?? raw.length,
      baseCount: guard?.consideredCount ?? base.length,
      poolSize: pool.length,
      guardCaught: guard?.strictFailedCount ?? 0,
      guardDropped: guard?.droppedCount ?? 0,
      guardRelaxed: guard?.relaxedCount ?? 0,
      recencyDownweights: recencyDownweights,
      artistCapRemovals: artistCapRemovals,
      guardOtherScript: guard?.otherScriptDropped ?? 0,
      guardOtherKeyword: guard?.otherKeywordDropped ?? 0,
      guardOtherChannel: guard?.otherChannelDropped ?? 0,
      guardOtherLearnedChannel: guard?.otherLearnedChannelDropped ?? 0,
      guardNoSignal: guard?.noSignalDropped ?? 0,
    );
  }

  /// Recency multiplier for a song played this session or in history within
  /// [recentPlayWindow]. This is never an exclusion.
  static double recencyFactorFor(
    String songId,
    DateTime now,
    Map<String, DateTime> recentPlays, {
    Set<String> sessionPlayedIds = const {},
    Duration window = recentPlayWindow,
    double factor = recentPlayFactor,
  }) {
    if (sessionPlayedIds.contains(songId)) return factor;
    final playedAt = recentPlays[songId];
    if (playedAt == null) return 1.0;
    final age = now.difference(playedAt);
    if (age <= window) return factor;
    return 1.0;
  }
}
