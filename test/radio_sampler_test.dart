import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:nictune/data/audio/radio_sampler.dart';
import 'package:nictune/domain/models/song.dart';

Song _song(
  int index, {
  String? id,
  String? title,
  String? artist,
  Duration duration = const Duration(minutes: 3),
}) {
  return Song(
    id: id ?? 's$index',
    title: title ?? 'Malayalam Song $index',
    artist: artist ?? 'Artist $index',
    thumbnailUrl: '',
    duration: duration,
  );
}

List<Song> _pool(
  int start,
  int count, {
  String? titlePrefix,
  String Function(int index)? artist,
  String Function(int index)? id,
}) {
  return [
    for (var i = start; i < start + count; i++)
      _song(
        i,
        id: id?.call(i),
        title: titlePrefix == null ? null : '$titlePrefix $i',
        artist: artist?.call(i),
      ),
  ];
}

void main() {
  group('RadioSampler', () {
    test(
      'two runs differ but stay in the top 40 with the first 5 from the top 10',
      () {
        // 60 candidates; the first 40 form the sampling pool.
        final candidates = _pool(0, 60, artist: (i) => 'Artist ${i % 20}');

        RadioSampleResult run(int seed) {
          return RadioSampler(random: Random(seed)).sample(
            candidates: candidates,
            stationLanguage: 'Malayalam',
            batchSize: 20,
          );
        }

        final first = run(1);
        final second = run(2);

        expect(first.picks, hasLength(20));
        expect(second.picks, hasLength(20));
        expect(first.poolSize, RadioSampler.maxPoolSize);
        expect(
          first.songs.map((song) => song.id).toList(),
          isNot(second.songs.map((song) => song.id).toList()),
        );
        for (final result in [first, second]) {
          expect(result.picks.every((pick) => pick.rank < 40), isTrue);
          expect(result.picks.take(5).every((pick) => pick.rank < 10), isTrue);
          expect(
            result.picks.where((pick) => pick.rank >= 24).length,
            lessThanOrEqualTo(2),
          );
        }
      },
    );

    test('drops wrong-language candidates when 12 or more similar remain', () {
      final candidates = [
        ..._pool(0, 24),
        ..._pool(
          100,
          10,
          titlePrefix: 'Tamil Song',
          artist: (i) => 'Tamil Singer $i',
        ),
      ];

      final result = RadioSampler(random: Random(3)).sample(
        candidates: candidates,
        stationLanguage: 'Malayalam',
        batchSize: 20,
      );

      expect(result.rawCount, 34);
      expect(result.baseCount, 34);
      expect(result.poolSize, 24);
      expect(result.guardCaught, 10);
      expect(result.guardDropped, 10);
      expect(result.guardRelaxed, 0);
      expect(result.picks, hasLength(20));
      expect(
        result.picks.every((pick) => !pick.song.title.startsWith('Tamil')),
        isTrue,
      );
    });

    test('never relaxes into positively other-language candidates', () {
      final candidates = [
        ..._pool(0, 8),
        ..._pool(
          100,
          8,
          titlePrefix: 'Tamil Song',
          artist: (i) => 'Tamil Singer $i',
        ),
      ];

      final result = RadioSampler(random: Random(4)).sample(
        candidates: candidates,
        stationLanguage: 'Malayalam',
        batchSize: 20,
      );

      expect(result.baseCount, 16);
      expect(result.guardCaught, 8);
      expect(result.guardRelaxed, 0);
      expect(result.guardDropped, 8);
      expect(result.poolSize, 8);
      expect(result.picks, hasLength(8));
      expect(
        result.picks.where((pick) => pick.song.title.startsWith('Tamil')),
        isEmpty,
      );
    });

    test('relaxes only with no-signal candidates from the top 15 ranks', () {
      final candidates = [
        ..._pool(0, 3),
        ..._pool(
          100,
          7,
          titlePrefix: 'Tamil Song',
          artist: (i) => 'Tamil Singer $i',
        ),
        // Ranks 11-20: no Malayalam signal and no other-language signal.
        for (var i = 0; i < 10; i++)
          _song(
            200 + i,
            title: 'Unknown Track $i',
            artist: 'Unknown Artist $i',
          ),
      ];

      final result = RadioSampler(random: Random(4)).sample(
        candidates: candidates,
        stationLanguage: 'Malayalam',
        batchSize: 20,
      );

      expect(result.baseCount, 20);
      // 7 Tamil positives + 10 no-signal outside the top 5 failed strictly.
      expect(result.guardCaught, 17);
      // Five no-signal candidates (indices 10-14) are inside the top 15 and
      // are restored; the remaining five stay dropped.
      expect(result.guardRelaxed, 5);
      expect(result.guardDropped, 12);
      expect(result.poolSize, 8);
      expect(result.picks, hasLength(8));
      expect(
        result.picks.where((pick) => pick.song.title.startsWith('Tamil')),
        isEmpty,
      );
      expect(
        result.picks.where((pick) => pick.song.title.startsWith('Unknown')),
        hasLength(5),
      );
    });

    test('skips the language guard when the seed language is unknown', () {
      final candidates = _pool(
        0,
        6,
        titlePrefix: 'Plain Song',
        artist: (i) => 'Artist $i',
      );

      final result = RadioSampler(
        random: Random(5),
      ).sample(candidates: candidates, stationLanguage: null, batchSize: 20);

      expect(result.guardCaught, 0);
      expect(result.guardDropped, 0);
      expect(result.guardRelaxed, 0);
      expect(result.poolSize, 6);
      expect(result.picks, hasLength(6));
    });

    test('small pools still fill completely', () {
      final candidates = _pool(0, 5);

      final result = RadioSampler(random: Random(6)).sample(
        candidates: candidates,
        stationLanguage: 'Malayalam',
        batchSize: 20,
      );

      expect(result.poolSize, 5);
      expect(result.picks, hasLength(5));
      expect(
        result.songs.map((song) => song.id).toSet(),
        candidates.map((song) => song.id).toSet(),
      );
    });

    test('artist caps hold: max 2 per 10 and max 3 per batch', () {
      // The top ten include several songs from the same artists.
      final candidates = _pool(
        0,
        40,
        artist: (i) {
          if (i <= 2) return 'Heavy';
          if (i <= 4) return 'Duo';
          if (i <= 7) return 'Trio';
          if (i <= 9) return 'Pair';
          return 'Artist ${i % 12}';
        },
      );

      final result = RadioSampler(random: Random(7)).sample(
        candidates: candidates,
        stationLanguage: 'Malayalam',
        batchSize: 20,
      );

      expect(result.picks, hasLength(20));
      expect(result.picks.take(5).every((pick) => pick.rank < 10), isTrue);

      final batchCounts = <String, int>{};
      for (final pick in result.picks) {
        batchCounts[pick.song.artist] =
            (batchCounts[pick.song.artist] ?? 0) + 1;
      }
      expect(
        batchCounts.values.every((count) => count <= 3),
        isTrue,
        reason: 'per-batch artist counts: $batchCounts',
      );
      expect(batchCounts['Heavy'] ?? 0, lessThanOrEqualTo(3));

      for (var start = 0; start + 10 <= result.picks.length; start++) {
        final windowCounts = <String, int>{};
        for (final pick in result.picks.skip(start).take(10)) {
          windowCounts[pick.song.artist] =
              (windowCounts[pick.song.artist] ?? 0) + 1;
        }
        expect(
          windowCounts.values.every((count) => count <= 2),
          isTrue,
          reason: 'window $start artist counts: $windowCounts',
        );
      }
    });

    test(
      'down-weights history played in the last 24h without excluding it',
      () {
        final now = DateTime(2026, 12, 29, 12);
        final candidates = [
          for (var i = 0; i < 4; i++) _song(i, artist: 'Artist $i'),
        ];
        final recentPlays = {
          's0': now.subtract(const Duration(days: 1)),
          's1': now.subtract(const Duration(days: 3)),
          's2': now.subtract(const Duration(days: 40)),
        };

        final result = RadioSampler(random: Random(8), now: () => now).sample(
          candidates: candidates,
          stationLanguage: 'Malayalam',
          recentPlays: recentPlays,
          batchSize: 4,
        );

        expect(result.picks, hasLength(4));
        expect(result.recencyDownweights, ['s0']);
        final byId = {for (final pick in result.picks) pick.song.id: pick};
        expect(byId['s0']!.recencyWeight, 0.5);
        expect(byId['s1']!.recencyWeight, 1.0);
        expect(byId['s2']!.recencyWeight, 1.0);
        expect(byId['s3']!.recencyWeight, 1.0);
        expect(byId['s0']!.weight, closeTo(1.0 * 0.5, 1e-9));
        expect(byId['s1']!.weight, closeTo(1 / 1.25, 1e-9));
      },
    );

    test('down-weights songs played this session without excluding them', () {
      final now = DateTime(2026, 12, 29, 12);
      final candidates = [
        for (var i = 0; i < 4; i++) _song(i, artist: 'Artist $i'),
      ];

      final result = RadioSampler(random: Random(8), now: () => now).sample(
        candidates: candidates,
        stationLanguage: 'Malayalam',
        sessionPlayedIds: {'s2'},
        batchSize: 4,
      );

      expect(result.picks, hasLength(4));
      expect(result.recencyDownweights, ['s2']);
      final byId = {for (final pick in result.picks) pick.song.id: pick};
      expect(byId['s2']!.recencyWeight, 0.5);
      expect(byId['s0']!.recencyWeight, 1.0);
    });

    test('recency uses only a 24-hour window and a 0.5 factor', () {
      final now = DateTime(2026, 12, 29, 12);
      Map<String, DateTime> at(Duration age) => {'x': now.subtract(age)};

      expect(RadioSampler.recencyFactorFor('x', now, at(Duration.zero)), 0.5);
      expect(
        RadioSampler.recencyFactorFor('x', now, at(const Duration(hours: 24))),
        0.5,
      );
      expect(
        RadioSampler.recencyFactorFor(
          'x',
          now,
          at(const Duration(hours: 24, seconds: 1)),
        ),
        1.0,
      );
      expect(
        RadioSampler.recencyFactorFor('x', now, at(const Duration(days: 3))),
        1.0,
      );
      expect(RadioSampler.recencyFactorFor('missing', now, const {}), 1.0);
      expect(
        RadioSampler.recencyFactorFor(
          'session',
          now,
          const {},
          sessionPlayedIds: {'session'},
        ),
        0.5,
      );
    });

    test('hard-excludes queued ids and videos over twelve minutes', () {
      final candidates = [
        _song(0),
        _song(1),
        _song(2),
        _song(3, id: 'queued'),
        _song(4, duration: const Duration(minutes: 13)),
      ];

      final result = RadioSampler(random: Random(9)).sample(
        candidates: candidates,
        stationLanguage: 'Malayalam',
        excludedIds: {'queued'},
        batchSize: 20,
      );

      expect(result.rawCount, 5);
      expect(result.baseCount, 3);
      expect(result.poolSize, 3);
      expect(result.songs.map((song) => song.id).toSet(), {'s0', 's1', 's2'});
    });
  });
}
