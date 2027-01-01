import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nictune/core/providers/likes_providers.dart';
import 'package:nictune/core/providers/storage_providers.dart';
import 'package:nictune/domain/models/song.dart';
import 'package:nictune/domain/repositories/likes_repository.dart';

const _first = Song(
  id: 'first',
  title: 'First Song',
  artist: 'Artist A',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);

const _second = Song(
  id: 'second',
  title: 'Second Song',
  artist: 'Artist B',
  thumbnailUrl: '',
  duration: Duration(minutes: 4),
);

class _FakeLikesRepository implements LikesRepository {
  final List<Song> _liked = [];
  final StreamController<List<Song>> _likedController =
      StreamController<List<Song>>.broadcast();
  final Map<String, StreamController<bool>> _watchers = {};

  StreamController<bool> _watcher(String songId) {
    return _watchers.putIfAbsent(
      songId,
      () => StreamController<bool>.broadcast(),
    );
  }

  @override
  Stream<List<Song>> watchLikedSongs() async* {
    yield List<Song>.unmodifiable(_liked);
    yield* _likedController.stream;
  }

  @override
  Future<List<Song>> getLikedSongs() async {
    return List<Song>.unmodifiable(_liked);
  }

  @override
  Future<bool> isLiked(String songId) async {
    return _liked.any((song) => song.id == songId);
  }

  @override
  Stream<bool> watchIsLiked(String songId) async* {
    yield await isLiked(songId);
    yield* _watcher(songId).stream;
  }

  @override
  Future<void> like(Song song) async {
    if (await isLiked(song.id)) return;
    _liked.insert(0, song);
    _likedController.add(List<Song>.unmodifiable(_liked));
    _watcher(song.id).add(true);
  }

  @override
  Future<void> unlike(String songId) async {
    _liked.removeWhere((song) => song.id == songId);
    _likedController.add(List<Song>.unmodifiable(_liked));
    _watcher(songId).add(false);
  }

  Future<void> dispose() async {
    await _likedController.close();
    for (final controller in _watchers.values) {
      await controller.close();
    }
  }
}

Future<void> _pump() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

void main() {
  test('toggleLike updates both the liked list and per-song state', () async {
    final repository = _FakeLikesRepository();
    addTearDown(repository.dispose);

    final container = ProviderContainer(
      overrides: [likesRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);

    container.listen(likedSongsProvider, (_, __) {});
    container.listen(isLikedProvider(_first.id), (_, __) {});
    await _pump();

    expect(container.read(likedSongsProvider).value, isEmpty);
    expect(container.read(isLikedProvider(_first.id)).value, isFalse);

    final liked = await container
        .read(likesControllerProvider)
        .toggleLike(_first);
    await _pump();

    expect(liked, isTrue);
    expect(container.read(likedSongsProvider).value, [_first]);
    expect(container.read(isLikedProvider(_first.id)).value, isTrue);

    final unliked = await container
        .read(likesControllerProvider)
        .toggleLike(_first);
    await _pump();

    expect(unliked, isFalse);
    expect(container.read(likedSongsProvider).value, isEmpty);
    expect(container.read(isLikedProvider(_first.id)).value, isFalse);
  });

  test(
    'liked songs are newest first and per-song states are independent',
    () async {
      final repository = _FakeLikesRepository();
      addTearDown(repository.dispose);

      final container = ProviderContainer(
        overrides: [likesRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);

      container.listen(likedSongsProvider, (_, __) {});
      container.listen(isLikedProvider(_first.id), (_, __) {});
      container.listen(isLikedProvider(_second.id), (_, __) {});
      await _pump();

      final controller = container.read(likesControllerProvider);
      await controller.like(_first);
      await controller.like(_second);
      await _pump();

      expect(container.read(likedSongsProvider).value?.map((song) => song.id), [
        _second.id,
        _first.id,
      ]);
      expect(container.read(isLikedProvider(_first.id)).value, isTrue);
      expect(container.read(isLikedProvider(_second.id)).value, isTrue);

      await controller.unlike(_first);
      await _pump();

      expect(container.read(likedSongsProvider).value?.map((song) => song.id), [
        _second.id,
      ]);
      expect(container.read(isLikedProvider(_first.id)).value, isFalse);
      expect(container.read(isLikedProvider(_second.id)).value, isTrue);
    },
  );
}
