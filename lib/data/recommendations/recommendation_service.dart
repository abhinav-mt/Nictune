import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../core/utils/debug_log.dart';
import '../../domain/models/song.dart';
import '../youtube/song_filters.dart';

/// Loads the first radio page for one seed.
typedef RecommendationSeedLoader = Future<List<Song>> Function(Song seed);

/// Loads related videos when the radio request fails.
typedef RecommendationRelatedLoader =
    Future<List<Song>> Function(String seedId);

/// Songs played in history within this window are not recommended again.
const Duration recommendationRecentPlayWindow = Duration(hours: 24);

/// The songs and diagnostics produced for a single recommendation refresh.
@immutable
class RecommendationResult {
  const RecommendationResult({
    this.songs = const [],
    this.seeds = const [],
    this.removedByDuration = 0,
    this.removedAsLibrary = 0,
    this.removedAsSeed = 0,
    this.removedAsRecentPlay = 0,
    this.removedDuplicateId = 0,
    this.removedDuplicateTitle = 0,
    this.removedByArtistCap = 0,
  });

  final List<Song> songs;
  final List<Song> seeds;

  final int removedByDuration;

  /// Retained for API compatibility. Library songs (liked, playlist) are no
  /// longer removed from recommendations, so this is always zero.
  final int removedAsLibrary;

  /// Songs removed because they were one of the shelf's seeds.
  final int removedAsSeed;

  /// Songs removed because history shows they were played in the last 24h.
  final int removedAsRecentPlay;

  final int removedDuplicateId;
  final int removedDuplicateTitle;
  final int removedByArtistCap;

  bool get hasSeeds => seeds.isNotEmpty;

  bool get isEmpty => songs.isEmpty;
}

/// Builds personalised recommendations from history and liked songs.
///
/// History and likes choose the seeds (and recently played songs are skipped
/// for 24 hours). Liked and playlist songs returned by YouTube radio are kept
/// and recommended normally.
class RecommendationService {
  RecommendationService({
    required RecommendationSeedLoader loadRadioPage,
    required RecommendationRelatedLoader loadRelated,
    Random? random,
    Duration callTimeout = defaultCallTimeout,
    DateTime Function()? now,
  }) : _loadRadioPage = loadRadioPage,
       _loadRelated = loadRelated,
       _random = random ?? Random(),
       _callTimeout = callTimeout,
       _now = now ?? DateTime.now;

  final RecommendationSeedLoader _loadRadioPage;
  final RecommendationRelatedLoader _loadRelated;
  final Random _random;
  final Duration _callTimeout;
  final DateTime Function() _now;

  /// Every individual radio/related request is bounded so one slow seed can
  /// never hold the shelf in its skeleton state.
  static const Duration defaultCallTimeout = Duration(seconds: 10);

  static const int maxHistorySeeds = 20;
  static const int maxLikedSeeds = 10;
  static const int maxSeeds = 3;
  static const int maxSongs = 20;
  static const int maxSongsPerArtist = 2;
  static const Duration maxSongDuration = Duration(minutes: 12);

  Future<RecommendationResult> build({
    required List<Song> history,
    required List<Song> liked,
    List<Song> playlistSongs = const [],
    Map<String, DateTime> recentPlays = const {},
  }) async {
    final seeds = selectRecommendationSeeds(
      history: history,
      liked: liked,
      random: _random,
    );

    if (seeds.isEmpty) {
      debugLog(
        'Recommendations: no seeds '
        '(history=${history.length}, liked=${liked.length})',
      );
      return const RecommendationResult();
    }

    final seedIds = {for (final seed in seeds) seed.id};
    debugLog(
      'Recommendations: seeds=${seeds.length} '
      '${seeds.map((seed) => '${seed.id} (${seed.artist})').toList()}',
    );

    final batches = await Future.wait(
      seeds.map((seed) async {
        final songs = await _loadForSeed(seed);
        debugLog('Recommendations: seed=${seed.id} returned=${songs.length}');
        return songs;
      }),
    );

    // Only seeds and history played within the last 24 hours are removed.
    // Liked and playlist songs are kept; playlistSongs is accepted for API
    // compatibility but never used as an exclusion.
    final now = _now();
    final recentlyPlayedIds = <String>{
      for (final entry in recentPlays.entries)
        if (now.difference(entry.value) <= recommendationRecentPlayWindow)
          entry.key,
    };

    final seenTitles = <String>{};
    for (final seed in seeds) {
      final title = normalizeSongTitle(seed.title);
      if (title.isNotEmpty) seenTitles.add(title);
    }

    final songs = <Song>[];
    final seenIds = <String>{};
    final artistCounts = <String, int>{};

    var removedByDuration = 0;
    const removedAsLibrary = 0;
    var removedAsSeed = 0;
    var removedAsRecentPlay = 0;
    var removedDuplicateId = 0;
    var removedDuplicateTitle = 0;
    var removedByArtistCap = 0;

    final longestBatch = batches.fold<int>(
      0,
      (longest, batch) => batch.length > longest ? batch.length : longest,
    );

    candidates:
    for (var round = 0; round < longestBatch; round++) {
      // Merge round-robin so every seed contributes to the top of the shelf.
      for (final batch in batches) {
        if (round >= batch.length) continue;

        final song = batch[round];
        if (song.duration <= Duration.zero || song.duration > maxSongDuration) {
          removedByDuration += 1;
          continue;
        }
        if (seedIds.contains(song.id)) {
          removedAsSeed += 1;
          continue;
        }
        if (recentlyPlayedIds.contains(song.id)) {
          removedAsRecentPlay += 1;
          continue;
        }
        if (!seenIds.add(song.id)) {
          removedDuplicateId += 1;
          continue;
        }

        final title = normalizeSongTitle(song.title);
        if (title.isNotEmpty && !seenTitles.add(title)) {
          removedDuplicateTitle += 1;
          continue;
        }

        final artist = song.artist.trim().toLowerCase();
        final artistCount = artistCounts[artist] ?? 0;
        if (artistCount >= maxSongsPerArtist) {
          removedByArtistCap += 1;
          continue;
        }
        artistCounts[artist] = artistCount + 1;

        songs.add(song);
        if (songs.length >= maxSongs) break candidates;
      }
    }

    debugLog(
      'Recommendations: final=${songs.length} '
      'removed(duration=$removedByDuration seed=$removedAsSeed '
      'recent24h=$removedAsRecentPlay library=$removedAsLibrary '
      'duplicateId=$removedDuplicateId duplicateTitle=$removedDuplicateTitle '
      'artistCap=$removedByArtistCap) '
      'recentWindowIds=${recentlyPlayedIds.length}',
    );

    return RecommendationResult(
      songs: List<Song>.unmodifiable(songs),
      seeds: List<Song>.unmodifiable(seeds),
      removedByDuration: removedByDuration,
      removedAsLibrary: removedAsLibrary,
      removedAsSeed: removedAsSeed,
      removedAsRecentPlay: removedAsRecentPlay,
      removedDuplicateId: removedDuplicateId,
      removedDuplicateTitle: removedDuplicateTitle,
      removedByArtistCap: removedByArtistCap,
    );
  }

  Future<List<Song>> _loadForSeed(Song seed) async {
    final stopwatch = Stopwatch()..start();

    debugLog('Recommendations: seed=${seed.id} radio start');
    try {
      final songs = await _loadRadioPage(seed).timeout(_callTimeout);
      if (songs.isNotEmpty) {
        debugLog(
          'Recommendations: seed=${seed.id} radio done: ${songs.length} songs '
          'in ${stopwatch.elapsedMilliseconds}ms',
        );
        return songs;
      }
      debugLog('Recommendations: seed=${seed.id} radio empty, using related');
    } catch (error, stackTrace) {
      debugLog(
        'Recommendations: seed=${seed.id} radio failed: $error; '
        'using related\n$stackTrace',
      );
    }

    debugLog('Recommendations: seed=${seed.id} related start');
    try {
      final related = await _loadRelated(seed.id).timeout(_callTimeout);
      debugLog(
        'Recommendations: seed=${seed.id} related done: ${related.length} '
        'songs in ${stopwatch.elapsedMilliseconds}ms',
      );
      return related;
    } catch (error, stackTrace) {
      debugLog(
        'Recommendations: seed=${seed.id} related failed: $error\n$stackTrace',
      );
      return const [];
    }
  }
}

/// Chooses up to [maxSeeds] random seeds from recent history and liked songs.
///
/// History contributes up to [RecommendationService.maxHistorySeeds] distinct
/// songs and likes up to [RecommendationService.maxLikedSeeds]. Different
/// artists are preferred, falling back to additional songs only when needed to
/// fill the seed slots.
List<Song> selectRecommendationSeeds({
  required List<Song> history,
  required List<Song> liked,
  Random? random,
  int maxSeeds = RecommendationService.maxSeeds,
}) {
  if (maxSeeds <= 0) return const [];

  final candidates = <Song>[];
  final candidateIds = <String>{};

  void addCandidates(Iterable<Song> songs, int limit) {
    var added = 0;
    for (final song in songs) {
      if (added >= limit) break;
      if (song.id.isEmpty || !candidateIds.add(song.id)) continue;
      candidates.add(song);
      added += 1;
    }
  }

  addCandidates(history, RecommendationService.maxHistorySeeds);
  addCandidates(liked, RecommendationService.maxLikedSeeds);
  if (candidates.isEmpty) return const [];

  final shuffled = [...candidates]..shuffle(random ?? Random());
  final chosen = <Song>[];
  final artists = <String>{};

  for (final song in shuffled) {
    if (chosen.length >= maxSeeds) break;
    final artist = song.artist.trim().toLowerCase();
    if (artist.isEmpty || artists.add(artist)) {
      chosen.add(song);
    }
  }

  if (chosen.length < maxSeeds) {
    for (final song in shuffled) {
      if (chosen.length >= maxSeeds) break;
      if (chosen.any((picked) => picked.id == song.id)) continue;
      chosen.add(song);
    }
  }

  return List<Song>.unmodifiable(chosen);
}
