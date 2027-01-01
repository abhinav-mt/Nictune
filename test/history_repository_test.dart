import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

import 'package:nictune/data/repositories/local_history_repository.dart';
import 'package:nictune/data/storage/song_store.dart';
import 'package:nictune/domain/models/song.dart';

Song _song(String id) {
  return Song(
    id: id,
    title: 'Song $id',
    artist: 'Artist',
    thumbnailUrl: '',
    duration: const Duration(minutes: 3),
  );
}

void main() {
  late Directory tempDir;
  late Box<dynamic> songBox;
  late Box<dynamic> historyBox;
  late LocalHistoryRepository repository;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('nictune_history');
    Hive.init(tempDir.path);
    songBox = await Hive.openBox<dynamic>('history_test_songs');
    historyBox = await Hive.openBox<dynamic>('history_test_history');
    repository = LocalHistoryRepository(
      historyBox: historyBox,
      songStore: SongStore(songBox),
    );
  });

  tearDown(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  test('replaying a song moves it to the top without duplicating', () async {
    await repository.addEntry(_song('a'));
    await Future<void>.delayed(const Duration(milliseconds: 2));
    await repository.addEntry(_song('b'));
    await Future<void>.delayed(const Duration(milliseconds: 2));
    await repository.addEntry(_song('a'));

    final recent = await repository.getRecent();

    expect(recent.map((song) => song.id), ['a', 'b']);
    expect(historyBox.length, 2);
  });

  test('legacy duplicate rows are collapsed on first read', () async {
    final base = DateTime(2026, 1, 1);
    await songBox.put('a', _song('a').toJson());
    await songBox.put('b', _song('b').toJson());
    // Older and newer rows for the same song, plus a malformed row.
    await historyBox.add({'songId': 'a', 'playedAt': base.toIso8601String()});
    await historyBox.add({
      'songId': 'b',
      'playedAt': base.add(const Duration(minutes: 5)).toIso8601String(),
    });
    await historyBox.add({
      'songId': 'a',
      'playedAt': base.add(const Duration(minutes: 10)).toIso8601String(),
    });
    await historyBox.add({'playedAt': 'not-a-song'});
    await historyBox.add('garbage');

    final recent = await repository.getRecent();

    // Newest play of "a" wins, so it is above "b"; each song appears once.
    expect(recent.map((song) => song.id), ['a', 'b']);
    expect(historyBox.length, 2);
  });

  test(
    'dedupes before applying the limit so slots show unique songs',
    () async {
      final base = DateTime(2026, 1, 1);
      // The same song played many times, newest of all.
      for (var i = 0; i < 12; i++) {
        await historyBox.add({
          'songId': 'repeat',
          'playedAt': base.add(Duration(minutes: i)).toIso8601String(),
        });
        await songBox.put('repeat', _song('repeat').toJson());
      }
      // Nine other distinct songs, all older than the newest repeat play.
      for (var i = 0; i < 9; i++) {
        final id = 'song-$i';
        await historyBox.add({
          'songId': id,
          'playedAt': base.subtract(Duration(minutes: i + 1)).toIso8601String(),
        });
        await songBox.put(id, _song(id).toJson());
      }

      final recent = await repository.getRecent(limit: 10);

      expect(recent, hasLength(10));
      expect(
        recent.map((song) => song.id).toSet(),
        hasLength(10),
        reason: 'every slot must be a different song',
      );
      expect(recent.first.id, 'repeat');
    },
  );

  test('watchRecent emits the deduped current value immediately', () async {
    final base = DateTime(2026, 1, 1);
    await songBox.put('a', _song('a').toJson());
    await historyBox.add({'songId': 'a', 'playedAt': base.toIso8601String()});
    await historyBox.add({
      'songId': 'a',
      'playedAt': base.add(const Duration(minutes: 1)).toIso8601String(),
    });

    final first = await repository.watchRecent(limit: 10).first;

    expect(first.map((song) => song.id), ['a']);
  });

  test('getRecentPlayTimes keeps the newest play per song', () async {
    final base = DateTime(2026, 1, 1);
    await historyBox.add({'songId': 'a', 'playedAt': base.toIso8601String()});
    await historyBox.add({
      'songId': 'b',
      'playedAt': base.add(const Duration(days: 1)).toIso8601String(),
    });
    await historyBox.add({
      'songId': 'a',
      'playedAt': base.add(const Duration(days: 2)).toIso8601String(),
    });
    await historyBox.add('garbage');

    final times = await repository.getRecentPlayTimes();

    expect(times.keys.toSet(), {'a', 'b'});
    expect(times['a'], base.add(const Duration(days: 2)));
    expect(times['b'], base.add(const Duration(days: 1)));

    final limited = await repository.getRecentPlayTimes(limit: 1);
    expect(limited.keys.toList(), ['a']);
  });

  test(
    'removeSong drops all entries for a song and restoreEntry puts it back',
    () async {
      final base = DateTime(2026, 1, 1, 12);
      await songBox.put('a', _song('a').toJson());
      await songBox.put('b', _song('b').toJson());
      await songBox.put('c', _song('c').toJson());
      await historyBox.add({'songId': 'a', 'playedAt': base.toIso8601String()});
      await historyBox.add({
        'songId': 'b',
        'playedAt': base.add(const Duration(minutes: 5)).toIso8601String(),
      });
      await historyBox.add({
        'songId': 'b',
        'playedAt': base.add(const Duration(minutes: 2)).toIso8601String(),
      });
      await historyBox.add({
        'songId': 'c',
        'playedAt': base.add(const Duration(minutes: 10)).toIso8601String(),
      });
      // Malformed rows should not block removal.
      await historyBox.add('garbage');

      expect((await repository.getRecent()).map((song) => song.id), [
        'c',
        'b',
        'a',
      ]);

      final removed = await repository.removeSong('b');
      expect(removed, isNotNull);
      expect(removed!.songId, 'b');
      expect(
        historyBox.values.where((raw) => raw is Map && raw['songId'] == 'b'),
        isEmpty,
      );
      expect((await repository.getRecent()).map((song) => song.id), ['c', 'a']);
      expect(await repository.removeSong('missing'), isNull);

      // Removal persists across reopening the box/repository.
      final reopened = LocalHistoryRepository(
        historyBox: historyBox,
        songStore: SongStore(songBox),
      );
      expect((await reopened.getRecent()).map((song) => song.id), ['c', 'a']);

      await reopened.restoreEntry(removed);
      expect((await repository.getRecent()).map((song) => song.id), [
        'c',
        'b',
        'a',
      ]);

      final reopenedAgain = LocalHistoryRepository(
        historyBox: historyBox,
        songStore: SongStore(songBox),
      );
      expect((await reopenedAgain.getRecent()).map((song) => song.id), [
        'c',
        'b',
        'a',
      ]);
    },
  );

  test('clear removes every history entry', () async {
    await repository.addEntry(_song('a'));
    await repository.addEntry(_song('b'));

    await repository.clear();

    expect(await repository.getRecent(), isEmpty);
    expect(historyBox.length, 0);
  });

  test('history is capped at 200 entries', () async {
    for (var i = 0; i < LocalHistoryRepository.maxEntries + 5; i++) {
      await repository.addEntry(_song('song-$i'));
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }

    expect(historyBox.length, LocalHistoryRepository.maxEntries);
    final recent = await repository.getRecent(limit: 1000);
    // Newest is kept, oldest five were trimmed.
    expect(recent.first.id, 'song-204');
    expect(recent.map((song) => song.id), isNot(contains('song-0')));
  });
}
