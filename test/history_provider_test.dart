import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nictune/core/providers/history_providers.dart';
import 'package:nictune/domain/models/song.dart';
import 'package:nictune/domain/repositories/history_repository.dart';

const _a = Song(
  id: 'a',
  title: 'First Song',
  artist: 'Artist A',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);

class _FakeHistoryRepository implements HistoryRepository {
  _FakeHistoryRepository(this._songs);

  List<Song> _songs;
  final StreamController<List<Song>> _controller =
      StreamController<List<Song>>.broadcast();
  int clearCalls = 0;

  @override
  Future<void> addEntry(Song song) async {}

  @override
  Future<List<Song>> getRecent({int limit = 50}) async {
    return _songs.take(limit).toList(growable: false);
  }

  @override
  Stream<List<Song>> watchRecent({int limit = 50}) async* {
    yield _songs.take(limit).toList(growable: false);
    yield* _controller.stream.map(
      (songs) => songs.take(limit).toList(growable: false),
    );
  }

  @override
  Future<RemovedHistoryEntry?> removeSong(String songId) async => null;

  @override
  Future<void> restoreEntry(RemovedHistoryEntry entry) async {}

  @override
  Future<void> clear() async {
    clearCalls += 1;
    _songs = [];
    _controller.add(const []);
  }

  Future<void> dispose() => _controller.close();
}

void main() {
  test('historySongsProvider reads the full history and clears it', () async {
    final history = _FakeHistoryRepository([_a]);
    addTearDown(history.dispose);
    final container = ProviderContainer(
      overrides: [safeHistoryRepositoryProvider.overrideWithValue(history)],
    );
    addTearDown(container.dispose);

    final subscription = container.listen(historySongsProvider, (_, __) {});
    addTearDown(subscription.close);

    expect(await container.read(historySongsProvider.future), [_a]);

    final cleared = await container.read(historyControllerProvider).clear();
    expect(cleared, isTrue);
    expect(history.clearCalls, 1);
  });

  test(
    'HistoryController reports failure when storage is unavailable',
    () async {
      const controller = HistoryController(null);
      expect(await controller.clear(), isFalse);
    },
  );
}
