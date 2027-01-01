import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:nictune/data/audio/playback_queue.dart';
import 'package:nictune/data/audio/radio_autoplay.dart';
import 'package:nictune/data/storage/channel_language_learner.dart';
import 'package:nictune/data/youtube/ytmusic_radio_client.dart';
import 'package:nictune/domain/models/content_language.dart';
import 'package:nictune/domain/models/song.dart';
import 'package:nictune/domain/models/video_metadata.dart';

Song _song(
  String id,
  String title, {
  String artist = 'Artist',
  Duration duration = const Duration(minutes: 3),
  List<String> tags = const [],
  String description = '',
}) {
  return Song(
    id: id,
    title: title,
    artist: artist,
    thumbnailUrl: '',
    duration: duration,
    tags: tags,
    description: description,
  );
}

final _seed = _song('seed', 'Veera');
final _malayalamSeed = _song('seed', 'Malayalam Veera');
final _next = _song('next', 'Raga of Revenge');
final _other = _song('other', 'Levitating');

/// Malayalam-tagged songs with varied artists and [prefix]-scoped ids.
List<Song> _malayalamSongs(
  int start,
  int count, {
  String prefix = 'c',
  String artistPrefix = 'Artist',
}) {
  return [
    for (var i = 0; i < count; i++)
      Song(
        id: '$prefix${start + i}',
        title: 'Malayalam Song ${start + i}',
        artist: '$artistPrefix ${(start + i) % 15}',
        thumbnailUrl: '',
        duration: const Duration(minutes: 3),
      ),
  ];
}

RadioPageFetcher _pageFetcher(
  Future<RadioPage> Function(Song seed, String? continuation) fetch,
) {
  return (seed, {continuation}) => fetch(seed, continuation);
}

Future<void> _settle() => pumpEventQueue(times: 50);

Future<List<Song>> _emptyFallback(
  Song seed, {
  Set<String> excludeIds = const {},
  Set<String> avoidGroupKeys = const {},
}) async {
  return const [];
}

void main() {
  group('resolveQueueStart', () {
    test('autoplay starts from only the tapped song', () {
      final start = resolveQueueStart(
        _seed,
        context: [_seed, _next, _other],
        index: 0,
        autoplayRelated: true,
      );

      expect(start.songs, [_seed]);
      expect(start.startIndex, 0);
    });

    test('a real list context still queues the whole list', () {
      final start = resolveQueueStart(
        _next,
        context: [_seed, _next, _other],
        index: 1,
        autoplayRelated: false,
      );

      expect(start.songs, [_seed, _next, _other]);
      expect(start.startIndex, 1);
    });
  });

  group('RadioAutoplay', () {
    test(
      'appends the first radio page in the background without blocking',
      () async {
        final queue = PlaybackQueue()..setQueue([_seed]);
        final completer = Completer<RadioPage>();
        final autoplay = RadioAutoplay(
          queue: queue,
          fetchPage: _pageFetcher((seed, continuation) => completer.future),
        )..reset(enabled: true);

        autoplay.onSongStarted(_seed);

        // onSongStarted returned while the fetch is still pending.
        expect(queue.songs, [_seed]);

        completer.complete(RadioPage(songs: [_next, _other]));
        await pumpEventQueue();

        expect(queue.songs, hasLength(3));
        expect(queue.songs.first, _seed);
        expect(queue.songs.map((song) => song.id).toSet(), {
          'seed',
          'next',
          'other',
        });
      },
    );

    test('removes the seed and songs already queued or played', () async {
      final queue = PlaybackQueue()..setQueue([_seed]);
      final played = _song('played', 'Already Played');
      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: _pageFetcher(
          (seed, continuation) async =>
              RadioPage(songs: [_seed, played, _next, _next, _other]),
        ),
      )..reset(enabled: true);

      autoplay.markPlayed(played);
      autoplay.onSongStarted(_seed);
      await pumpEventQueue();

      expect(queue.songs.map((song) => song.id).toSet(), {
        'seed',
        'next',
        'other',
      });
      expect(queue.songs, hasLength(3));
    });

    test('drops videos over twelve minutes', () async {
      final queue = PlaybackQueue()..setQueue([_seed]);
      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: _pageFetcher(
          (seed, continuation) async => RadioPage(
            songs: [
              _other,
              _song(
                'long',
                'Long DJ Set',
                duration: const Duration(minutes: 13),
              ),
              _next,
            ],
          ),
        ),
      )..reset(enabled: true);

      autoplay.onSongStarted(_seed);
      await pumpEventQueue();

      expect(queue.songs.map((song) => song.id).toSet(), {
        'seed',
        'next',
        'other',
      });
      expect(queue.songs.any((song) => song.id == 'long'), isFalse);
    });

    test(
      'merges the first page and two continuation pages, deduped by id',
      () async {
        final queue = PlaybackQueue()..setQueue([_seed]);
        final songA = _song('a', 'Song A', artist: 'Artist A');
        final songB = _song('b', 'Song B', artist: 'Artist B');
        final songC = _song('c', 'Song C', artist: 'Artist C');
        final continuations = <String?>[];
        final autoplay = RadioAutoplay(
          queue: queue,
          fetchPage: _pageFetcher((seed, continuation) async {
            continuations.add(continuation);
            if (continuation == null) {
              return RadioPage(songs: [songA], continuation: 'TOKEN1');
            }
            if (continuation == 'TOKEN1') {
              return RadioPage(songs: [songA, songB], continuation: 'TOKEN2');
            }
            return RadioPage(songs: [songB, songC], continuation: 'TOKEN3');
          }),
        )..reset(enabled: true);

        autoplay.onSongStarted(_seed);
        await _settle();

        expect(continuations, [null, 'TOKEN1', 'TOKEN2']);
        expect(queue.songs.map((song) => song.id).toSet(), {
          'seed',
          'a',
          'b',
          'c',
        });
        expect(queue.songs, hasLength(4));
      },
    );

    test('ensureNext awaits the in-flight next fetch and runs the guard',
        () async {
      final queue = PlaybackQueue()..setQueue([_malayalamSeed]);
      final completer = Completer<RadioPage>();
      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: _pageFetcher((seed, continuation) => completer.future),
      )..reset(enabled: true);

      autoplay.onSongStarted(_malayalamSeed);
      expect(queue.songs, [_malayalamSeed]);

      final next = autoplay.ensureNext();
      completer.complete(
        RadioPage(
          songs: [
            _song('ta-inflight', 'Tamil Song Inflight'),
            _song('ml-inflight', 'Malayalam Song Inflight'),
          ],
        ),
      );

      expect(await next, isTrue);
      expect(queue.songs.map((song) => song.id).toList(), [
        'seed',
        'ml-inflight',
      ]);
      expect(autoplay.appendRecords.single.guardApplied, isTrue);
      expect(autoplay.appendRecords.single.paths, ['first-page']);
    });

    test('falls back to the heuristic radio when InnerTube fails', () async {
      final queue = PlaybackQueue()..setQueue([_seed]);
      var fallbackUsed = false;
      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: _pageFetcher((seed, continuation) async {
          throw Exception('HTTP 500');
        }),
        fetchFallback:
            (seed, {excludeIds = const {}, avoidGroupKeys = const {}}) async {
              fallbackUsed = true;
              return [_other];
            },
      )..reset(enabled: true);

      autoplay.onSongStarted(_seed);
      await pumpEventQueue();

      expect(fallbackUsed, isTrue);
      expect(queue.songs.map((song) => song.id).toList(), ['seed', 'other']);
    });

    test('falls back when InnerTube returns no usable songs', () async {
      final queue = PlaybackQueue()..setQueue([_seed]);
      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: _pageFetcher(
          (seed, continuation) async => const RadioPage(songs: []),
        ),
        fetchFallback:
            (seed, {excludeIds = const {}, avoidGroupKeys = const {}}) async =>
                [_next],
      )..reset(enabled: true);

      autoplay.onSongStarted(_seed);
      await pumpEventQueue();

      expect(queue.songs.map((song) => song.id).toList(), ['seed', 'next']);
    });

    test('returns false without clearing when every source is empty', () async {
      final queue = PlaybackQueue()..setQueue([_seed]);
      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: _pageFetcher(
          (seed, continuation) async => const RadioPage(songs: []),
        ),
        fetchFallback: _emptyFallback,
      )..reset(enabled: true);

      expect(await autoplay.ensureNext(), isFalse);
      expect(queue.currentSong, _seed);
      expect(queue.songs, [_seed]);
    });

    test('reset drops the continuation and in-flight work', () async {
      final queue = PlaybackQueue()..setQueue([_seed]);
      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: _pageFetcher(
          (seed, continuation) async =>
              RadioPage(songs: [_next], continuation: 'TOKEN'),
        ),
      )..reset(enabled: true);

      autoplay.onSongStarted(_seed);
      await _settle();
      expect(autoplay.continuation, 'TOKEN');

      autoplay.reset(enabled: false);
      expect(autoplay.continuation, isNull);
      expect(autoplay.enabled, isFalse);
    });

    test('small pools still fill every available pick', () async {
      final queue = PlaybackQueue()..setQueue([_seed]);
      final songs = _malayalamSongs(0, 3);
      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: _pageFetcher(
          (seed, continuation) async => RadioPage(songs: songs),
        ),
      )..reset(enabled: true);

      autoplay.onSongStarted(_seed);
      await pumpEventQueue();

      expect(queue.songs.map((song) => song.id).toSet(), {
        'seed',
        ...songs.map((song) => song.id),
      });
    });

    test('two runs on the same seed differ but stay in the top 40 with the '
        'first 5 picks from the top 10', () async {
      Future<RadioPage> fetch(Song seed, String? continuation) async {
        if (continuation == null) {
          return RadioPage(songs: _malayalamSongs(0, 15), continuation: 'P2');
        }
        if (continuation == 'P2') {
          return RadioPage(songs: _malayalamSongs(15, 15), continuation: 'P3');
        }
        return RadioPage(songs: _malayalamSongs(30, 15));
      }

      Future<List<Song>> run(int randomSeed) async {
        final queue = PlaybackQueue()..setQueue([_malayalamSeed]);
        final autoplay = RadioAutoplay(
          queue: queue,
          fetchPage: _pageFetcher((seed, cont) => fetch(seed, cont)),
          random: Random(randomSeed),
        )..reset(enabled: true);
        autoplay.onSongStarted(_malayalamSeed);
        await _settle();
        return queue.songs.skip(1).toList();
      }

      final first = await run(1);
      final second = await run(2);

      expect(first, hasLength(20));
      expect(second, hasLength(20));
      expect(
        first.map((song) => song.id).toList(),
        isNot(second.map((song) => song.id).toList()),
      );
      for (final picks in [first, second]) {
        final ranks = [
          for (final song in picks) int.parse(song.id.substring(1)),
        ];
        expect(ranks.every((rank) => rank < 40), isTrue);
        expect(ranks.take(5).every((rank) => rank < 10), isTrue);
        expect(ranks.where((rank) => rank >= 24).length, lessThanOrEqualTo(2));
      }
    });

    test(
      'drops wrong-language candidates when enough similar ones remain',
      () async {
        final queue = PlaybackQueue()..setQueue([_malayalamSeed]);
        final autoplay = RadioAutoplay(
          queue: queue,
          fetchPage: _pageFetcher(
            (seed, continuation) async => RadioPage(
              songs: [
                ..._malayalamSongs(0, 30),
                for (var i = 0; i < 10; i++)
                  _song('tamil$i', 'Tamil Song $i', artist: 'Tamil Singer $i'),
              ],
            ),
          ),
          random: Random(3),
        )..reset(enabled: true);

        autoplay.onSongStarted(_malayalamSeed);
        await _settle();

        final picks = queue.songs.skip(1).toList();
        expect(picks, hasLength(20));
        expect(picks.any((song) => song.title.startsWith('Tamil')), isFalse);
      },
    );

    test(
      'keeps radio songs that also exist in the library, removing only queued '
      'and played songs',
      () async {
        final queued = _song(
          'queued',
          'Malayalam Queued',
          artist: 'Queued Artist',
        );
        final upcoming = _song(
          'upcoming',
          'Malayalam Upcoming',
          artist: 'Upcoming Artist',
        );
        final played = _song(
          'played',
          'Malayalam Played',
          artist: 'Played Artist',
        );
        final likedSong = _song(
          'liked',
          'Malayalam Liked',
          artist: 'Liked Artist',
        );
        final playlistSong = _song(
          'playlist',
          'Malayalam Playlist',
          artist: 'Playlist Artist',
        );
        final queue = PlaybackQueue()
          ..setQueue([_malayalamSeed, queued, upcoming]);
        final autoplay = RadioAutoplay(
          queue: queue,
          batchSize: 10,
          fetchPage: _pageFetcher(
            (seed, continuation) async => RadioPage(
              songs: [
                _malayalamSeed,
                queued,
                upcoming,
                played,
                likedSong,
                playlistSong,
                ..._malayalamSongs(0, 6),
              ],
            ),
          ),
        )..reset(enabled: true);

        autoplay.markPlayed(played);
        autoplay.onSongStarted(_malayalamSeed);
        await _settle();

        final ids = queue.songs.map((song) => song.id).toList();
        expect(ids.where((id) => id == 'queued'), hasLength(1));
        expect(ids.where((id) => id == 'upcoming'), hasLength(1));
        expect(ids, isNot(contains('played')));
        expect(ids, containsAll(['liked', 'playlist']));
        expect(ids, contains('seed'));
      },
    );

    test(
      'fallback receives only queued and session-played exclusions and keeps '
      'library songs',
      () async {
        final queued = _song(
          'queued',
          'Malayalam Queued',
          artist: 'Queued Artist',
        );
        final upcoming = _song(
          'upcoming',
          'Malayalam Upcoming',
          artist: 'Upcoming Artist',
        );
        final librarySong = _song(
          'library',
          'Malayalam Library',
          artist: 'Library Artist',
        );
        final queue = PlaybackQueue()
          ..setQueue([_malayalamSeed, queued, upcoming]);
        Set<String>? fallbackExclusions;
        final autoplay = RadioAutoplay(
          queue: queue,
          fetchPage: _pageFetcher(
            (seed, continuation) async => const RadioPage(songs: []),
          ),
          fetchFallback:
              (seed, {excludeIds = const {}, avoidGroupKeys = const {}}) async {
                fallbackExclusions = excludeIds;
                return [librarySong];
              },
        )..reset(enabled: true);

        autoplay.onSongStarted(_malayalamSeed);
        await _settle();

        expect(fallbackExclusions, {'seed', 'queued', 'upcoming'});
        expect(queue.songs.map((song) => song.id), [
          'seed',
          'queued',
          'upcoming',
          'library',
        ]);
      },
    );

    test('strict guard drops other-language scripts, keywords and channels for '
        'a Malayalam seed', () async {
      final queue = PlaybackQueue()..setQueue([_malayalamSeed]);
      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: _pageFetcher(
          (seed, continuation) async => RadioPage(
            songs: [
              ..._malayalamSongs(0, 12),
              _song('tamil-script', 'தமிழ் பாடல்'),
              _song('hindi-script', 'हिंदी गाना'),
              _song('tamil-keyword', 'Tamil Hit Song'),
              _song('hindi-keyword', 'Bollywood Song'),
              _song('tseries', 'Some Song', artist: 'T-Series'),
              _song('zeemusic', 'Some Song', artist: 'Zee Music Company'),
            ],
          ),
        ),
      )..reset(enabled: true);

      autoplay.onSongStarted(_malayalamSeed);
      await _settle();

      final added = queue.songs.skip(1).toList();
      expect(added, hasLength(12));
      expect(added.every((song) => song.title.startsWith('Malayalam')), isTrue);
    });

    test('relaxes up to 10 picks with plain no-signal candidates from the '
        'top 15 and drops the rest', () async {
      final queue = PlaybackQueue()..setQueue([_malayalamSeed]);
      final songs = [
        for (var i = 0; i < 16; i++)
          _song('latin$i', 'Raga of Revenge $i', artist: 'Indie Singer $i'),
      ];
      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: _pageFetcher(
          (seed, continuation) async => RadioPage(songs: songs),
        ),
      )..reset(enabled: true);

      autoplay.onSongStarted(_malayalamSeed);
      await _settle();

      expect(
        queue.songs.skip(1).map((song) => song.id),
        unorderedEquals([for (var i = 0; i < 10; i++) 'latin$i']),
      );
    });

    test('skip and full-play feedback adjust artist weight with a cap', () {
      final autoplay = RadioAutoplay(
        queue: PlaybackQueue(),
        fetchPage: _pageFetcher(
          (seed, continuation) async => const RadioPage(),
        ),
      )..reset(enabled: true);
      final artistSong = _song('a', 'Song A', artist: 'Artist A');
      final secondSong = _song('b', 'Song B', artist: 'Artist A');

      autoplay.recordSkip(artistSong, played: const Duration(seconds: 5));
      expect(autoplay.artistWeight('Artist A'), closeTo(0.5, 1e-9));

      // Skips at or after 20 seconds are neutral.
      autoplay.recordSkip(secondSong, played: const Duration(seconds: 20));
      autoplay.recordSkip(secondSong, played: const Duration(seconds: 30));
      expect(autoplay.artistWeight('Artist A'), closeTo(0.5, 1e-9));

      for (var i = 0; i < 10; i++) {
        autoplay.recordFullPlay(artistSong);
      }
      expect(autoplay.artistWeight('Artist A'), closeTo(1.6, 1e-9));
    });

    test(
      'bounded drift alternates (a) and (b) and never chains two (b) reseeds',
      () async {
        final queue = PlaybackQueue()..setQueue([_malayalamSeed]);
        final firstPageSeeds = <String>[];
        var requestCount = 0;

        Future<RadioPage> fakeFetch(Song seed, {String? continuation}) async {
          if (continuation == null) firstPageSeeds.add(seed.id);
          requestCount++;
          final base = requestCount * 100;
          final prefix = 'r$requestCount-';
          if (continuation == null) {
            return RadioPage(
              songs: _malayalamSongs(base, 15, prefix: prefix),
              continuation: 'P2',
            );
          }
          if (continuation == 'P2') {
            return RadioPage(
              songs: _malayalamSongs(base + 15, 15, prefix: prefix),
              continuation: 'P3',
            );
          }
          return RadioPage(
            songs: _malayalamSongs(base + 30, 15, prefix: prefix),
          );
        }

        final autoplay = RadioAutoplay(
          queue: queue,
          fetchPage: (seed, {continuation}) =>
              fakeFetch(seed, continuation: continuation),
          random: Random(7),
          batchSize: 6,
        )..reset(enabled: true);

        autoplay.onSongStarted(_malayalamSeed);
        await _settle();
        expect(queue.songs, hasLength(7));

        final types = <String>[autoplay.lastReseedType!];
        var steps = 0;
        while (types.length < 6 && steps < 80) {
          steps++;
          final current = queue.currentSong!;
          autoplay.recordFullPlay(current);
          final next = queue.next();
          expect(next, isNotNull);
          final lengthBefore = queue.length;
          autoplay.onSongStarted(next!);
          await _settle();
          if (queue.length > lengthBefore) {
            types.add(autoplay.lastReseedType!);
          }
        }

        expect(types, ['a', 'b', 'a', 'b', 'a', 'b']);
        expect(firstPageSeeds.first, _malayalamSeed.id);
        expect(
          firstPageSeeds.where((id) => id != _malayalamSeed.id).length,
          greaterThanOrEqualTo(2),
        );
        for (var i = 1; i < firstPageSeeds.length; i++) {
          expect(
            firstPageSeeds[i - 1] == _malayalamSeed.id ||
                firstPageSeeds[i] == _malayalamSeed.id,
            isTrue,
            reason: 'two drift seeds back to back: $firstPageSeeds',
          );
        }
      },
    );

    test('discards a drift batch that mostly fails the similarity guard and '
        'falls back to the original seed', () async {
      final queue = PlaybackQueue()..setQueue([_malayalamSeed]);
      final firstPageSeeds = <String>[];
      var requestCount = 0;

      Future<RadioPage> fakeFetch(Song seed, {String? continuation}) async {
        if (continuation != null) return const RadioPage();
        firstPageSeeds.add(seed.id);
        requestCount++;
        final base = requestCount * 100;
        if (seed.id == _malayalamSeed.id) {
          return RadioPage(
            songs: _malayalamSongs(base, 30, prefix: 'ml$requestCount-'),
          );
        }
        // A drift seed whose candidates are mostly another language.
        return RadioPage(
          songs: [
            for (var i = 0; i < 8; i++)
              _song(
                'ta$requestCount-$i',
                'Tamil Song $base $i',
                artist: 'Tamil Singer $i',
              ),
            for (var i = 0; i < 2; i++)
              _song(
                'ml$requestCount-x$i',
                'Malayalam Song $base $i',
                artist: 'Other Artist $i',
              ),
          ],
        );
      }

      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: (seed, {continuation}) =>
            fakeFetch(seed, continuation: continuation),
        random: Random(11),
        batchSize: 6,
      )..reset(enabled: true);

      autoplay.onSongStarted(_malayalamSeed);
      await _settle();
      expect(autoplay.lastReseedType, 'a');
      expect(firstPageSeeds, [_malayalamSeed.id]);

      for (var step = 0; step < 2; step++) {
        final current = queue.currentSong!;
        autoplay.recordFullPlay(current);
        final next = queue.next();
        expect(next, isNotNull);
        autoplay.onSongStarted(next!);
        await _settle();
      }

      expect(autoplay.lastReseedType, 'a');
      expect(firstPageSeeds, hasLength(3));
      expect(firstPageSeeds[0], _malayalamSeed.id);
      expect(firstPageSeeds[1], isNot(_malayalamSeed.id));
      expect(firstPageSeeds[2], _malayalamSeed.id);
      expect(
        queue.songs.every((song) => song.title.startsWith('Malayalam')),
        isTrue,
      );
    });

    test('discards a drift batch when more than 40% fail the guard', () async {
      final queue = PlaybackQueue()..setQueue([_malayalamSeed]);
      final firstPageSeeds = <String>[];
      var requestCount = 0;

      Future<RadioPage> fakeFetch(Song seed, {String? continuation}) async {
        if (continuation != null) return const RadioPage();
        firstPageSeeds.add(seed.id);
        requestCount++;
        final base = requestCount * 100;
        if (seed.id == _malayalamSeed.id) {
          return RadioPage(
            songs: _malayalamSongs(base, 30, prefix: 'ml$requestCount-'),
          );
        }
        // 11 Malayalam + 9 Tamil = 45% strict guard failures (> 40%).
        return RadioPage(
          songs: [
            ..._malayalamSongs(base, 11, prefix: 'mlD$requestCount-'),
            for (var i = 0; i < 9; i++)
              _song(
                'taD$requestCount-$i',
                'Tamil Song $base $i',
                artist: 'Tamil Singer $i',
              ),
          ],
        );
      }

      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: (seed, {continuation}) =>
            fakeFetch(seed, continuation: continuation),
        random: Random(13),
        batchSize: 6,
      )..reset(enabled: true);

      autoplay.onSongStarted(_malayalamSeed);
      await _settle();
      expect(autoplay.lastReseedType, 'a');

      for (var step = 0; step < 2; step++) {
        final current = queue.currentSong!;
        autoplay.recordFullPlay(current);
        final next = queue.next();
        expect(next, isNotNull);
        autoplay.onSongStarted(next!);
        await _settle();
      }

      expect(autoplay.lastReseedType, 'a');
      expect(firstPageSeeds, hasLength(3));
      expect(firstPageSeeds[0], _malayalamSeed.id);
      expect(firstPageSeeds[1], isNot(_malayalamSeed.id));
      expect(firstPageSeeds[2], _malayalamSeed.id);
      expect(
        queue.songs.every((song) => song.title.startsWith('Malayalam')),
        isTrue,
      );
      expect(
        queue.songs.any((song) => song.title.startsWith('Tamil')),
        isFalse,
      );
    });

    test('Latin-script seed with unknown channel gets language by batch vote',
        () async {
      final seed = _song('seed', 'Aaromale', artist: 'Unknown Uploader');
      final queue = PlaybackQueue()..setQueue([seed]);
      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: _pageFetcher(
          (seed, continuation) async => RadioPage(
            songs: [
              _song('ml1', 'Malayalam Song 1'),
              _song('ml2', 'Mollywood Hit 2'),
              _song('ta1', 'Tamil Song 1'),
            ],
          ),
        ),
      )..reset(enabled: true);

      autoplay.onSongStarted(seed);
      await _settle();

      expect(autoplay.stationLanguage, ContentLanguage.malayalam);
      expect(autoplay.stationLanguageStep, 'batch-vote');
      expect(
        queue.songs.skip(1).map((song) => song.id),
        unorderedEquals(['ml1', 'ml2']),
      );
      expect(
        autoplay.appendRecords.single.language,
        ContentLanguage.malayalam,
      );
    });

    test('unknown seed language falls back to contentLanguage setting',
        () async {
      final seed = _song('seed', 'Aaromale', artist: 'Unknown Uploader');
      final queue = PlaybackQueue()..setQueue([seed]);
      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: _pageFetcher(
          (seed, continuation) async => RadioPage(
            songs: [
              _song('en1', 'Aaromale'),
              _song('en2', 'Raga of Revenge'),
            ],
          ),
        ),
        loadContentLanguage: () async => ContentLanguage.tamil,
      )..reset(enabled: true);

      autoplay.onSongStarted(seed);
      await _settle();

      expect(autoplay.stationLanguage, ContentLanguage.tamil);
      expect(autoplay.stationLanguageStep, 'settings-default');
    });

    test('unknown seed language defaults to Malayalam without a setting',
        () async {
      final seed = _song('seed', 'Aaromale', artist: 'Unknown Uploader');
      final queue = PlaybackQueue()..setQueue([seed]);
      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: _pageFetcher(
          (seed, continuation) async => RadioPage(
            songs: [_song('en1', 'Aaromale')],
          ),
        ),
      )..reset(enabled: true);

      autoplay.onSongStarted(seed);
      await _settle();

      expect(autoplay.stationLanguage, ContentLanguage.malayalam);
      expect(autoplay.stationLanguageStep, 'settings-default');
    });

    test('learned Tamil channel drops an English-titled song in autoplay',
        () async {
      final learner = ChannelLanguageLearner.inMemory();
      for (var i = 0; i < 3; i++) {
        learner.observe(
          _song('seed$i', 'தமிழ் பாடல்', artist: 'Indie Label'),
        );
      }
      final queue = PlaybackQueue()..setQueue([_malayalamSeed]);
      final autoplay = RadioAutoplay(
        queue: queue,
        channelLearner: learner,
        fetchPage: _pageFetcher(
          (seed, continuation) async => RadioPage(
            songs: [
              ..._malayalamSongs(0, 10),
              _song('ta-en', 'Aaromale', artist: 'Indie Label'),
            ],
          ),
        ),
      )..reset(enabled: true);

      autoplay.onSongStarted(_malayalamSeed);
      await _settle();

      final added = queue.songs.skip(1).toList();
      expect(added, hasLength(10));
      expect(added.any((song) => song.id == 'ta-en'), isFalse);
      expect(added.every((song) => song.title.startsWith('Malayalam')), isTrue);
    });

    test('continuation path runs the guard and records continuation path',
        () async {
      final queue = PlaybackQueue()..setQueue([_malayalamSeed]);
      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: _pageFetcher((seed, continuation) async {
          if (continuation == null) {
            return RadioPage(
              songs: [_song('ml-first', 'Malayalam First')],
              continuation: 'NEXT',
            );
          }
          return RadioPage(
            songs: [
              _song('ta-cont', 'Tamil Song Continuation'),
              _song('ml-cont', 'Malayalam Continuation'),
            ],
          );
        }),
      )..reset(enabled: true);

      autoplay.onSongStarted(_malayalamSeed);
      await _settle();

      expect(
        queue.songs.skip(1).map((song) => song.id),
        unorderedEquals(['ml-first', 'ml-cont']),
      );
      expect(
        autoplay.appendRecords.single.paths,
        containsAll(['first-page', 'continuation']),
      );
    });

    test('fallback path runs the guard before append', () async {
      final queue = PlaybackQueue()..setQueue([_malayalamSeed]);
      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: _pageFetcher(
          (seed, continuation) async => const RadioPage(),
        ),
        fetchFallback:
            (seed, {excludeIds = const {}, avoidGroupKeys = const {}}) async =>
                [
                  _song('ta-fallback', 'Tamil Song Fallback'),
                  _song('ml-fallback-1', 'Malayalam Fallback One'),
                  _song('ml-fallback-2', 'Malayalam Fallback Two'),
                ],
      )..reset(enabled: true);

      autoplay.onSongStarted(_malayalamSeed);
      await _settle();

      expect(
        queue.songs.skip(1).map((song) => song.id),
        unorderedEquals(['ml-fallback-1', 'ml-fallback-2']),
      );
      expect(
        autoplay.appendRecords.single.paths.every(
          (path) => path == 'fallback',
        ),
        isTrue,
      );
    });

    test('fallback returns false when only other-language songs remain',
        () async {
      final queue = PlaybackQueue()..setQueue([_malayalamSeed]);
      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: _pageFetcher(
          (seed, continuation) async => const RadioPage(),
        ),
        fetchFallback:
            (seed, {excludeIds = const {}, avoidGroupKeys = const {}}) async =>
                [_song('ta-only', 'Tamil Song Only')],
      )..reset(enabled: true);

      expect(await autoplay.ensureNext(), isFalse);
      expect(queue.songs, [_malayalamSeed]);
      expect(autoplay.appendRecords, isEmpty);
    });

    test('reseed-a path runs the guard before append', () async {
      final queue = PlaybackQueue()..setQueue([_malayalamSeed]);
      var originalRequests = 0;
      final autoplay = RadioAutoplay(
        queue: queue,
        batchSize: 2,
        fetchPage: _pageFetcher((seed, continuation) async {
          if (seed.id != _malayalamSeed.id) {
            return const RadioPage();
          }
          originalRequests++;
          if (originalRequests == 1) {
            return RadioPage(songs: _malayalamSongs(0, 2));
          }
          // Reseed-a returns only a Tamil song, which must be dropped.
          return RadioPage(
            songs: [_song('ta-reseed', 'Tamil Song Reseed')],
          );
        }),
      )..reset(enabled: true);

      autoplay.onSongStarted(_malayalamSeed);
      await _settle();
      expect(queue.songs, hasLength(3));

      final next = queue.next()!;
      autoplay.onSongStarted(next);
      await _settle();

      expect(originalRequests, greaterThanOrEqualTo(2));
      expect(queue.songs.any((song) => song.id == 'ta-reseed'), isFalse);
      expect(autoplay.appendRecords, hasLength(1));
    });

    test('reseed-b drift path runs the guard before append', () async {
      final queue = PlaybackQueue()..setQueue([_malayalamSeed]);
      var firstPageDone = false;
      final autoplay = RadioAutoplay(
        queue: queue,
        batchSize: 8,
        fetchPage: _pageFetcher((seed, continuation) async {
          if (continuation != null) return const RadioPage();
          if (seed.id == _malayalamSeed.id) {
            if (!firstPageDone) {
              firstPageDone = true;
              return RadioPage(
                songs: _malayalamSongs(0, 8, prefix: 'first-'),
              );
            }
            return RadioPage(
              songs: _malayalamSongs(100, 8, prefix: 'anchor-'),
            );
          }
          // Drift (reseed-b) batch: one Tamil song that must be dropped.
          return RadioPage(
            songs: [
              _song('ta-drift', 'Tamil Song Drift', artist: 'Tamil Singer'),
              ..._malayalamSongs(200, 6, prefix: 'drift-'),
            ],
          );
        }),
      )..reset(enabled: true);

      autoplay.onSongStarted(_malayalamSeed);
      await _settle();
      expect(queue.songs, hasLength(9));

      // Move four positions while marking played radio songs complete so a
      // fully played radio song becomes eligible as the (b) drift seed.
      for (var step = 0; step < 4; step++) {
        final current = queue.currentSong!;
        autoplay.recordFullPlay(current);
        final next = queue.next();
        expect(next, isNotNull);
        autoplay.onSongStarted(next!);
        await _settle();
      }

      expect(
        autoplay.appendRecords.any(
          (record) => record.paths.contains('reseed-b'),
        ),
        isTrue,
      );
      expect(queue.songs.any((song) => song.id == 'ta-drift'), isFalse);
      expect(
        queue.songs.every(
          (song) =>
              !song.title.startsWith('Tamil') &&
              song.id != 'ta-drift',
        ),
        isTrue,
      );
    });

    test('light metadata verify restores a no-signal candidate outside top 5',
        () async {
      final queue = PlaybackQueue()..setQueue([_malayalamSeed]);
      final requested = <String>[];
      final autoplay = RadioAutoplay(
        queue: queue,
        fetchVideoMetadata: (videoId) async {
          requested.add(videoId);
          if (videoId == 'latin-verify') {
            return const VideoMetadata(
              description: 'A Malayalam melody',
              tags: ['malayalam'],
            );
          }
          throw Exception('metadata failed');
        },
        fetchPage: _pageFetcher(
          (seed, continuation) async => RadioPage(
            songs: [
              ..._malayalamSongs(0, 10),
              for (var i = 0; i < 7; i++)
                _song(
                  i == 0 ? 'latin-verify' : 'latin-drop$i',
                  'Aaromale $i',
                  artist: 'Unknown Uploader $i',
                ),
            ],
          ),
        ),
      )..reset(enabled: true);

      autoplay.onSongStarted(_malayalamSeed);
      await _settle();

      // At most 5 no-signal candidates get a verification request.
      expect(requested, hasLength(5));
      expect(requested.first, 'latin-verify');
      expect(
        queue.songs.any((song) => song.id == 'latin-verify'),
        isTrue,
      );
      expect(
        queue.songs.where((song) => song.id.startsWith('latin-drop')),
        isEmpty,
      );
    });

    test('only appends and never reshuffles the next three songs', () async {
      final queue = PlaybackQueue()..setQueue([_malayalamSeed]);
      var requestCount = 0;
      Future<RadioPage> fakeFetch(Song seed, {String? continuation}) async {
        requestCount++;
        return RadioPage(
          songs: _malayalamSongs(
            requestCount * 100,
            30,
            prefix: 'r$requestCount-',
          ),
        );
      }

      final autoplay = RadioAutoplay(
        queue: queue,
        fetchPage: _pageFetcher((seed, cont) => fakeFetch(seed)),
        random: Random(5),
        batchSize: 8,
      )..reset(enabled: true);

      autoplay.onSongStarted(_malayalamSeed);
      await _settle();
      expect(queue.songs, hasLength(9));

      List<String> ids() => [for (final song in queue.songs) song.id];
      final beforeRefill = ids();
      // Advance three songs to index 3; the queue must be untouched so far and
      // the next three songs still occupy the same positions.
      for (var i = 0; i < 3; i++) {
        final current = queue.currentSong!;
        autoplay.recordFullPlay(current);
        final next = queue.next();
        expect(next, isNotNull);
        autoplay.onSongStarted(next!);
        await _settle();
      }
      expect(ids(), beforeRefill);

      // Moving to index 4 leaves four songs: this triggers a refill.
      final current = queue.currentSong!;
      autoplay.recordFullPlay(current);
      final next = queue.next();
      expect(next, isNotNull);
      final upcomingBeforeFill = queue.songs
          .sublist(queue.currentIndex + 1, queue.currentIndex + 4)
          .map((song) => song.id)
          .toList();
      autoplay.onSongStarted(next!);
      await _settle();

      expect(queue.length, greaterThan(beforeRefill.length));
      expect(ids().take(beforeRefill.length).toList(), beforeRefill);
      expect(
        queue.songs
            .sublist(queue.currentIndex + 1, queue.currentIndex + 4)
            .map((song) => song.id)
            .toList(),
        upcomingBeforeFill,
      );
    });
  });
}
