import '../models/playlist.dart';
import '../models/song.dart';

/// Persistence contract for playlists and the songs they reference.
///
/// Implementations must keep a full [Song] snapshot for every song added, so
/// playlist screens can render titles, artists and artwork without resolving
/// anything from YouTube again.
abstract interface class PlaylistRepository {
  /// Emits the current playlists immediately, then whenever they change.
  Stream<List<Playlist>> watchPlaylists();

  /// Reads the current playlists, newest updated first.
  ///
  /// One-shot read for callers that must not wait for a stream event.
  Future<List<Playlist>> getPlaylists();

  /// Returns the playlist with [id], or `null` if it does not exist.
  Future<Playlist?> getPlaylist(String id);

  /// Creates a playlist and returns it with its generated ID.
  Future<Playlist> createPlaylist(String name, {String? coverUrl});

  Future<void> renamePlaylist(String playlistId, String name);

  /// Replaces the playlist cover. A `null` [coverUrl] clears it.
  Future<void> setCover(String playlistId, String? coverUrl);

  Future<void> deletePlaylist(String playlistId);

  /// Adds [song] and stores its full metadata.
  Future<void> addSong(String playlistId, Song song);

  Future<void> removeSong(String playlistId, String songId);

  Future<void> reorderSongs(String playlistId, int oldIndex, int newIndex);

  /// Resolves the playlist's [Playlist.songIds] to full songs, in order.
  Future<List<Song>> getPlaylistSongs(String playlistId);

  /// Resolves stored songs by ID, skipping IDs that are not found.
  Future<List<Song>> getSongsByIds(List<String> songIds);
}
