import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/playlist_providers.dart';
import '../../core/theme/app_colors.dart';
import '../../domain/models/playlist.dart';
import '../../domain/models/song.dart';
import '../../shared/widgets/playlist_cover.dart';
import '../../shared/widgets/song_list_skeleton.dart';
import 'create_playlist_sheet.dart';

/// Lists playlists so [song] can be added to one of them.
Future<void> showAddToPlaylistSheet(BuildContext context, Song song) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    barrierColor: Colors.black54,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => AddToPlaylistSheet(song: song),
  );
}

class AddToPlaylistSheet extends ConsumerWidget {
  const AddToPlaylistSheet({super.key, required this.song});

  final Song song;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlistsValue = ref.watch(playlistsProvider);
    final playlists = playlistsValue.value ?? const <Playlist>[];
    final textTheme = Theme.of(context).textTheme;

    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.62,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 10),
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.outline,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 12, 4),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Add to playlist', style: textTheme.titleLarge),
                      const SizedBox(height: 2),
                      Text(
                        song.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(
                    Icons.close_rounded,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const Divider(color: AppColors.outline, height: 16),
          Expanded(child: _buildList(context, ref, playlistsValue, playlists)),
        ],
      ),
    );
  }

  Widget _buildList(
    BuildContext context,
    WidgetRef ref,
    AsyncValue<List<Playlist>> playlistsValue,
    List<Playlist> playlists,
  ) {
    final children = <Widget>[
      ListTile(
        leading: Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: AppColors.background,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.outline),
          ),
          child: const Icon(Icons.add_rounded, color: AppColors.accentLime),
        ),
        title: const Text('New playlist'),
        subtitle: const Text('Create one and add this song'),
        onTap: () => _createAndAdd(context, ref),
      ),
    ];

    if (playlistsValue.isLoading && !playlistsValue.hasValue) {
      children.add(
        const SongListSkeleton(
          itemCount: 3,
          shrinkWrap: true,
          padding: EdgeInsets.fromLTRB(20, 8, 20, 20),
        ),
      );
    } else if (playlistsValue.hasError && !playlistsValue.hasValue) {
      children.add(
        Padding(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: TextButton.icon(
              onPressed: () => ref.invalidate(playlistsProvider),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
          ),
        ),
      );
    } else if (playlists.isEmpty) {
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          child: Center(
            child: Text(
              'No playlists yet',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ),
      );
    } else {
      for (final playlist in playlists) {
        children.add(
          _PlaylistEntry(
            playlist: playlist,
            alreadyAdded: playlist.songIds.contains(song.id),
            onTap: () => _select(context, ref, playlist),
          ),
        );
      }
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 12),
      children: children,
    );
  }

  Future<void> _select(
    BuildContext context,
    WidgetRef ref,
    Playlist playlist,
  ) async {
    final messenger = ScaffoldMessenger.of(context);

    if (playlist.songIds.contains(song.id)) {
      Navigator.of(context).pop();
      _showSnackMessenger(messenger, 'Already in ${playlist.name}');
      return;
    }

    final added = await ref
        .read(playlistsControllerProvider)
        .addSong(playlist.id, song);
    if (!context.mounted) return;

    Navigator.of(context).pop();
    _showSnackMessenger(
      messenger,
      added ? 'Added to ${playlist.name}' : 'Could not add to ${playlist.name}',
    );
  }

  Future<void> _createAndAdd(BuildContext context, WidgetRef ref) async {
    final created = await showCreatePlaylistSheet(context);
    if (created == null || !context.mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    final added = await ref
        .read(playlistsControllerProvider)
        .addSong(created.id, song);
    if (!context.mounted) return;

    Navigator.of(context).pop();
    _showSnackMessenger(
      messenger,
      added ? 'Added to ${created.name}' : 'Could not add to ${created.name}',
    );
  }
}

class _PlaylistEntry extends ConsumerWidget {
  const _PlaylistEntry({
    required this.playlist,
    required this.alreadyAdded,
    required this.onTap,
  });

  final Playlist playlist;
  final bool alreadyAdded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final songs =
        ref.watch(playlistSongsProvider(playlist.id)).value ?? const <Song>[];
    final textTheme = Theme.of(context).textTheme;

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
      leading: SizedBox(
        width: 48,
        height: 48,
        child: PlaylistCover(
          coverUrl: playlist.coverUrl,
          songs: songs,
          borderRadius: BorderRadius.circular(14),
          placeholderIconSize: 20,
        ),
      ),
      title: Text(
        playlist.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: textTheme.labelLarge?.copyWith(
          color: AppColors.textPrimary,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        _songCount(playlist.songIds.length),
        style: textTheme.bodySmall,
      ),
      trailing: Icon(
        alreadyAdded
            ? Icons.check_circle_rounded
            : Icons.add_circle_outline_rounded,
        color: alreadyAdded ? AppColors.accentLime : AppColors.textSecondary,
      ),
      onTap: onTap,
    );
  }
}

String _songCount(int count) {
  return count == 1 ? '1 song' : '$count songs';
}

void _showSnackMessenger(ScaffoldMessengerState messenger, String message) {
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message, maxLines: 1, overflow: TextOverflow.ellipsis),
        behavior: SnackBarBehavior.floating,
      ),
    );
}
