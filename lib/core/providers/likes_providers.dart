import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/song.dart';
import '../../domain/repositories/likes_repository.dart';
import 'storage_providers.dart';

/// Storage is optional so widget tests without Hive still render the UI.
final _safeLikesRepositoryProvider = Provider<LikesRepository?>((ref) {
  try {
    return ref.watch(likesRepositoryProvider);
  } catch (error) {
    debugPrint('Likes storage unavailable: $error');
    return null;
  }
});

/// Liked songs, newest liked first.
final likedSongsProvider = StreamProvider<List<Song>>((ref) {
  final repository = ref.watch(_safeLikesRepositoryProvider);
  if (repository == null) return Stream.value(const []);
  return repository.watchLikedSongs();
});

/// Whether a single song is liked. Updates live as likes change.
final isLikedProvider = StreamProvider.autoDispose.family<bool, String>((
  ref,
  songId,
) {
  final repository = ref.watch(_safeLikesRepositoryProvider);
  if (repository == null) return Stream.value(false);
  return repository.watchIsLiked(songId);
});

/// Like/unlike actions used by the heart buttons and song menus.
final likesControllerProvider = Provider<LikesController>((ref) {
  return LikesController(ref.watch(_safeLikesRepositoryProvider));
});

class LikesController {
  const LikesController(this._repository);

  final LikesRepository? _repository;

  /// Toggles the like and returns the new state, or `null` when storage
  /// failed or is unavailable.
  Future<bool?> toggleLike(Song song) async {
    final repository = _repository;
    if (repository == null) return null;

    try {
      final liked = await repository.isLiked(song.id);
      if (liked) {
        await repository.unlike(song.id);
        return false;
      }
      await repository.like(song);
      return true;
    } catch (error) {
      debugPrint('Like toggle skipped: $error');
      return null;
    }
  }

  Future<bool> like(Song song) async {
    final repository = _repository;
    if (repository == null) return false;

    try {
      await repository.like(song);
      return true;
    } catch (error) {
      debugPrint('Like skipped: $error');
      return false;
    }
  }

  Future<bool> unlike(Song song) async {
    final repository = _repository;
    if (repository == null) return false;

    try {
      await repository.unlike(song.id);
      return true;
    } catch (error) {
      debugPrint('Unlike skipped: $error');
      return false;
    }
  }
}
