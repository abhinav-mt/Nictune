import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/playlist.dart';
import '../../domain/models/song.dart';
import '../../domain/repositories/playlist_repository.dart';
import 'likes_providers.dart';
import 'storage_providers.dart';

/// Storage is optional so widget tests without Hive still render the UI.
final _safePlaylistRepositoryProvider = Provider<PlaylistRepository?>((ref) {
  try {
    return ref.watch(playlistRepositoryProvider);
  } catch (error) {
    debugPrint('Playlist storage unavailable: $error');
    return null;
  }
});

/// All playlists, newest updated first.
final playlistsProvider = StreamProvider<List<Playlist>>((ref) {
  final repository = ref.watch(_safePlaylistRepositoryProvider);
  if (repository == null) return Stream.value(const []);
  return repository.watchPlaylists();
});

/// Whether [songId] is saved anywhere: liked or in any playlist.
///
/// Updates live as likes and playlists change.
final isSongSavedProvider = Provider.autoDispose.family<bool, String>((
  ref,
  songId,
) {
  final liked = ref.watch(isLikedProvider(songId)).value ?? false;
  final playlists = ref.watch(playlistsProvider).value ?? const <Playlist>[];
  return liked ||
      playlists.any((playlist) => playlist.songIds.contains(songId));
});

/// The playlist with [playlistId], kept live through [playlistsProvider].
final playlistProvider = FutureProvider.family<Playlist?, String>((
  ref,
  playlistId,
) async {
  final playlists = await ref.watch(playlistsProvider.future);
  for (final playlist in playlists) {
    if (playlist.id == playlistId) return playlist;
  }
  return null;
});

/// Songs referenced by a playlist, resolved from the songs box in order.
///
/// Watches [playlistsProvider] so the result refreshes whenever the playlist
/// changes.
final playlistSongsProvider = FutureProvider.family<List<Song>, String>((
  ref,
  playlistId,
) async {
  final repository = ref.watch(_safePlaylistRepositoryProvider);
  if (repository == null) return const <Song>[];

  final playlists = await ref.watch(playlistsProvider.future);
  Playlist? playlist;
  for (final entry in playlists) {
    if (entry.id == playlistId) {
      playlist = entry;
      break;
    }
  }
  if (playlist == null) return const <Song>[];

  return repository.getSongsByIds(playlist.songIds);
});

/// Playlist actions used by the library screen and create sheet.
final playlistsControllerProvider = Provider<PlaylistsController>((ref) {
  return PlaylistsController(ref.watch(_safePlaylistRepositoryProvider));
});

class PlaylistsController {
  PlaylistsController(this._repository);

  final PlaylistRepository? _repository;

  /// Creates a playlist and returns it, or `null` when storage is unavailable
  /// or the name is empty.
  Future<Playlist?> createPlaylist(String name, {String? coverUrl}) async {
    final repository = _repository;
    final trimmed = name.trim();
    if (repository == null || trimmed.isEmpty) return null;

    try {
      return await repository.createPlaylist(trimmed, coverUrl: coverUrl);
    } catch (error) {
      debugPrint('Playlist create skipped: $error');
      return null;
    }
  }

  Future<bool> renamePlaylist(String playlistId, String name) async {
    final repository = _repository;
    final trimmed = name.trim();
    if (repository == null || trimmed.isEmpty) return false;

    try {
      await repository.renamePlaylist(playlistId, trimmed);
      return true;
    } catch (error) {
      debugPrint('Playlist rename skipped: $error');
      return false;
    }
  }

  Future<bool> setCover(String playlistId, String? coverUrl) async {
    final repository = _repository;
    if (repository == null) return false;

    try {
      await repository.setCover(playlistId, coverUrl);
      return true;
    } catch (error) {
      debugPrint('Playlist cover update skipped: $error');
      return false;
    }
  }

  Future<bool> deletePlaylist(String playlistId) async {
    final repository = _repository;
    if (repository == null) return false;

    try {
      await repository.deletePlaylist(playlistId);
      return true;
    } catch (error) {
      debugPrint('Playlist delete skipped: $error');
      return false;
    }
  }

  Future<bool> addSong(String playlistId, Song song) async {
    final repository = _repository;
    if (repository == null) return false;

    try {
      await repository.addSong(playlistId, song);
      return true;
    } catch (error) {
      debugPrint('Playlist add song skipped: $error');
      return false;
    }
  }

  Future<bool> removeSong(String playlistId, String songId) async {
    final repository = _repository;
    if (repository == null) return false;

    try {
      await repository.removeSong(playlistId, songId);
      return true;
    } catch (error) {
      debugPrint('Playlist remove song skipped: $error');
      return false;
    }
  }

  /// Re-adds [song] and moves it back to [index]. Used by the removal undo.
  Future<bool> restoreSong(String playlistId, Song song, int index) async {
    final repository = _repository;
    if (repository == null) return false;

    try {
      await repository.addSong(playlistId, song);
      final playlist = await repository.getPlaylist(playlistId);
      final lastIndex = (playlist?.songIds.length ?? 0) - 1;
      if (lastIndex > 0 && index >= 0 && index < lastIndex) {
        await repository.reorderSongs(playlistId, lastIndex, index);
      }
      return true;
    } catch (error) {
      debugPrint('Playlist restore song skipped: $error');
      return false;
    }
  }

  Future<bool> reorderSongs(
    String playlistId,
    int oldIndex,
    int newIndex,
  ) async {
    final repository = _repository;
    if (repository == null) return false;

    try {
      await repository.reorderSongs(playlistId, oldIndex, newIndex);
      return true;
    } catch (error) {
      debugPrint('Playlist reorder skipped: $error');
      return false;
    }
  }
}
