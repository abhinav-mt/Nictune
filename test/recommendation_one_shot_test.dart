import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nictune/core/providers/history_providers.dart';
import 'package:nictune/core/providers/storage_providers.dart';
import 'package:nictune/data/recommendations/recommendation_service.dart';
import 'package:nictune/domain/models/playlist.dart';
import 'package:nictune/domain/models/song.dart';
import 'package:nictune/domain/repositories/history_repository.dart';
import 'package:nictune/domain/repositories/likes_repository.dart';
import 'package:nictune/domain/repositories/playlist_repository.dart';
import 'package:nictune/features/home/recommendation_provider.dart';

Song _song(String id, {String artist = 'Artist'}) {
  return Song(
    id: id,
    title: 'Song $id',
    artist: artist,
    thumbnailUrl: '',
    duration: const Duration(minutes: 3),
  );
}

/// Emits only when [notify] is called; never yields an initial value.
class _FakeHistoryRepository implements HistoryRepository {
  _FakeHistoryRepository(this.songs);

  final List<Song> songs;
  final StreamController<List<Song>> _controller =
      StreamController<List<Song>>.broadcast();

  void notify() => _controller.add(List<Song>.unmodifiable(songs));

  @override
  Future<void> addEntry(Song song) async {}

  @override
  Future<List<Song>> getRecent({int limit = 50}) async {
    return List<Song>.unmodifiable(songs.take(limit));
  }

  @override
  Stream<List<Song>> watchRecent({int limit = 50}) => _controller.stream;

  @override
  Future<RemovedHistoryEntry?> removeSong(String songId) async => null;

  @override
  Future<void> restoreEntry(RemovedHistoryEntry entry) async {}

  @override
  Future<void> clear() async {}

  Future<void> dispose() => _controller.close();
}

class _TimedHistoryRepository extends _FakeHistoryRepository
    implements RecentPlayTimes {
  _TimedHistoryRepository(super.songs, this.playTimes);

  final Map<String, DateTime> playTimes;

  @override
  Future<Map<String, DateTime>> getRecentPlayTimes({int limit = 200}) async {
    return playTimes;
  }
}

/// Watch streams emit only on change. One-shot reads return the current data.
class _FakeLikesRepository implements LikesRepository {
  _FakeLikesRepository(this.liked);

  final List<Song> liked;
  final StreamController<List<Song>> _controller =
      StreamController<List<Song>>.broadcast();
  int watchCalls = 0;

  @override
  Stream<List<Song>> watchLikedSongs() {
    watchCalls += 1;
    return _controller.stream;
  }

  @override
  Future<List<Song>> getLikedSongs() async {
    return List<Song>.unmodifiable(liked);
  }

  @override
  Future<bool> isLiked(String songId) async {
    return liked.any((song) => song.id == songId);
  }

  @override
  Stream<bool> watchIsLiked(String songId) => const Stream<bool>.empty();

  @override
  Future<void> like(Song song) async {}

  @override
  Future<void> unlike(String songId) async {}

  Future<void> dispose() => _controller.close();
}

class _FakePlaylistRepository implements PlaylistRepository {
  @override
  Stream<List<Playlist>> watchPlaylists() =>
      const Stream<List<Playlist>>.empty();

  @override
  Future<List<Playlist>> getPlaylists() async => const [];

  @override
  Future<Playlist?> getPlaylist(String id) async => null;

  @override
  Future<Playlist> createPlaylist(String name, {String? coverUrl}) {
    throw UnimplementedError();
  }

  @override
  Future<void> renamePlaylist(String playlistId, String name) async {}

  @override
  Future<void> setCover(String playlistId, String? coverUrl) async {}

  @override
  Future<void> deletePlaylist(String playlistId) async {}

  @override
  Future<void> addSong(String playlistId, Song song) async {}

  @override
  Future<void> removeSong(String playlistId, String songId) async {}

  @override
  Future<void> reorderSongs(
    String playlistId,
    int oldIndex,
    int newIndex,
  ) async {}

  @override
  Future<List<Song>> getPlaylistSongs(String playlistId) async => const [];

  @override
  Future<List<Song>> getSongsByIds(List<String> songIds) async => const [];
}

void main() {
  test(
    'recommendation load uses one-shot reads instead of waiting for a change',
    () async {
      final history = _FakeHistoryRepository([
        _song('history', artist: 'History Artist'),
      ]);
      final likes = _FakeLikesRepository([
        _song('liked', artist: 'Liked Artist'),
      ]);
      final playlists = _FakePlaylistRepository();
      addTearDown(history.dispose);
      addTearDown(likes.dispose);

      // Prove the watch stream does not emit an initial value.
      await expectLater(
        likes.watchLikedSongs().first.timeout(const Duration(milliseconds: 20)),
        throwsA(isA<TimeoutException>()),
      );
      // The proof above touched the stream directly; recommendations must not.
      likes.watchCalls = 0;

      final container = ProviderContainer(
        overrides: [
          safeHistoryRepositoryProvider.overrideWithValue(history),
          likesRepositoryProvider.overrideWithValue(likes),
          playlistRepositoryProvider.overrideWithValue(playlists),
          recommendationServiceProvider.overrideWithValue(
            RecommendationService(
              loadRadioPage: (seed) async => [
                _song('radio-${seed.id}', artist: 'Radio Artist'),
              ],
              loadRelated: (seedId) async => const [],
            ),
          ),
          recommendationShelfTimeoutProvider.overrideWithValue(
            const Duration(seconds: 2),
          ),
        ],
      );
      addTearDown(container.dispose);

      final result = Completer<RecommendationState>();
      final subscription = container.listen(recommendationProvider, (
        previous,
        next,
      ) {
        if (next.status != RecommendationStatus.loading &&
            !result.isCompleted) {
          result.complete(next);
        }
      }, fireImmediately: true);

      // If _load awaited the watch stream this would stay pending until the
      // shelf timeout; instead the one-shot reads complete immediately.
      final state = await result.future.timeout(
        const Duration(milliseconds: 500),
      );

      expect(state.status, RecommendationStatus.ready);
      expect(state.songs, isNotEmpty);
      // No one ever listened to the likes watch stream for recommendations.
      expect(likes.watchCalls, 0);

      subscription.close();
    },
  );

  test('empty history and likes skip the network entirely', () async {
    final history = _FakeHistoryRepository([]);
    final likes = _FakeLikesRepository([]);
    final playlists = _FakePlaylistRepository();
    addTearDown(history.dispose);
    addTearDown(likes.dispose);

    var radioCalls = 0;

    final container = ProviderContainer(
      overrides: [
        safeHistoryRepositoryProvider.overrideWithValue(history),
        likesRepositoryProvider.overrideWithValue(likes),
        playlistRepositoryProvider.overrideWithValue(playlists),
        recommendationServiceProvider.overrideWithValue(
          RecommendationService(
            loadRadioPage: (seed) async {
              radioCalls += 1;
              return const [];
            },
            loadRelated: (seedId) async {
              radioCalls += 1;
              return const [];
            },
          ),
        ),
        recommendationShelfTimeoutProvider.overrideWithValue(
          const Duration(seconds: 2),
        ),
      ],
    );
    addTearDown(container.dispose);

    final result = Completer<RecommendationState>();
    final subscription = container.listen(recommendationProvider, (
      previous,
      next,
    ) {
      if (next.status != RecommendationStatus.loading && !result.isCompleted) {
        result.complete(next);
      }
    }, fireImmediately: true);

    final state = await result.future.timeout(
      const Duration(milliseconds: 500),
    );

    expect(state.status, RecommendationStatus.noSeeds);
    expect(radioCalls, 0);

    subscription.close();
  });

  test(
    'recommendation shelf skips history played in the last 24 hours',
    () async {
      final now = DateTime.now();
      final history = _TimedHistoryRepository(
        [_song('seed', artist: 'Seed Artist')],
        {
          'recent': now.subtract(const Duration(hours: 1)),
          'old': now.subtract(const Duration(days: 3)),
        },
      );
      final likes = _FakeLikesRepository([]);
      final playlists = _FakePlaylistRepository();
      addTearDown(history.dispose);
      addTearDown(likes.dispose);

      final container = ProviderContainer(
        overrides: [
          safeHistoryRepositoryProvider.overrideWithValue(history),
          likesRepositoryProvider.overrideWithValue(likes),
          playlistRepositoryProvider.overrideWithValue(playlists),
          recommendationServiceProvider.overrideWithValue(
            RecommendationService(
              loadRadioPage: (seed) async => [
                _song('recent', artist: 'Recent Artist'),
                _song('old', artist: 'Old Artist'),
                _song('fresh', artist: 'Fresh Artist'),
              ],
              loadRelated: (seedId) async => const [],
            ),
          ),
          recommendationShelfTimeoutProvider.overrideWithValue(
            const Duration(seconds: 2),
          ),
        ],
      );
      addTearDown(container.dispose);

      final result = Completer<RecommendationState>();
      final subscription = container.listen(recommendationProvider, (
        previous,
        next,
      ) {
        if (next.status != RecommendationStatus.loading &&
            !result.isCompleted) {
          result.complete(next);
        }
      }, fireImmediately: true);

      final state = await result.future.timeout(
        const Duration(milliseconds: 500),
      );

      expect(state.status, RecommendationStatus.ready);
      expect(state.songs.map((song) => song.id), ['old', 'fresh']);

      subscription.close();
    },
  );
}
