import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:nictune/data/audio/playback_queue.dart';
import 'package:nictune/data/audio/radio_autoplay.dart';
import 'package:nictune/data/youtube/ytmusic_radio_client.dart';
import 'package:nictune/domain/models/content_language.dart';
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

RadioPageFetcher _pageFetcher(
  Future<RadioPage> Function(Song seed, String? continuation) fetch,
) {
  return (seed, {continuation}) => fetch(seed, continuation);
}

List<Song> _songs(
  int count, {
  String prefix = 'song',
  String titlePrefix = 'Song',
}) {
  return List.generate(
    count,
    (i) => _song('$prefix$i', '$titlePrefix $i', artist: 'Artist $i'),
  );
}

Future<void> _settle() async {
  await pumpEventQueue(times: 50);
}

void main() {
  group('resolveQueueStart', () {
    test('keeps context for albums and playlists', () {
      final a = _song('a', 'Song A');
      final b = _song('b', 'Song B');
      final start = resolveQueueStart(
        b,
        context: [a, b],
        index: 1,
        autoplayRelated: false,
      );

      expect(start.songs.map((song) => song.id), ['a', 'b']);
      expect(start.startIndex, 1);
    });

    test('starts alone for search/trending single-song playback', () {
      final a = _song('a', 'Song A');
      final b = _song('b', 'Song B');
      final start = resolveQueueStart(
        a,
        context: [a, b],
        index: 0,
        autoplayRelated: true,
      );

      expect(start.songs.map((song) => song.id), ['a']);
      expect(start.startIndex, 0);
    });
  });

  group('RadioAutoplay', () {
    test('picks 10 from the top 15 and differs between random runs', () async {
      final seed = _song('seed', 'Malayalam Seed', artist: 'Seed Artist');
      final radioSongs = _songs(30);

      Future<(PlaybackQueue, RadioAutoplay)> run(int randomSeed) async {
        final queue = PlaybackQueue()..setQueue([seed]);
        final autoplay = RadioAutoplay(
          queue: queue,
          fetchPage: _pageFetcher(
            (seed, continuation) async => RadioPage(songs: radioSongs),
          ),
          random: Random(randomSeed),
          loadContentLanguage: () async => ContentLanguage.malayalam,
        )..reset(enabled: true);

        autoplay.onSongStarted(seed);
        await _settle();
        return (queue, autoplay);
      }

      final (queue1, autoplay1) = await run(1);
      final (queue2, autoplay2) = await run(2);

      final record1 = autoplay1.batchRecords.single;
      final record2 = autoplay2.batchRecords.single;

      expect(record1.rawCount, 30);
      expect(record1.picks, hasLength(10));
      expect(record1.picks.every((pick) => pick.rank < 15), isTrue);
      expect(record1.picks.map((pick) => pick.song.id).toSet(), hasLength(10));
      expect(record1.picks.first.song.id, isNot(seed.id));
      expect(queue1.songs.skip(1).map((song) => song.id), [
        ...record1.picks.map((pick) => pick.song.id),
      ]);
      expect(record1.queueLengthAfterAppend, 11);

      expect(record2.picks, hasLength(10));
      expect(record2.picks.every((pick) => pick.rank < 15), isTrue);
      expect(
        record1.picks.map((pick) => pick.song.id).toList(),
        isNot(equals(record2.picks.map((pick) => pick.song.id).toList())),
      );
    });

    test('the first 3 picks always come from the top 6 of the radio', () async {
      final seed = _song('seed', 'Malayalam Seed', artist: 'Seed Artist');
      final radioSongs = _songs(30);

      for (final randomSeed in [1, 2, 3]) {
        final queue = PlaybackQueue()..setQueue([seed]);
        final autoplay = RadioAutoplay(
          queue: queue,
          fetchPage: _pageFetcher(
            (seed, continuation) async => RadioPage(songs: radioSongs),
          ),
          random: Random(randomSeed),
          loadContentLanguage: () async => ContentLanguage.malayalam,
        )..reset(enabled: true);

        autoplay.onSongStarted(seed);
        await _settle();

        final picks = autoplay.batchRecords.single.picks;
        expect(picks, hasLength(10));
        expect(picks.take(3).every((pick) => pick.rank < 6), isTrue);
      }
    });

    test(
      'drops only songs that positively show another language and keeps '
      'no-signal songs',
      () async {
        final seed = _song('seed', 'Malayalam Seed', artist: 'Seed Artist');
        final dropped = [
          _song('ta-script', 'தமிழ் பாடல்'),
          _song('te-keyword', 'Telugu Hit'),
          _song('kn-keyword', 'Kannada Song'),
          _song('hi-keyword', 'Hindi Song'),
          _song('bollywood', 'Bollywood Beat'),
          _song('kollywood', 'Kollywood Track'),
          _song('tollywood', 'Tollywood Dance'),
          _song('zee', 'Zee Music Mix', artist: 'Zee Music'),
        ];
        final kept = [
          _song('ml-script', 'മഴമേഘം', artist: 'മലയാളം Singer'),
          ..._songs(16, prefix: 'kept', titlePrefix: 'Untitled Melody'),
        ];
        final radioSongs = [...dropped, ...kept];
        final queue = PlaybackQueue()..setQueue([seed]);
        final autoplay = RadioAutoplay(
          queue: queue,
          fetchPage: _pageFetcher(
            (seed, continuation) async => RadioPage(songs: radioSongs),
          ),
          random: Random(4),
          loadContentLanguage: () async => ContentLanguage.malayalam,
        )..reset(enabled: true);

        autoplay.onSongStarted(seed);
        await _settle();

        final record = autoplay.batchRecords.single;
        expect(record.usedUnfilteredFallback, isFalse);
        expect(
          record.dropped.map((drop) => drop.song.id).toSet(),
          dropped.map((song) => song.id).toSet(),
        );
        expect(record.dropped.every((drop) => drop.reason.isNotEmpty), isTrue);

        // Filter before taking the top 15: the 17 passing songs become the
        // pool, and the first 15 of those are ranks 8..22 in YouTube order.
        expect(record.picks, hasLength(10));
        expect(
          record.picks.every((pick) => pick.rank >= 8 && pick.rank < 23),
          isTrue,
        );
        expect(
          queue.songs.any((song) => dropped.contains(song)),
          isFalse,
        );
        expect(
          queue.songs.skip(1).every((song) => kept.contains(song)),
          isTrue,
        );
      },
    );

    test(
      'uses the contentLanguage setting when the seed language is unknown',
      () async {
        final seed = _song('seed', 'Aaromale', artist: 'Unknown Uploader');
        final radioSongs = [
          _song('other', 'Malayalam Song', artist: 'Singer'),
          ..._songs(15, prefix: 'pass'),
        ];
        final queue = PlaybackQueue()..setQueue([seed]);
        final autoplay = RadioAutoplay(
          queue: queue,
          fetchPage: _pageFetcher(
            (seed, continuation) async => RadioPage(songs: radioSongs),
          ),
          random: Random(5),
          loadContentLanguage: () async => ContentLanguage.tamil,
        )..reset(enabled: true);

        autoplay.onSongStarted(seed);
        await _settle();

        final record = autoplay.batchRecords.single;
        expect(autoplay.stationLanguage, ContentLanguage.tamil);
        expect(record.usedUnfilteredFallback, isFalse);
        expect(record.dropped.map((drop) => drop.song.id), ['other']);
        expect(queue.songs.any((song) => song.id == 'other'), isFalse);
      },
    );

    test(
      'falls back to the unfiltered top 15 when fewer than 8 songs pass',
      () async {
        final seed = _song('seed', 'Malayalam Seed', artist: 'Seed Artist');
        final dropped = _songs(10, prefix: 'ta', titlePrefix: 'Tamil Song');
        final passing = _songs(5, prefix: 'pass', titlePrefix: 'No Signal');
        final radioSongs = [...dropped, ...passing];
        final queue = PlaybackQueue()..setQueue([seed]);
        final autoplay = RadioAutoplay(
          queue: queue,
          fetchPage: _pageFetcher(
            (seed, continuation) async => RadioPage(songs: radioSongs),
          ),
          random: Random(6),
          loadContentLanguage: () async => ContentLanguage.malayalam,
        )..reset(enabled: true);

        autoplay.onSongStarted(seed);
        await _settle();

        final record = autoplay.batchRecords.single;
        expect(record.usedUnfilteredFallback, isTrue);
        expect(record.picks, hasLength(10));
        expect(record.picks.every((pick) => pick.rank < 15), isTrue);
        expect(
          record.picks.any((pick) => dropped.contains(pick.song)),
          isTrue,
        );
      },
    );

    test('uses one continuation page when the first page has fewer than 8 usable songs',
        () async {
      final seed = _song('seed', 'Malayalam Seed', artist: 'Seed Artist');
      final firstPage = _songs(5, prefix: 'first');
      final nextPage = _songs(10, prefix: 'next');
      final continuationCalls = <String?>[];
      final queue = PlaybackQueue()..setQueue([seed]);
      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: _pageFetcher((seed, continuation) async {
          if (continuation == null) {
            return RadioPage(songs: firstPage, continuation: 'token-1');
          }
          continuationCalls.add(continuation);
          return RadioPage(songs: nextPage);
        }),
        random: Random(7),
        loadContentLanguage: () async => ContentLanguage.malayalam,
      )..reset(enabled: true);

      autoplay.onSongStarted(seed);
      await _settle();

      final record = autoplay.batchRecords.single;
      expect(continuationCalls, ['token-1']);
      expect(record.source, 'continuation');
      expect(record.rawCount, 15);
      expect(record.picks, hasLength(10));
    });

    test('refills only when 4 or fewer songs remain after the current one',
        () async {
      final current = _song('current', 'Malayalam Current');
      final upcoming = _songs(5, prefix: 'up');
      final radioSongs = _songs(15, prefix: 'radio');
      var fetchCalls = 0;
      final queue = PlaybackQueue()
        ..setQueue([current, ...upcoming], startIndex: 0);
      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: _pageFetcher((seed, continuation) async {
          fetchCalls++;
          return RadioPage(songs: radioSongs);
        }),
        random: Random(8),
        loadContentLanguage: () async => ContentLanguage.malayalam,
      )..reset(enabled: true);

      autoplay.onSongStarted(current);
      await _settle();
      expect(fetchCalls, 0, reason: '5 songs remain after current');

      queue.next();
      autoplay.onSongStarted(queue.currentSong!);
      await _settle();
      expect(fetchCalls, 1, reason: '4 songs remain after current');
      expect(queue.length, 16);
    });

    test('random-walk seed (b) is never chosen twice in a row', () async {
      final seed = _song('seed', 'Malayalam Seed');
      final fetchSeeds = <String>[];
      final queue = PlaybackQueue()..setQueue([seed]);
      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: _pageFetcher((seed, continuation) async {
          fetchSeeds.add(seed.id);
          final prefix = seed.id == 'seed' ? 'a' : 'b';
          return RadioPage(
            songs: _songs(
              15,
              prefix: '${prefix}_${seed.id}_',
              titlePrefix: '${prefix.toUpperCase()} Song',
            ),
          );
        }),
        random: Random(9),
        loadContentLanguage: () async => ContentLanguage.malayalam,
      )..reset(enabled: true);

      autoplay.onSongStarted(seed);
      await _settle();

      final firstAdded = queue.songs.skip(1).toList();
      expect(autoplay.batchRecords.single.seedType, 'a');

      autoplay.recordPlayed(firstAdded.first, played: const Duration(seconds: 21));
      queue.clearUpcoming();
      expect(await autoplay.ensureNext(), isTrue);
      await _settle();

      final secondRecord = autoplay.batchRecords[1];
      expect(secondRecord.seedType, 'b');
      expect(secondRecord.seed.id, firstAdded.first.id);
      expect(autoplay.lastSeedType, 'b');

      // Even though a played radio song is still eligible as a b seed, the
      // next refill must use the original seed (a) instead.
      queue.clearUpcoming();
      expect(await autoplay.ensureNext(), isTrue);
      await _settle();
      expect(autoplay.batchRecords[2].seedType, 'a');
      expect(autoplay.batchRecords[2].seed.id, seed.id);
      expect(autoplay.lastSeedType, 'a');
      expect(fetchSeeds.take(3), [seed.id, firstAdded.first.id, seed.id]);
    });

    test('random-walk seed (b) is not used as a retry right after (b)',
        () async {
      final seed = _song('seed', 'Malayalam Seed');
      final queue = PlaybackQueue()..setQueue([seed]);
      var originalCalls = 0;
      final fetchedSeeds = <String>[];
      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: _pageFetcher((seed, continuation) async {
          fetchedSeeds.add(seed.id);
          if (seed.id == 'seed') {
            originalCalls++;
            if (originalCalls > 1) return const RadioPage();
          }
          return RadioPage(
            songs: _songs(15, prefix: '${seed.id}-'),
          );
        }),
        fetchFallback:
            (seed, {excludeIds = const {}, avoidGroupKeys = const {}}) async {
              return _songs(15, prefix: 'fallback');
            },
        random: Random(15),
        loadContentLanguage: () async => ContentLanguage.malayalam,
      )..reset(enabled: true);

      autoplay.onSongStarted(seed);
      await _settle();
      final drift = queue.songs[1];
      autoplay.recordPlayed(drift, played: const Duration(seconds: 21));

      queue.clearUpcoming();
      expect(await autoplay.ensureNext(), isTrue);
      await _settle();
      expect(autoplay.batchRecords[1].seedType, 'b');
      expect(autoplay.batchRecords[1].seed.id, drift.id);

      // Original seed (a) returns nothing. Seed (b) must not be retried
      // because the previous batch already used (b); fallback takes over.
      queue.clearUpcoming();
      expect(await autoplay.ensureNext(), isTrue);
      await _settle();
      expect(autoplay.batchRecords[2].seedType, 'a');
      expect(autoplay.batchRecords[2].source, 'fallback');
      expect(fetchedSeeds.where((id) => id == drift.id), hasLength(1));
    });

    test(
      'empty refill retries the other seed type before using fallback',
      () async {
        final seed = _song('seed', 'Malayalam Seed');
        final radioSongs = _songs(15, prefix: 'fresh');
        final fallbackCalls = <String>[];
        final fetchSeeds = <String>[];
        final queue = PlaybackQueue()..setQueue([seed]);
        final autoplay = RadioAutoplay(
          queue: queue,
          fetchPage: _pageFetcher((seed, continuation) async {
            fetchSeeds.add(seed.id);
            if (seed.id == 'seed') {
              return RadioPage(songs: radioSongs);
            }
            return const RadioPage();
          }),
          fetchFallback:
              (seed, {excludeIds = const {}, avoidGroupKeys = const {}}) async {
                fallbackCalls.add(seed.id);
                return _songs(15, prefix: 'fallback');
              },
          random: Random(10),
          loadContentLanguage: () async => ContentLanguage.malayalam,
        )..reset(enabled: true);

        autoplay.onSongStarted(seed);
        await _settle();
        final drift = queue.songs[1];
        autoplay.recordPlayed(drift, played: const Duration(seconds: 25));

        queue.clearUpcoming();
        expect(await autoplay.ensureNext(), isTrue);
        await _settle();

        // Preferred b seed returned nothing, so the original seed (a) succeeds.
        expect(
          fetchSeeds.skip(1).toList(),
          [drift.id, seed.id],
        );
        expect(fallbackCalls, isEmpty);
        expect(autoplay.batchRecords[1].seedType, 'a');
        expect(autoplay.batchRecords[1].seed.id, seed.id);
        final addedIds = queue.songs.skip(1).map((song) => song.id).toList();
        expect(addedIds, hasLength(10));
        expect(
          radioSongs.map((song) => song.id).toSet().containsAll(addedIds),
          isTrue,
        );
      },
    );

    test(
      'empty refill after both seeds falls back to the legacy radio chain',
      () async {
        final seed = _song('seed', 'Malayalam Seed');
        final fallbackSongs = _songs(15, prefix: 'legacy');
        final fetchSeeds = <String>[];
        final fallbackCalls = <String>[];
        final queue = PlaybackQueue()..setQueue([seed]);
        final autoplay = RadioAutoplay(
          queue: queue,
          fetchPage: _pageFetcher((seed, continuation) async {
            fetchSeeds.add(seed.id);
            return const RadioPage();
          }),
          fetchFallback:
              (seed, {excludeIds = const {}, avoidGroupKeys = const {}}) async {
                fallbackCalls.add(seed.id);
                return fallbackSongs;
              },
          random: Random(11),
          loadContentLanguage: () async => ContentLanguage.malayalam,
        )..reset(enabled: true);

        autoplay.onSongStarted(seed);
        await _settle();

        expect(fetchSeeds, ['seed']);
        expect(fallbackCalls, ['seed']);
        final record = autoplay.batchRecords.single;
        expect(record.source, 'fallback');
        expect(record.picks, hasLength(10));
        expect(queue.length, 11);
      },
    );

    test(
      'clear queue refill uses the current song as the new original seed',
      () async {
        final oldSeed = _song('old-seed', 'Malayalam Old Seed');
        final current = _song('current', 'Malayalam Current');
        final fetchedSeeds = <String>[];
        final queue = PlaybackQueue()
          ..setQueue([oldSeed, current], startIndex: 0);
        final autoplay = RadioAutoplay(
          queue: queue,
          fetchPage: _pageFetcher((seed, continuation) async {
            fetchedSeeds.add(seed.id);
            return RadioPage(
              songs: _songs(
                15,
                prefix: '${seed.id}-',
                titlePrefix: 'No Signal',
              ),
            );
          }),
          random: Random(12),
          loadContentLanguage: () async => ContentLanguage.malayalam,
        )..reset(enabled: true);

        autoplay.onSongStarted(oldSeed);
        await _settle();
        expect(autoplay.batchRecords.first.seed.id, oldSeed.id);

        // Advance to the new current song, then clear everything after it.
        queue.jumpTo(1);
        queue.clearUpcoming();
        expect(queue.songs.map((song) => song.id), [oldSeed.id, current.id]);
        expect(await autoplay.refillFromSeed(current), isTrue);
        await _settle();

        final record = autoplay.batchRecords.last;
        expect(record.seed.id, current.id);
        expect(record.seedType, 'a');
        expect(queue.songs.first.id, oldSeed.id);
        expect(queue.songs[1].id, current.id);
        expect(queue.length, 12);
      },
    );

    test(
      'removes only seed, queued, played and long videos while keeping '
      'library songs',
      () async {
        final seed = _song('seed', 'Malayalam Seed');
        final queued = _song('queued', 'Queued Song');
        final played = _song('played', 'Played Song');
        final liked = _song('liked', 'Malayalam Liked');
        final playlist = _song('playlist', 'Playlist Song');
        final history = _song('history', 'No Signal History');
        final mix = _song('mix', 'Party Mix');
        final long = _song(
          'long',
          'Long DJ Set',
          duration: const Duration(minutes: 13),
        );
        final radioSongs = [
          seed,
          queued,
          played,
          liked,
          playlist,
          history,
          mix,
          long,
        ];
        final queue = PlaybackQueue()..setQueue([seed, queued], startIndex: 0);
        final autoplay = RadioAutoplay(
          queue: queue,
          fetchPage: _pageFetcher(
            (seed, continuation) async => RadioPage(songs: radioSongs),
          ),
          random: Random(13),
          loadContentLanguage: () async => ContentLanguage.malayalam,
        )..reset(enabled: true);
        autoplay.markPlayed(played);

        autoplay.onSongStarted(seed);
        await _settle();

        final ids = queue.songs.map((song) => song.id).toList();
        expect(
          ids,
          unorderedEquals([
            'seed',
            'queued',
            'liked',
            'playlist',
            'history',
            'mix',
          ]),
        );
      },
    );

    test('each radio call is bounded by requestTimeout', () async {
      final seed = _song('seed', 'Malayalam Seed');
      final queue = PlaybackQueue()..setQueue([seed]);
      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: _pageFetcher((seed, continuation) {
          return Completer<RadioPage>().future;
        }),
        random: Random(14),
        requestTimeout: const Duration(milliseconds: 20),
        loadContentLanguage: () async => ContentLanguage.malayalam,
      )..reset(enabled: true);

      expect(await autoplay.ensureNext(), isFalse);
    });
  });
}
