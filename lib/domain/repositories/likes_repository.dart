import '../models/song.dart';

/// Persistence contract for liked songs.
///
/// Implementations must store the full [Song] metadata alongside the like so
/// liked lists render without re-fetching from YouTube.
abstract interface class LikesRepository {
  /// Emits the current liked songs immediately, then whenever likes change.
  Stream<List<Song>> watchLikedSongs();

  /// Reads the currently liked songs, newest first.
  ///
  /// One-shot read for callers that must not wait for a stream event.
  Future<List<Song>> getLikedSongs();

  Future<bool> isLiked(String songId);

  /// Emits whether [songId] is liked immediately, then updates live when it
  /// changes.
  Stream<bool> watchIsLiked(String songId);

  /// Likes [song], storing its full metadata.
  Future<void> like(Song song);

  Future<void> unlike(String songId);
}
