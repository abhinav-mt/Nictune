import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:nictune/data/youtube/radio_service.dart';
import 'package:nictune/data/youtube/song_filters.dart';
import 'package:nictune/domain/models/song.dart';

Song _song(
  String id,
  String title, {
  String artist = 'Artist',
  Duration duration = const Duration(minutes: 3),
}) {
  return Song(
    id: id,
    title: title,
    artist: artist,
    thumbnailUrl: '',
    duration: duration,
  );
}

class _FakeRadioSource implements RadioSource {
  _FakeRadioSource({
    this.mix = const [],
    this.related = const [],
    this.searchResults = const [],
    this.trending = const [],
    this.failAll = false,
  });

  final List<Song> mix;
  final List<Song> related;
  final List<Song> searchResults;
  final List<Song> trending;
  final bool failAll;

  @override
  Future<List<Song>> getRadioMix(String videoId) async {
    if (failAll) throw Exception('mix failed');
    return mix;
  }

  @override
  Future<List<Song>> getRelated(String videoId) async {
    if (failAll) throw Exception('related failed');
    return related;
  }

  @override
  Future<List<Song>> search(String query) async {
    if (failAll) throw Exception('search failed');
    return searchResults;
  }

  @override
  Future<List<Song>> getTrending({String category = 'trending'}) async {
    return trending;
  }
}

void main() {
  group('groupKeyForSong', () {
    test('extracts movie/album groups from common title shapes', () {
      expect(groupKeyForSong(_song('1', 'Song (From "Leo")')), 'leo');
      expect(groupKeyForSong(_song('2', 'Song [From Vikram]')), 'vikram');
      expect(groupKeyForSong(_song('3', 'Song - Jailer')), 'jailer');
      expect(groupKeyForSong(_song('4', 'Song | Animal')), 'animal');
    });

    test('falls back to the artist when no group is present', () {
      expect(
        groupKeyForSong(_song('1', 'Just a Song', artist: 'Anirudh')),
        'anirudh',
      );
    });
  });

  group('RadioService', () {
    test('allows at most one song per movie/album in a batch', () async {
      final seed = _song('seed', 'Seed', artist: 'Seed Artist');
      final source = _FakeRadioSource(
        mix: [
          _song('a', 'A (From "Leo")', artist: 'Artist A'),
          _song('b', 'B (From "Leo")', artist: 'Artist B'),
          _song('c', 'C (From "Vikram")', artist: 'Artist C'),
        ],
      );
      final service = RadioService(source: source, random: Random(1));

      final batch = await service.fetchRadio(seed);
      final groups = batch.map(groupKeyForSong).toList();

      expect(groups.where((group) => group == 'leo').length, 1);
      expect(groups, contains('vikram'));
    });

    test('never places the same artist back-to-back', () async {
      final seed = _song('seed', 'Seed', artist: 'Seed Artist');
      final source = _FakeRadioSource(
        mix: [
          _song('a1', 'A1 (From "M1")', artist: 'A'),
          _song('a2', 'A2 (From "M2")', artist: 'A'),
          _song('b1', 'B1 (From "M3")', artist: 'B'),
          _song('b2', 'B2 (From "M4")', artist: 'B'),
          _song('c1', 'C1 (From "M5")', artist: 'C'),
        ],
      );
      final service = RadioService(source: source, random: Random(1));

      final batch = await service.fetchRadio(seed);

      expect(batch.length, greaterThan(1));
      for (var i = 1; i < batch.length; i++) {
        expect(batch[i].artist, isNot(batch[i - 1].artist));
      }
    });

    test('filters already-played songs', () async {
      final seed = _song('seed', 'Seed');
      final played = _song('played', 'Played Song');
      final fresh = _song('fresh', 'Fresh Song', artist: 'Other');

      final source = _FakeRadioSource(mix: [played, fresh]);
      final service = RadioService(source: source, random: Random(1));

      final batch = await service.fetchRadio(seed, excludeIds: {'played'});

      expect(batch.map((song) => song.id), ['fresh']);
    });

    test('drops mixes, long videos, short clips and slowed uploads', () async {
      final seed = _song('seed', 'Seed');
      final source = _FakeRadioSource(
        mix: [
          _song('ok', 'Good Song', artist: 'A'),
          _song('mix', 'Party Mix', artist: 'B'),
          _song(
            'long',
            'Long Song',
            artist: 'C',
            duration: const Duration(minutes: 9),
          ),
          _song(
            'short',
            'Short Clip',
            artist: 'D',
            duration: const Duration(seconds: 60),
          ),
          _song('slowed', 'Song Slowed + Reverb', artist: 'E'),
        ],
      );
      final service = RadioService(source: source, random: Random(1));

      final batch = await service.fetchRadio(seed);

      expect(batch.map((song) => song.id), ['ok']);
    });

    test('avoids groups used by recent batches', () async {
      final seed = _song('seed', 'Seed');
      final source = _FakeRadioSource(
        mix: [
          _song('a', 'A (From "Leo")', artist: 'A'),
          _song('b', 'B (From "Vikram")', artist: 'B'),
        ],
      );
      final service = RadioService(source: source, random: Random(1));

      final batch = await service.fetchRadio(seed, avoidGroupKeys: {'leo'});

      expect(batch.map((song) => song.id), ['b']);
    });

    test('falls back to trending when every radio source fails', () async {
      final seed = _song('seed', 'Seed');
      final trending = _song('trend', 'Trending Song', artist: 'Trend Artist');
      final source = _FakeRadioSource(failAll: true, trending: [trending]);
      final service = RadioService(source: source, random: Random(1));

      final batch = await service.fetchRadio(seed);

      expect(batch.map((song) => song.id), ['trend']);
    });

    test('legacy fallback leaves language filtering to autoplay', () async {
      final seed = _song('seed', 'Malayalam Seed', artist: 'Seed Artist');
      final source = _FakeRadioSource(
        mix: [
          _song('mix-ml', 'Malayalam Melody Song', artist: 'Mix ML'),
          _song('mix-ta', 'தமிழ் பாடல்', artist: 'Mix TA'),
        ],
        related: [
          _song('rel-ml', 'Malayalam Related Song', artist: 'Related ML'),
          _song('rel-hi', 'Bollywood Song', artist: 'T-Series'),
        ],
        searchResults: [
          _song('search-ml', 'Mollywood Search Song', artist: 'Search ML'),
          _song('search-ta', 'Tamil Search Song', artist: 'Search TA'),
        ],
      );
      final service = RadioService(source: source, random: Random(2));

      final batch = await service.fetchRadio(seed);
      final ids = batch.map((song) => song.id).toSet();

      expect(
        ids,
        containsAll([
          'mix-ml',
          'mix-ta',
          'rel-ml',
          'rel-hi',
          'search-ml',
          'search-ta',
        ]),
      );
    });
  });

  group('RadioQueryPlan', () {
    test('infers language from the seed metadata', () {
      final plan = RadioQueryPlan.fromSeed(
        _song('seed', 'Mazhamegham', artist: 'Saregama Malayalam'),
      );

      expect(plan.language, 'Malayalam');
      expect(plan.queries, contains('Malayalam melody songs'));
    });

    test('combines language and mood', () {
      final plan = RadioQueryPlan.fromSeed(
        _song('seed', 'Sad Love Song', artist: 'Tamil Hits'),
      );

      expect(plan.language, 'Tamil');
      expect(plan.mood, 'sad');
      expect(plan.queries, contains('Tamil sad songs'));
    });

    test('detects Indic scripts', () {
      final plan = RadioQueryPlan.fromSeed(
        _song('seed', 'മഴമേഘം', artist: 'Unknown'),
      );

      expect(plan.language, 'Malayalam');
    });
  });

  group('normalizeSongTitle', () {
    test('keeps non-Latin titles so they are not filtered out', () {
      expect(normalizeSongTitle('മഴമേഘം (Official Video)'), isNotEmpty);
    });
  });
}
