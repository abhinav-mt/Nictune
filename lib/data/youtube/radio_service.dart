import 'dart:async';
import 'dart:math';

import '../../domain/models/content_language.dart';
import '../../domain/models/song.dart';
import 'radio_grouping.dart';
import 'song_filters.dart';

export 'radio_grouping.dart' show groupKeyForSong, normalizeRadioArtist;

/// The YouTube operations [RadioService] needs.
///
/// Kept as an interface so the service can be unit-tested without network
/// access. [YoutubeService] implements it.
abstract interface class RadioSource {
  /// The YouTube Mix/radio playlist for [videoId] (`RD<videoId>`).
  Future<List<Song>> getRadioMix(String videoId);

  /// Videos YouTube associates with [videoId].
  Future<List<Song>> getRelated(String videoId);

  /// A plain YouTube search.
  Future<List<Song>> search(String query);

  /// Curated trending rows, used only when every radio source is empty.
  Future<List<Song>> getTrending({String category = 'trending'});
}

/// Builds varied, radio-like batches from a seed song.
///
/// Autoplay is deliberately independent of the user's likes, playlists and
/// listening history: every candidate comes from YouTube's mix/related data or
/// from searches inferred from the seed itself.
class RadioService {
  RadioService({
    required RadioSource source,
    Random? random,
    int batchSize = 15,
  }) : _source = source,
       _random = random ?? Random(),
       _batchSize = batchSize;

  final RadioSource _source;
  final Random _random;
  final int _batchSize;

  /// Fetches a cleaned, diversified radio batch for [seed].
  ///
  /// [excludeIds] are songs already queued or played. [avoidGroupKeys] are
  /// movie/album groups used by recent batches, so the radio drifts instead of
  /// looping on the same film.
  Future<List<Song>> fetchRadio(
    Song seed, {
    Set<String> excludeIds = const {},
    Set<String> avoidGroupKeys = const {},
  }) async {
    final plan = RadioQueryPlan.fromSeed(seed);

    // Fetch every source in parallel. A failing source contributes nothing.
    final sources = await Future.wait<List<Song>>([
      _safe(() => _source.getRadioMix(seed.id)),
      _safe(() => _source.getRelated(seed.id)),
      for (final query in plan.queries) _safe(() => _source.search(query)),
    ]);

    var batch = buildRadioBatch(
      sources: sources,
      seed: seed,
      excludeIds: excludeIds,
      avoidGroupKeys: avoidGroupKeys,
      limit: _batchSize,
      random: _random,
    );

    // If the recent-group filter removed everything, allow those groups again
    // rather than leaving playback with nothing to play.
    if (batch.isEmpty && avoidGroupKeys.isNotEmpty) {
      batch = buildRadioBatch(
        sources: sources,
        seed: seed,
        excludeIds: excludeIds,
        avoidGroupKeys: const {},
        limit: _batchSize,
        random: _random,
      );
    }

    // Last resort: trending. The caller decides what to do with an empty batch;
    // this never clears the current song or stops playback by itself.
    if (batch.isEmpty) {
      final trending = await _safe(() => _source.getTrending());
      batch = buildRadioBatch(
        sources: [trending],
        seed: seed,
        excludeIds: excludeIds,
        avoidGroupKeys: const {},
        limit: _batchSize,
        random: _random,
      );
    }

    return batch;
  }

  Future<List<Song>> _safe(Future<List<Song>> Function() fetch) async {
    try {
      return await fetch();
    } catch (_) {
      return const [];
    }
  }

}

/// The searches inferred from a seed's metadata.
///
/// Only the seed is inspected; no user library or history is involved.
class RadioQueryPlan {
  const RadioQueryPlan({required this.queries, this.language, this.mood});

  final List<String> queries;
  final String? language;
  final String? mood;

  factory RadioQueryPlan.fromSeed(Song seed) {
    final text = '${seed.title} ${seed.artist}'.toLowerCase();
    final language =
        contentLanguageForSong(seed)?.displayName ?? detectRadioLanguage(text);
    final mood = detectRadioMood(text);
    final artist = seed.artist.trim();
    final queries = <String>{};

    if (artist.isNotEmpty) {
      queries.add('$artist songs');
      queries.add('$artist hits');
    }

    if (language != null) {
      queries.add('$language ${mood ?? 'melody'} songs');
    } else if (mood != null) {
      queries.add('$mood songs');
    } else if (artist.isNotEmpty) {
      // When the upload channel is not an artist name, this still nudges
      // YouTube toward the same style.
      queries.add('$artist similar songs');
    }

    return RadioQueryPlan(
      queries: queries.toList(growable: false),
      language: language,
      mood: mood,
    );
  }
}

/// Guesses the seed's language from the single shared language mapping used
/// by Home (scripts, keywords and channel allowlists).
String? detectRadioLanguage(String text) =>
    detectContentLanguage(text)?.displayName;

/// Guesses [song]'s language from its title and artist/channel metadata.
String? radioLanguageForSong(Song song) =>
    contentLanguageForSong(song)?.displayName;

const List<MapEntry<String, List<String>>> _moodKeywords = [
  MapEntry('sad', [
    'sad',
    'heartbreak',
    'breakup',
    'break up',
    'cry',
    'pain',
    'lonely',
    'tragedy',
    'emotional',
  ]),
  MapEntry('romantic', [
    'love',
    'romantic',
    'romance',
    'valentine',
    'ishq',
    'pyar',
    'prema',
    'kadhal',
  ]),
  MapEntry('melody', ['melody', 'slow', 'soft', 'soulful']),
  MapEntry('party', ['party', 'dance', 'club', 'edm']),
  MapEntry('devotional', [
    'devotional',
    'bhakti',
    'bhajan',
    'temple',
    'mantra',
  ]),
  MapEntry('chill', ['chill', 'lofi', 'lo-fi', 'relax']),
  MapEntry('energetic', ['workout', 'energy', 'motivation']),
];

/// Guesses a broad mood from words already present in the seed metadata.
String? detectRadioMood(String text) {
  for (final entry in _moodKeywords) {
    for (final word in entry.value) {
      if (_wordPattern(word).hasMatch(text)) return entry.key;
    }
  }
  return null;
}

RegExp _wordPattern(String word) {
  return RegExp('\\b${RegExp.escape(word)}\\b', caseSensitive: false);
}

/// Cleans each source, shuffles it, then round-robins the sources and applies
/// diversity rules.
///
/// Public so the rules can be unit-tested without a [RadioService].
List<Song> buildRadioBatch({
  required List<List<Song>> sources,
  required Song seed,
  Set<String> excludeIds = const {},
  Set<String> avoidGroupKeys = const {},
  int limit = 15,
  Random? random,
}) {
  final rng = random ?? Random();
  final seenIds = <String>{seed.id, ...excludeIds};
  final seenTitles = <String>{normalizeSongTitle(seed.title)};
  final cleaned = <List<Song>>[];

  for (final source in sources) {
    final songs = <Song>[];
    for (final song in source) {
      if (!seenIds.add(song.id)) continue;
      if (!isRadioSong(song)) continue;

      final title = normalizeSongTitle(song.title);
      if (title.isEmpty || !seenTitles.add(title)) continue;
      songs.add(song);
    }
    songs.shuffle(rng);
    cleaned.add(songs);
  }

  return _diversify(
    sources: cleaned,
    avoidGroupKeys: avoidGroupKeys,
    limit: limit,
  );
}

List<Song> _diversify({
  required List<List<Song>> sources,
  required Set<String> avoidGroupKeys,
  required int limit,
}) {
  final candidates = _interleave(sources);
  final picked = <Song>[];
  final pickedIds = <String>{};
  final pickedTitles = <String>{};
  final groupCounts = <String, int>{};
  final artistCounts = <String, int>{};
  String? lastArtist;

  var pending = candidates;
  while (picked.length < limit && pending.isNotEmpty) {
    final deferred = <Song>[];
    var progressed = false;

    for (final song in pending) {
      if (picked.length >= limit) break;
      if (pickedIds.contains(song.id)) continue;

      final title = normalizeSongTitle(song.title);
      if (title.isEmpty || pickedTitles.contains(title)) continue;

      final group = groupKeyForSong(song);
      final hasGroup = group.isNotEmpty;
      if (hasGroup && avoidGroupKeys.contains(group)) continue;
      if (hasGroup && (groupCounts[group] ?? 0) >= 1) continue;

      final artist = _normalizeArtist(song.artist);
      final hasArtist = artist.isNotEmpty;
      if (hasArtist && (artistCounts[artist] ?? 0) >= 2) continue;

      if (hasArtist && artist == lastArtist) {
        // Hold this song back so a different artist can break the run.
        deferred.add(song);
        continue;
      }

      pickedIds.add(song.id);
      pickedTitles.add(title);
      if (hasGroup) groupCounts[group] = (groupCounts[group] ?? 0) + 1;
      if (hasArtist) artistCounts[artist] = (artistCounts[artist] ?? 0) + 1;
      if (hasArtist) lastArtist = artist;
      picked.add(song);
      progressed = true;
    }

    if (!progressed) break;
    pending = deferred;
  }

  return picked;
}

/// Round-robins one song from each source per pass.
List<Song> _interleave(List<List<Song>> sources) {
  final result = <Song>[];
  final cursors = List<int>.filled(sources.length, 0);
  var added = true;

  while (added) {
    added = false;
    for (var i = 0; i < sources.length; i++) {
      if (cursors[i] < sources[i].length) {
        result.add(sources[i][cursors[i]++]);
        added = true;
      }
    }
  }

  return result;
}

String _normalizeArtist(String artist) => normalizeRadioArtist(artist);
