import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:nictune/data/recommendations/recommendation_service.dart';
import 'package:nictune/domain/models/song.dart';

Song _song(
  String id, {
  String? title,
  String artist = 'Artist',
  Duration duration = const Duration(minutes: 3),
}) {
  return Song(
    id: id,
    title: title ?? 'Song $id',
    artist: artist,
    thumbnailUrl: '',
    duration: duration,
  );
}

/// A radio loader that always returns the same batch for every seed.
RecommendationSeedLoader _radioReturns(List<Song> songs) {
  return (seed) async => songs;
}

RecommendationRelatedLoader _relatedFails() {
  return (seedId) async => throw StateError('related failed');
}

void main() {
  group('seed selection', () {
    test('picks up to three seeds, preferring distinct artists', () {
      final history = [
        _song('a1', artist: 'A'),
        _song('a2', artist: 'A'),
        _song('b1', artist: 'B'),
        _song('b2', artist: 'B'),
        _song('c1', artist: 'C'),
        _song('d1', artist: 'D'),
      ];

      final seeds = selectRecommendationSeeds(
        history: history,
        liked: const [],
        random: Random(7),
      );

      expect(seeds, hasLength(3));
      expect(seeds.map((song) => song.artist).toSet(), hasLength(3));
    });

    test('uses at most 20 history and 10 liked songs as candidates', () {
      final history = [
        for (var index = 0; index < 25; index++)
          _song('h$index', artist: 'H$index'),
      ];
      final liked = [
        for (var index = 0; index < 15; index++)
          _song('l$index', artist: 'L$index'),
      ];

      final seeds = selectRecommendationSeeds(
        history: history,
        liked: liked,
        random: Random(1),
        maxSeeds: 100,
      );

      // maxSeeds above the candidate cap proves the candidate limits.
      expect(seeds, hasLength(30));
      expect(seeds.where((song) => song.id.startsWith('h')), hasLength(20));
      expect(seeds.where((song) => song.id.startsWith('l')), hasLength(10));
    });

    test('liked songs seed too even with no history', () {
      final seeds = selectRecommendationSeeds(
        history: const [],
        liked: [_song('liked', artist: 'L')],
        random: Random(1),
      );

      expect(seeds.map((song) => song.id), ['liked']);
    });
  });

  group('RecommendationService', () {
    test('returns no seeds status when history and likes are empty', () async {
      final service = RecommendationService(
        loadRadioPage: _radioReturns([_song('never')]),
        loadRelated: _relatedFails(),
      );

      final result = await service.build(
        history: const [],
        liked: const [],
        playlistSongs: [_song('playlist')],
      );

      expect(result.hasSeeds, isFalse);
      expect(result.songs, isEmpty);
    });

    test('keeps liked and playlist radio songs, removing only seeds', () async {
      final seed = _song('seed', artist: 'Seed Artist');
      final liked = [
        for (var i = 0; i < 4; i++) _song('liked$i', artist: 'Liked Artist $i'),
      ];
      final playlistSong = _song('playlist', artist: 'Playlist Artist');
      final fresh = _song('fresh', artist: 'Fresh Artist');

      final service = RecommendationService(
        loadRadioPage: _radioReturns([seed, ...liked, playlistSong, fresh]),
        loadRelated: _relatedFails(),
      );

      final result = await service.build(
        history: [seed],
        liked: liked,
        playlistSongs: [playlistSong],
      );

      final seedIds = result.seeds.map((song) => song.id).toSet();
      final keptIds = result.songs.map((song) => song.id).toList();
      expect(keptIds, containsAll(['playlist', 'fresh']));
      final nonSeedLiked = [
        for (final song in liked)
          if (!seedIds.contains(song.id)) song.id,
      ];
      expect(nonSeedLiked, isNotEmpty);
      expect(keptIds, containsAll(nonSeedLiked));
      expect(keptIds.any(seedIds.contains), isFalse);
      expect(result.removedAsLibrary, 0);
    });

    test(
      'removes history played in the last 24h but keeps older history',
      () async {
        final now = DateTime(2026, 12, 29, 12);
        final seed = _song('seed', artist: 'Seed Artist');
        final recentSong = _song('recent', artist: 'Recent Artist');
        final oldSong = _song('old', artist: 'Old Artist');
        final fresh = _song('fresh', artist: 'Fresh Artist');

        final service = RecommendationService(
          loadRadioPage: _radioReturns([seed, recentSong, oldSong, fresh]),
          loadRelated: _relatedFails(),
          now: () => now,
        );

        final result = await service.build(
          history: [seed],
          liked: const [],
          recentPlays: {
            'recent': now.subtract(const Duration(hours: 1)),
            'old': now.subtract(const Duration(days: 3)),
          },
        );

        expect(result.songs.map((song) => song.id), ['old', 'fresh']);
        expect(result.removedAsSeed, 1);
        expect(result.removedAsRecentPlay, 1);
      },
    );

    test(
      'rejects songs longer than twelve minutes and zero-duration items',
      () async {
        final service = RecommendationService(
          loadRadioPage: _radioReturns([
            _song('ok'),
            _song('long', duration: const Duration(minutes: 13)),
            _song('zero', duration: Duration.zero),
          ]),
          loadRelated: _relatedFails(),
        );

        final result = await service.build(
          history: [_song('seed')],
          liked: const [],
          playlistSongs: const [],
        );

        expect(result.songs.map((song) => song.id), ['ok']);
        expect(result.removedByDuration, 2);
      },
    );

    test('caps each artist at two songs', () async {
      final service = RecommendationService(
        loadRadioPage: _radioReturns([
          _song('a1', artist: 'Prolific'),
          _song('a2', artist: 'Prolific'),
          _song('a3', artist: 'Prolific'),
          _song('a4', artist: 'Prolific'),
          _song('b1', artist: 'Other'),
        ]),
        loadRelated: _relatedFails(),
      );

      final result = await service.build(
        history: [_song('seed')],
        liked: const [],
        playlistSongs: const [],
      );

      expect(result.songs, hasLength(3));
      expect(
        result.songs.where((song) => song.artist == 'Prolific'),
        hasLength(2),
      );
      expect(result.removedByArtistCap, 2);
    });

    test('removes duplicate ids and near-duplicate titles', () async {
      final service = RecommendationService(
        loadRadioPage: _radioReturns([
          _song('one', title: 'Midnight Rain'),
          _song('one', title: 'Midnight Rain'),
          _song('two', title: 'Midnight Rain (Official Video)'),
          _song('three', title: 'Different Song'),
        ]),
        loadRelated: _relatedFails(),
      );

      final result = await service.build(
        history: [_song('seed')],
        liked: const [],
        playlistSongs: const [],
      );

      expect(result.songs.map((song) => song.id), ['one', 'three']);
      expect(result.removedDuplicateId, 1);
      expect(result.removedDuplicateTitle, 1);
    });

    test('merges radio pages round-robin across seeds', () async {
      final first = _song('a1', artist: 'A');
      final second = _song('b1', artist: 'B');

      final service = RecommendationService(
        loadRadioPage: (seed) async => seed.id == first.id
            ? [
                _song('a2', artist: 'A'),
                _song('a3', artist: 'A'),
                _song('a4', artist: 'A'),
              ]
            : [
                _song('b2', artist: 'B'),
                _song('b3', artist: 'B'),
                _song('b4', artist: 'B'),
              ],
        loadRelated: _relatedFails(),
      );

      final result = await service.build(
        history: [first, second],
        liked: const [],
        playlistSongs: const [],
      );

      // One song per artist per round, so the merged order alternates seeds
      // until each artist hits the two-song cap.
      expect(
        result.songs.map((song) => song.id),
        unorderedEquals(['a2', 'b2', 'a3', 'b3']),
      );
    });

    test('falls back to related songs when radio fails', () async {
      final service = RecommendationService(
        loadRadioPage: (seed) async => throw StateError('radio down'),
        loadRelated: (seedId) async => [_song('related-$seedId')],
      );

      final result = await service.build(
        history: [_song('seed')],
        liked: const [],
        playlistSongs: const [],
      );

      expect(result.songs.map((song) => song.id), ['related-seed']);
    });

    test('times out a hanging radio call and uses related songs', () async {
      final service = RecommendationService(
        loadRadioPage: (seed) => Completer<List<Song>>().future,
        loadRelated: (seedId) async => [_song('related-$seedId')],
        callTimeout: const Duration(milliseconds: 20),
      );

      final result = await service.build(
        history: [_song('seed')],
        liked: const [],
        playlistSongs: const [],
      );

      expect(result.songs.map((song) => song.id), ['related-seed']);
    });

    test(
      'times out hanging radio and related calls without throwing',
      () async {
        final service = RecommendationService(
          loadRadioPage: (seed) => Completer<List<Song>>().future,
          loadRelated: (seedId) => Completer<List<Song>>().future,
          callTimeout: const Duration(milliseconds: 20),
        );

        final result = await service.build(
          history: [_song('seed')],
          liked: const [],
          playlistSongs: const [],
        );

        expect(result.hasSeeds, isTrue);
        expect(result.songs, isEmpty);
      },
    );

    test('one failing seed does not remove songs from other seeds', () async {
      final first = _song('a1', artist: 'A');
      final second = _song('b1', artist: 'B');

      final service = RecommendationService(
        loadRadioPage: (seed) async {
          if (seed.id == first.id) throw StateError('seed A failed');
          return [_song('b2', artist: 'B')];
        },
        loadRelated: (seedId) async => throw StateError('related failed'),
      );

      final result = await service.build(
        history: [first, second],
        liked: const [],
        playlistSongs: const [],
      );

      expect(result.songs.map((song) => song.id), ['b2']);
    });

    test('hides the shelf silently when radio and related both fail', () async {
      final service = RecommendationService(
        loadRadioPage: (seed) async => throw StateError('radio down'),
        loadRelated: (seedId) async => throw StateError('related down'),
      );

      final result = await service.build(
        history: [_song('seed')],
        liked: const [],
        playlistSongs: const [],
      );

      expect(result.hasSeeds, isTrue);
      expect(result.songs, isEmpty);
    });
  });
}
