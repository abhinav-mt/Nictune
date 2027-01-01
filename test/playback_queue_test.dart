import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:nictune/data/audio/playback_queue.dart';
import 'package:nictune/domain/models/app_settings.dart';
import 'package:nictune/domain/models/song.dart';

const _a = Song(
  id: 'a',
  title: 'A',
  artist: 'Artist',
  thumbnailUrl: '',
  duration: Duration(minutes: 1),
);
const _b = Song(
  id: 'b',
  title: 'B',
  artist: 'Artist',
  thumbnailUrl: '',
  duration: Duration(minutes: 2),
);
const _c = Song(
  id: 'c',
  title: 'C',
  artist: 'Artist',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);
const _d = Song(
  id: 'd',
  title: 'D',
  artist: 'Artist',
  thumbnailUrl: '',
  duration: Duration(minutes: 4),
);

void main() {
  group('next and previous', () {
    test('move through the queue and stop at the edges with repeat off', () {
      final queue = PlaybackQueue();
      queue.setQueue([_a, _b, _c], startIndex: 0);

      expect(queue.currentSong, _a);
      expect(queue.next(), _b);
      expect(queue.currentIndex, 1);
      expect(queue.next(), _c);
      expect(queue.currentIndex, 2);
      expect(queue.next(), isNull);
      expect(queue.currentIndex, 2);

      expect(queue.previous(), _b);
      expect(queue.currentIndex, 1);
      expect(queue.previous(), _a);
      expect(queue.currentIndex, 0);
      expect(queue.previous(), isNull);
      expect(queue.currentIndex, 0);
    });

    test('wrap at both edges when repeat all is on', () {
      final queue = PlaybackQueue();
      queue.setQueue([_a, _b, _c], startIndex: 2);
      queue.setRepeatMode(RepeatMode.all);

      expect(queue.next(), _a);
      expect(queue.currentIndex, 0);
      expect(queue.previous(), _c);
      expect(queue.currentIndex, 2);
    });
  });

  group('repeat modes', () {
    test('repeat one auto-advance keeps the current song', () {
      final queue = PlaybackQueue();
      queue.setQueue([_a, _b], startIndex: 0);
      queue.setRepeatMode(RepeatMode.one);

      expect(queue.nextAuto(), _a);
      expect(queue.currentIndex, 0);
      expect(queue.peekNextAuto(), _a);
    });

    test('repeat all wraps auto-advance at the end', () {
      final queue = PlaybackQueue();
      queue.setQueue([_a, _b], startIndex: 1);
      queue.setRepeatMode(RepeatMode.all);

      expect(queue.nextAuto(), _a);
      expect(queue.currentIndex, 0);
    });

    test('repeat off ends auto-advance at the last song', () {
      final queue = PlaybackQueue();
      queue.setQueue([_a, _b], startIndex: 1);

      expect(queue.nextAuto(), isNull);
      expect(queue.currentIndex, 1);
    });
  });

  group('reorder', () {
    test('keeps the same song current when other entries move', () {
      final queue = PlaybackQueue();
      queue.setQueue([_a, _b, _c], startIndex: 1);

      queue.reorder(0, 2);

      expect(queue.songs, [_b, _c, _a]);
      expect(queue.currentSong, _b);
      expect(queue.currentIndex, 0);
    });

    test('tracks the current song when it is the one moved', () {
      final queue = PlaybackQueue();
      queue.setQueue([_a, _b, _c], startIndex: 0);

      queue.reorder(0, 2);

      expect(queue.songs, [_b, _c, _a]);
      expect(queue.currentSong, _a);
      expect(queue.currentIndex, 2);
    });
  });

  group('removeAt', () {
    test('removing the current song selects the following song', () {
      final queue = PlaybackQueue();
      queue.setQueue([_a, _b, _c], startIndex: 1);

      expect(queue.removeAt(1), _b);

      expect(queue.songs, [_a, _c]);
      expect(queue.currentIndex, 1);
      expect(queue.currentSong, _c);
    });

    test('removing the last current song selects the previous song', () {
      final queue = PlaybackQueue();
      queue.setQueue([_a, _b, _c], startIndex: 2);

      queue.removeAt(2);

      expect(queue.songs, [_a, _b]);
      expect(queue.currentIndex, 1);
      expect(queue.currentSong, _b);
    });

    test('removing an earlier song keeps the current song current', () {
      final queue = PlaybackQueue();
      queue.setQueue([_a, _b, _c], startIndex: 2);

      queue.removeAt(0);

      expect(queue.songs, [_b, _c]);
      expect(queue.currentIndex, 1);
      expect(queue.currentSong, _c);
    });

    test('removing the only song leaves the queue empty', () {
      final queue = PlaybackQueue();
      queue.setQueue([_a]);

      queue.removeAt(0);

      expect(queue.isEmpty, isTrue);
      expect(queue.currentIndex, -1);
      expect(queue.currentSong, isNull);
    });
  });

  group('shuffle', () {
    test('keeps the current song and turning it off restores the order', () {
      final queue = PlaybackQueue(random: Random(42));
      queue.setQueue([_a, _b, _c, _d], startIndex: 1);

      queue.setShuffle(true);

      expect(queue.shuffle, isTrue);
      expect(queue.currentSong, _b);
      expect(queue.songs.first, _b);
      expect(queue.songs.toSet(), {_a, _b, _c, _d});
      expect(queue.songs.length, 4);

      queue.setShuffle(false);

      expect(queue.shuffle, isFalse);
      expect(queue.songs, [_a, _b, _c, _d]);
      expect(queue.currentSong, _b);
      expect(queue.currentIndex, 1);
    });

    test('starting a queue with shuffle keeps the selected song first', () {
      final queue = PlaybackQueue(random: Random(7));
      queue.setQueue([_a, _b, _c, _d], startIndex: 2, shuffle: true);

      expect(queue.currentSong, _c);
      expect(queue.currentIndex, 0);
      expect(queue.songs.first, _c);
      expect(queue.songs.toSet(), {_a, _b, _c, _d});
    });
  });

  group('queue edits', () {
    test('playNext inserts after the current song and addToQueue appends', () {
      final queue = PlaybackQueue();
      queue.setQueue([_a, _b], startIndex: 0);

      queue.playNext(_c);
      expect(queue.songs, [_a, _c, _b]);
      expect(queue.currentSong, _a);

      queue.addToQueue(_d);
      expect(queue.songs, [_a, _c, _b, _d]);
    });

    test('skipCurrent drops the failed song and advances', () {
      final queue = PlaybackQueue();
      queue.setQueue([_a, _b, _c], startIndex: 1);

      expect(queue.skipCurrent(), _c);
      expect(queue.songs, [_a, _c]);
      expect(queue.currentIndex, 1);
      expect(queue.currentSong, _c);
    });

    test('manual adds stay before the autoplay block', () {
      final queue = PlaybackQueue();
      queue.setQueue([_a], startIndex: 0);
      queue.addAllToQueue([_b, _c], autoplay: true);

      queue.addToQueue(_d);

      expect(queue.songs, [_a, _d, _b, _c]);
      expect(queue.currentSong, _a);
      expect(queue.autoplayIds, {_b.id, _c.id});
    });

    test('clearUpcoming keeps the current song and earlier entries', () {
      final queue = PlaybackQueue();
      queue.setQueue([_a, _b], startIndex: 1);
      queue.addAllToQueue([_c, _d], autoplay: true);

      queue.clearUpcoming();

      expect(queue.songs, [_a, _b]);
      expect(queue.currentIndex, 1);
      expect(queue.currentSong, _b);
      expect(queue.autoplayIds, isEmpty);
    });

    test(
      'insertAt restores an undone removal without moving the current song',
      () {
        final queue = PlaybackQueue();
        queue.setQueue([_a, _b, _c], startIndex: 0);
        queue.addAllToQueue([_d], autoplay: true);

        queue.removeAt(2);
        expect(queue.songs, [_a, _b, _d]);
        expect(queue.currentSong, _a);

        queue.insertAt(2, _c, autoplay: true);

        expect(queue.songs, [_a, _b, _c, _d]);
        expect(queue.currentIndex, 0);
        expect(queue.currentSong, _a);
        expect(queue.autoplayIds, contains(_c.id));
      },
    );

    test('removing an autoplay song drops its label metadata', () {
      final queue = PlaybackQueue();
      queue.setQueue([_a], startIndex: 0);
      queue.addAllToQueue([_b, _c], autoplay: true);

      queue.removeAt(1);

      expect(queue.songs, [_a, _c]);
      expect(queue.autoplayIds, isNot(contains(_b.id)));
      expect(queue.autoplayIds, contains(_c.id));
    });

    test('jumpTo selects the tapped entry', () {
      final queue = PlaybackQueue();
      queue.setQueue([_a, _b, _c], startIndex: 0);

      expect(queue.jumpTo(2), _c);
      expect(queue.currentIndex, 2);
      expect(queue.currentSong, _c);
      expect(queue.jumpTo(9), isNull);
    });

    test('removing the upcoming song keeps the current song correct', () {
      final queue = PlaybackQueue();
      queue.setQueue([_a, _b, _c], startIndex: 0);

      queue.removeAt(1);

      expect(queue.songs, [_a, _c]);
      expect(queue.currentIndex, 0);
      expect(queue.currentSong, _a);
    });

    test('skipCurrent wraps with repeat all and ends with repeat off', () {
      final queue = PlaybackQueue();
      queue.setQueue([_a, _b], startIndex: 1);

      expect(queue.skipCurrent(), isNull);
      expect(queue.songs, [_a]);

      queue.setQueue([_a, _b], startIndex: 1);
      queue.setRepeatMode(RepeatMode.all);
      expect(queue.skipCurrent(), _a);
      expect(queue.currentSong, _a);
    });
  });
}
