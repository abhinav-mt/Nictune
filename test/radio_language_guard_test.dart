import 'package:flutter_test/flutter_test.dart';

import 'package:nictune/data/audio/radio_language_guard.dart';
import 'package:nictune/data/storage/channel_language_learner.dart';
import 'package:nictune/data/youtube/radio_service.dart';
import 'package:nictune/domain/models/content_language.dart';
import 'package:nictune/domain/models/song.dart';

const _malayalamScript = 'കാണും';
const _tamilScript = 'தமிழ் பாடல்';
const _teluguScript = 'తెలుగు పాట';
const _kannadaScript = 'ಕನ್ನಡ ಹಾಡು';
const _hindiScript = 'हिंदी गाना';

Song _song(
  String id,
  String title, {
  String artist = 'Unknown Artist',
  List<String> tags = const [],
  String description = '',
}) {
  return Song(
    id: id,
    title: title,
    artist: artist,
    thumbnailUrl: '',
    duration: const Duration(minutes: 3),
    tags: tags,
    description: description,
  );
}

void main() {
  group('language detection uses the shared Home mapping', () {
    test('detects Malayalam from script, keyword, or channel allowlist', () {
      expect(radioLanguageForSong(_song('a', _malayalamScript)), 'Malayalam');
      expect(
        radioLanguageForSong(_song('b', 'Mollywood Hit', artist: 'Singer')),
        'Malayalam',
      );
      expect(
        radioLanguageForSong(_song('c', 'Some Song', artist: 'Muzik247')),
        'Malayalam',
      );
      expect(
        radioLanguageForSong(_song('d', 'Hindi Song', artist: 'T-Series')),
        'Hindi',
      );
    });
  });

  group('RadioLanguageGuard strict mode for a Malayalam seed', () {
    test('keeps positive Malayalam signals and drops other languages', () {
      final songs = [
        _song('ml-script', _malayalamScript, artist: 'Singer'),
        _song('ml-keyword', 'Malayalam Melody', artist: 'Singer'),
        _song('ml-mollywood', 'Mollywood Hit', artist: 'Singer'),
        _song('ml-channel', 'Some Song', artist: 'Manorama Music'),
        _song('ml-tags', 'Some Song', tags: const ['malayalam']),
        _song(
          'ml-desc',
          'Some Song',
          description: 'A Malayalam romantic melody',
        ),
        _song('ta-script', _tamilScript),
        _song('te-script', _teluguScript),
        _song('kn-script', _kannadaScript),
        _song('hi-script', _hindiScript),
        _song('ta-keyword', 'Tamil Hit Song'),
        _song('hi-keyword', 'Bollywood Party Song'),
        _song('ko-keyword', 'Kollywood Mass'),
        _song('to-keyword', 'Tollywood Beat'),
        _song('sa-keyword', 'Sandalwood Love'),
        _song('hi-channel', 'Some Song', artist: 'T-Series'),
        _song('zee-channel', 'Some Song', artist: 'Zee Music Company'),
        _song('te-channel', 'Some Song', artist: 'Aditya Music'),
      ];

      final result = RadioLanguageGuard.apply(
        songs,
        ContentLanguage.malayalam,
        log: false,
      );
      final keptIds = result.kept.map((song) => song.id).toSet();

      expect(
        keptIds,
        containsAll([
          'ml-script',
          'ml-keyword',
          'ml-mollywood',
          'ml-channel',
          'ml-tags',
          'ml-desc',
        ]),
      );
      expect(
        keptIds.intersection({
          'ta-script',
          'te-script',
          'kn-script',
          'hi-script',
          'ta-keyword',
          'hi-keyword',
          'ko-keyword',
          'to-keyword',
          'sa-keyword',
          'hi-channel',
          'zee-channel',
          'te-channel',
        }),
        isEmpty,
      );

      final reasons = {
        for (final drop in result.dropped) drop.song.id: drop.reason,
      };
      expect(reasons['ta-script'], RadioGuardDropReason.otherScript);
      expect(reasons['hi-script'], RadioGuardDropReason.otherScript);
      expect(reasons['ta-keyword'], RadioGuardDropReason.otherKeyword);
      expect(reasons['hi-keyword'], RadioGuardDropReason.otherKeyword);
      expect(reasons['hi-channel'], RadioGuardDropReason.otherChannel);
      expect(reasons['zee-channel'], RadioGuardDropReason.otherChannel);
      expect(result.droppedTitles, contains('Tamil Hit Song'));
    });

    test('keeps Latin-script no-signal titles only from the top 5 ranks', () {
      final songs = [
        for (var i = 0; i < 10; i++)
          _song('ml$i', 'Malayalam Song $i', artist: 'Singer $i'),
        for (var i = 0; i < 10; i++)
          _song('latin$i', 'Raga of Revenge $i', artist: 'Indie $i'),
      ];

      final result = RadioLanguageGuard.apply(
        songs,
        ContentLanguage.malayalam,
        log: false,
      );
      final keptIds = result.kept.map((song) => song.id).toList();

      // With 10 positive candidates no relaxation is needed, and the
      // no-signal candidates (ranks 11-20) are all outside the top 5.
      expect(keptIds, [for (var i = 0; i < 10; i++) 'ml$i']);
      expect(result.noSignalDropped, 10);
      expect(result.dropped.map((drop) => drop.reason).toSet(), {
        RadioGuardDropReason.noSignal,
      });
    });

    test('keeps no-signal candidates only from ranks 1-5 and drops rank 8', () {
      final songs = [
        for (var i = 0; i < 5; i++)
          _song('noneTop$i', 'Unknown Top $i', artist: 'Unknown $i'),
        for (var i = 0; i < 2; i++)
          _song('ml$i', 'Malayalam Song $i', artist: 'Singer $i'),
        _song('rank8', 'Unknown Rank 8', artist: 'Unknown Rank 8'),
        for (var i = 2; i < 12; i++)
          _song('ml$i', 'Malayalam Song $i', artist: 'Singer $i'),
      ];

      final result = RadioLanguageGuard.apply(
        songs,
        ContentLanguage.malayalam,
        log: false,
      );
      final keptIds = result.kept.map((song) => song.id).toSet();

      expect(keptIds, containsAll([for (var i = 0; i < 5; i++) 'noneTop$i']));
      expect(keptIds, isNot(contains('rank8')));
      expect(result.dropped.single.song.id, 'rank8');
      // Source index 7 is YouTube's 1-based rank 8.
      expect(result.dropped.single.rank, 7);
      expect(result.dropped.single.reason, RadioGuardDropReason.noSignal);
      expect(
        result.keptDetails
            .where((keep) => keep.song.id.startsWith('noneTop'))
            .every((keep) => keep.reason == RadioGuardKeepReason.noSignalTopN),
        isTrue,
      );
    });

    test('a top-5 no-signal title on another language label is dropped', () {
      final songs = [
        _song('latin-ok', 'Raga of Revenge', artist: 'Indie Singer'),
        _song('latin-tseries', 'Raga of Revenge 2', artist: 'T-Series'),
      ];

      final result = RadioLanguageGuard.apply(
        songs,
        ContentLanguage.malayalam,
        log: false,
      );

      expect(result.kept.map((song) => song.id), ['latin-ok']);
      expect(result.dropped.single.song.id, 'latin-tseries');
      expect(result.dropped.single.reason, RadioGuardDropReason.otherChannel);
    });

    test('allows a no-signal song from the same kept movie/album', () {
      final songs = [
        _song('ml-movie', 'Kaanum (From "Kaanum")', artist: 'Muzik247'),
        _song('latin-movie', 'Another Track (From "Kaanum")', artist: 'Singer'),
        _song('tamil-movie', 'தமிழ் பாடல் (From "Kaanum")', artist: 'Singer'),
      ];

      final result = RadioLanguageGuard.apply(
        songs,
        ContentLanguage.malayalam,
        log: false,
      );

      expect(result.kept.map((song) => song.id), ['ml-movie', 'latin-movie']);
      expect(result.dropped.single.song.id, 'tamil-movie');
      expect(result.dropped.single.reason, RadioGuardDropReason.otherScript);
    });

    test('relaxes only with no-signal top-15 candidates, never Tamil', () {
      final songs = [
        for (var i = 0; i < 5; i++)
          _song('ml$i', 'Malayalam Song $i', artist: 'Malayalam Singer $i'),
        for (var i = 0; i < 5; i++)
          _song('ta$i', 'Tamil Song $i', artist: 'Tamil Singer $i'),
        for (var i = 0; i < 15; i++)
          _song('none$i', 'Unknown Track $i', artist: 'Unknown Artist $i'),
      ];

      final result = RadioLanguageGuard.apply(
        songs,
        ContentLanguage.malayalam,
        log: false,
      );
      final keptIds = result.kept.map((song) => song.id).toList();

      expect(keptIds, hasLength(10));
      expect(result.relaxedCount, 5);
      expect(keptIds, [
        for (var i = 0; i < 5; i++) 'ml$i',
        for (var i = 0; i < 5; i++) 'none$i',
      ]);
      expect(keptIds.where((id) => id.startsWith('ta')), isEmpty);
      expect(
        result.dropped.where((drop) => drop.song.id.startsWith('ta')),
        hasLength(5),
      );
      // Ranks 16-25 (indices 15-24) are no-signal candidates outside top 15.
      expect(
        result.dropped.where((drop) => drop.song.id.startsWith('none')),
        hasLength(10),
      );
      expect(
        result.keptDetails
            .where((keep) => keep.song.id.startsWith('none'))
            .every((keep) => keep.reason == RadioGuardKeepReason.relaxed),
        isTrue,
      );
    });

    test('never restores Tamil when only other-language candidates remain', () {
      final songs = [
        for (var i = 0; i < 5; i++)
          _song('ml$i', 'Malayalam Song $i', artist: 'Malayalam Singer $i'),
        for (var i = 0; i < 10; i++)
          _song('ta$i', 'Tamil Song $i', artist: 'Tamil Singer $i'),
      ];

      final result = RadioLanguageGuard.apply(
        songs,
        ContentLanguage.malayalam,
        log: false,
      );

      expect(result.kept.map((song) => song.id), [
        for (var i = 0; i < 5; i++) 'ml$i',
      ]);
      expect(result.relaxedCount, 0);
      expect(result.dropped, hasLength(10));
      expect(
        result.dropped.every((drop) => drop.song.id.startsWith('ta')),
        isTrue,
      );
    });

    test('ambiguous multi-language channels require a positive signal', () {
      const ambiguousChannels = [
        'Sony Music South',
        'Saregama',
        'Think Music',
        'Lahari Music',
        'Aditya Music',
        'Zee Music South',
      ];
      final songs = [
        for (var i = 0; i < ambiguousChannels.length; i++)
          _song('amb$i', 'Aaromale $i', artist: ambiguousChannels[i]),
        _song(
          'amb-desc',
          'Aaromale',
          artist: 'Sony Music South',
          description: 'മലയാളം melody from the movie',
        ),
        _song('specific', 'Aaromale', artist: 'Saregama Malayalam'),
        _song('amb-own', 'Aaromale Malayalam', artist: 'Zee Music South'),
      ];

      final result = RadioLanguageGuard.apply(
        songs,
        ContentLanguage.malayalam,
        log: false,
      );
      final keptIds = result.kept.map((song) => song.id).toSet();

      for (var i = 0; i < ambiguousChannels.length; i++) {
        expect(keptIds, isNot(contains('amb$i')));
      }
      expect(keptIds, containsAll(['amb-desc', 'specific', 'amb-own']));
      expect(
        result.keptDetails
            .firstWhere((keep) => keep.song.id == 'amb-desc')
            .reason,
        RadioGuardKeepReason.scriptMatch,
      );
      expect(
        result.keptDetails
            .firstWhere((keep) => keep.song.id == 'specific')
            .reason,
        RadioGuardKeepReason.keyword,
      );
      expect(
        result.keptDetails
            .firstWhere((keep) => keep.song.id == 'amb-own')
            .reason,
        RadioGuardKeepReason.keyword,
      );
    });

    test('relaxation never restores ambiguous, learned-other or other-language '
        'items', () {
      final learner = ChannelLanguageLearner.inMemory();
      for (var i = 0; i < 3; i++) {
        learner.observe(
          _song('learned-seed$i', _tamilScript, artist: 'Learned Tamil'),
        );
      }
      final songs = [
        for (var i = 0; i < 5; i++)
          _song('ml$i', 'Malayalam Song $i', artist: 'Malayalam Singer $i'),
        for (var i = 0; i < 5; i++)
          _song('plain$i', 'Unknown Track $i', artist: 'Unknown $i'),
        _song('amb0', 'Aaromale 0', artist: 'Saregama'),
        _song('amb1', 'Aaromale 1', artist: 'Zee Music South'),
        _song('learned0', 'Aaromale 2', artist: 'Learned Tamil'),
        _song('learned1', 'Aaromale 3', artist: 'Learned Tamil'),
        _song('ta0', 'Tamil Song 0', artist: 'Tamil Singer'),
        _song('ta1', 'Tamil Song 1', artist: 'Tamil Singer'),
      ];

      final result = RadioLanguageGuard.apply(
        songs,
        ContentLanguage.malayalam,
        log: false,
        channelLanguages: learner,
      );
      final keptIds = result.kept.map((song) => song.id).toList();

      expect(keptIds, [
        for (var i = 0; i < 5; i++) 'ml$i',
        for (var i = 0; i < 5; i++) 'plain$i',
      ]);
      expect(result.relaxedCount, 5);
      final dropReasons = {
        for (final drop in result.dropped) drop.song.id: drop.reason,
      };
      expect(dropReasons['amb0'], RadioGuardDropReason.noSignal);
      expect(dropReasons['amb1'], RadioGuardDropReason.noSignal);
      expect(dropReasons['learned0'], RadioGuardDropReason.otherLearnedChannel);
      expect(dropReasons['learned1'], RadioGuardDropReason.otherLearnedChannel);
      expect(dropReasons['ta0'], RadioGuardDropReason.otherKeyword);
      expect(dropReasons['ta1'], RadioGuardDropReason.otherKeyword);
    });

    test('learned Tamil channel drops an English-titled Tamil song from a '
        'Malayalam queue', () {
      final learner = ChannelLanguageLearner.inMemory();
      for (var i = 0; i < 3; i++) {
        learner.observe(
          _song('ta-seed$i', _tamilScript, artist: 'Indie Label'),
        );
      }
      expect(learner.learnedLanguageForChannel('Indie Label'), ContentLanguage.tamil);

      final songs = [
        _song('unknown-en', 'Aaromale', artist: 'Indie Label'),
        _song('ta-en', 'Aaromale', artist: 'Indie Label'),
      ];
      final malayalam = RadioLanguageGuard.apply(
        songs,
        ContentLanguage.malayalam,
        log: false,
        channelLanguages: learner,
      );
      expect(malayalam.kept, isEmpty);
      expect(
        malayalam.dropped.every(
          (drop) => drop.reason == RadioGuardDropReason.otherLearnedChannel,
        ),
        isTrue,
      );

      final tamil = RadioLanguageGuard.apply(
        songs,
        ContentLanguage.tamil,
        log: false,
        channelLanguages: learner,
      );
      expect(tamil.kept, hasLength(2));
      expect(
        tamil.keptDetails.every(
          (keep) => keep.reason == RadioGuardKeepReason.learnedChannel,
        ),
        isTrue,
      );
    });

    test('learned channel counts require three signals and 80% share', () {
      final learner = ChannelLanguageLearner.inMemory();
      for (var i = 0; i < 2; i++) {
        learner.observe(_song('a$i', _tamilScript, artist: 'Two Signals'));
      }
      expect(learner.learnedLanguageForChannel('Two Signals'), isNull);

      for (var i = 0; i < 3; i++) {
        learner.observe(_song('b$i', _tamilScript, artist: 'Mixed'));
      }
      learner.observe(_song('b-other', _hindiScript, artist: 'Mixed'));
      // 3 Tamil out of 4 (75%) is below the 80% threshold.
      expect(learner.learnedLanguageForChannel('Mixed'), isNull);

      for (var i = 0; i < 4; i++) {
        learner.observe(_song('c$i', _tamilScript, artist: 'Mostly Tamil'));
      }
      learner.observe(_song('c-other', _hindiScript, artist: 'Mostly Tamil'));
      // 4 Tamil out of 5 (80%) is enough.
      expect(
        learner.learnedLanguageForChannel('Mostly Tamil'),
        ContentLanguage.tamil,
      );
    });

    test('learned channel map caps at about 2000 channels', () {
      final learner = ChannelLanguageLearner.inMemory();
      for (var i = 0; i <= ChannelLanguageLearner.maxChannels; i++) {
        learner.observe(
          _song('cap$i', _tamilScript, artist: 'Channel $i'),
        );
      }

      expect(learner.countsForChannel('Channel 0'), isEmpty);
      expect(
        learner.countsForChannel(
          'Channel ${ChannelLanguageLearner.maxChannels}',
        ),
        containsPair('tamil', 1),
      );
    });

    test('final check drops songs positively matching another language', () {
      final songs = [
        _song('ml', _malayalamScript, artist: 'Indie'),
        _song('ml-en', 'Aaromale', artist: 'Indie'),
        _song('ta', 'Tamil Hit Song', artist: 'Indie'),
        _song('hi', 'Some Song', artist: 'T-Series'),
      ];
      final result = RadioLanguageGuard.finalCheck(
        songs,
        ContentLanguage.malayalam,
        log: false,
      );
      expect(result.kept.map((song) => song.id), ['ml', 'ml-en']);
      expect(
        result.dropped.map((drop) => drop.song.id).toSet(),
        {'ta', 'hi'},
      );
    });
  });

  group('content language metadata helpers', () {
    test('seed detection reads tags and description', () {
      expect(
        contentLanguageForSong(
          _song('tags', 'Aaromale', tags: const ['malayalam']),
        ),
        ContentLanguage.malayalam,
      );
      expect(
        contentLanguageForSong(
          _song('desc', 'Aaromale', description: 'A Malayalam melody'),
        ),
        ContentLanguage.malayalam,
      );
      // Multi-language labels are not a seed language signal on their own.
      expect(
        contentLanguageForSong(
          _song('amb1', 'Aaromale', artist: 'Zee Music South'),
        ),
        isNull,
      );
      expect(
        contentLanguageForSong(
          _song('amb2', 'Aaromale', artist: 'Aditya Music'),
        ),
        isNull,
      );
    });

    test('batch vote skips no-signal items and requires 40% of signals', () {
      final signals = [
        _song('ml1', _malayalamScript),
        _song('ml2', 'Malayalam Song'),
        _song('ta1', _tamilScript),
        _song('ta2', 'Tamil Song'),
        _song('ta3', 'Tamil Hit'),
        _song('none1', 'Aaromale', artist: 'Unknown'),
        _song('none2', 'Raga of Revenge', artist: 'Unknown'),
      ];
      // 3 of 5 signal-bearing items are Tamil (60% >= 40%); the two
      // no-signal items are skipped rather than counted.
      expect(voteLanguageForSongs(signals), ContentLanguage.tamil);

      final weakPlurality = [
        _song('ta1', _tamilScript),
        _song('ml1', 'Malayalam Song'),
        _song('hi1', 'Bollywood Song'),
        _song('te1', 'Telugu Song'),
      ];
      // Tamil is 1 of 4 signal-bearing items (25% < 40%).
      expect(voteLanguageForSongs(weakPlurality), isNull);

      final tie = [
        _song('t1', _tamilScript),
        _song('t2', 'Tamil Song'),
        _song('m1', _malayalamScript),
        _song('m2', 'Malayalam Song'),
      ];
      expect(voteLanguageForSongs(tie), isNull);
    });
  });
}
