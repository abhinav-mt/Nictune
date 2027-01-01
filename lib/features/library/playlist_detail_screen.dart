import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers/likes_providers.dart';
import '../../core/providers/playlist_providers.dart';
import '../../core/providers/settings_providers.dart';
import '../../core/routing/app_routes.dart';
import '../../core/theme/app_colors.dart';
import '../../data/youtube/song_filters.dart';
import '../../domain/models/playlist.dart';
import '../../domain/models/song.dart';
import '../../shared/widgets/accent_play_button.dart';
import '../../shared/widgets/centered_scroll_view.dart';
import '../../shared/widgets/circular_icon_button.dart';
import '../../shared/widgets/gradient_background.dart';
import '../../shared/widgets/playlist_cover.dart';
import '../../shared/widgets/song_actions.dart';
import '../../shared/widgets/song_list_skeleton.dart';
import '../../shared/widgets/song_tile.dart';
import '../player/player_provider.dart';
import 'add_songs_sheet.dart';
import 'add_to_playlist_sheet.dart';
import 'playlist_cover_picker.dart';

enum _PlaylistMenuAction { addSongs, rename, changeCover, delete }

/// Playlist detail: header, playback, reordering and playlist editing.
class PlaylistDetailScreen extends ConsumerWidget {
  const PlaylistDetailScreen({super.key, required this.playlistId});

  final String playlistId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlistValue = ref.watch(playlistProvider(playlistId));
    final songsValue = ref.watch(playlistSongsProvider(playlistId));
    final owner = _ownerName(ref.watch(settingsProvider).value?.userName);
    final currentSongId = ref.watch(playerProvider).song?.id;

    final playlist = playlistValue.value;
    if (playlist == null) {
      if (playlistValue.isLoading) {
        return const _PlaylistSkeleton();
      }
      if (playlistValue.hasError) {
        return _PlaylistLoadError(
          onBack: () => _goBack(context),
          onRetry: () => ref.invalidate(playlistProvider(playlistId)),
        );
      }
      return _MissingPlaylist(onBack: () => _goBack(context));
    }

    final songs = dedupeSongs(songsValue.value ?? const <Song>[]);
    final songsError = songsValue.hasError && !songsValue.hasValue;

    return GradientBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _TopBar(
                onBack: () => _goBack(context),
                onMenuSelected: (action) =>
                    _handleMenu(context, ref, playlist, action),
              ),
              Expanded(
                child: ReorderableListView.builder(
                  buildDefaultDragHandles: false,
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 120),
                  header: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                    child: _Header(
                      playlist: playlist,
                      songs: songs,
                      owner: owner,
                      onPlay: () {
                        unawaited(_playAll(context, ref, songs));
                      },
                      onShuffle: () {
                        unawaited(_playAll(context, ref, songs, shuffle: true));
                      },
                      onAddSongs: () {
                        unawaited(showAddSongsSheet(context, playlistId));
                      },
                    ),
                  ),
                  footer: songs.isEmpty
                      ? _PlaylistFooter(
                          loading: songsValue.isLoading && !songsValue.hasValue,
                          error: songsError,
                          onRetry: () {
                            ref.invalidate(playlistSongsProvider(playlistId));
                          },
                          onAddSongs: () {
                            unawaited(showAddSongsSheet(context, playlistId));
                          },
                        )
                      : null,
                  itemCount: songs.length,
                  proxyDecorator: (child, index, animation) {
                    return Material(color: Colors.transparent, child: child);
                  },
                  onReorder: (oldIndex, newIndex) {
                    var target = newIndex;
                    if (target > oldIndex) target -= 1;
                    if (target == oldIndex) return;
                    unawaited(
                      ref
                          .read(playlistsControllerProvider)
                          .reorderSongs(playlistId, oldIndex, target),
                    );
                  },
                  itemBuilder: (context, index) {
                    final song = songs[index];
                    final isLiked =
                        ref.watch(isLikedProvider(song.id)).value ?? false;

                    return SongTile(
                      key: ValueKey('playlist-song-${song.id}'),
                      song: song,
                      isCurrent: song.id == currentSongId,
                      dragIndex: index,
                      onTapDown: (_) {
                        ref.read(playerProvider.notifier).preResolve(song);
                      },
                      onTap: () {
                        unawaited(_playFrom(ref, songs, index));
                      },
                      onLongPress: () => showSongActionsSheet(
                        context,
                        isLiked: isLiked,
                        onSelected: (action) =>
                            _handleSongAction(context, ref, song, action),
                        onRemoveFromPlaylist: () =>
                            _removeSong(context, ref, song, index),
                      ),
                      trailing: SongActionsMenuButton(
                        isLiked: isLiked,
                        onSelected: (action) =>
                            _handleSongAction(context, ref, song, action),
                        onRemoveFromPlaylist: () =>
                            _removeSong(context, ref, song, index),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _playAll(
    BuildContext context,
    WidgetRef ref,
    List<Song> songs, {
    bool shuffle = false,
  }) async {
    if (songs.isEmpty) {
      _showSnack(context, 'Playlist is empty');
      return;
    }

    final player = ref.read(playerProvider.notifier);
    if (shuffle) await player.setShuffle(true);
    await player.playSong(songs.first, context: songs, index: 0);
  }

  Future<void> _playFrom(WidgetRef ref, List<Song> songs, int index) {
    if (index < 0 || index >= songs.length) return Future.value();
    return ref
        .read(playerProvider.notifier)
        .playSong(songs[index], context: songs, index: index);
  }

  Future<void> _handleSongAction(
    BuildContext context,
    WidgetRef ref,
    Song song,
    SongAction action,
  ) async {
    switch (action) {
      case SongAction.playNext:
        await ref.read(playerProvider.notifier).playNext(song);
        if (!context.mounted) return;
        _showSnack(context, 'Will play next: ${song.title}');
      case SongAction.addToQueue:
        await ref.read(playerProvider.notifier).addToQueue(song);
        if (!context.mounted) return;
        _showSnack(context, 'Added to queue: ${song.title}');
      case SongAction.addToPlaylist:
        await showAddToPlaylistSheet(context, song);
      case SongAction.toggleLike:
        final liked = await ref.read(likesControllerProvider).toggleLike(song);
        if (!context.mounted || liked == null) return;
        _showSnack(
          context,
          liked ? 'Added to Liked Songs' : 'Removed from Liked Songs',
        );
    }
  }

  Future<void> _removeSong(
    BuildContext context,
    WidgetRef ref,
    Song song,
    int index,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final removed = await ref
        .read(playlistsControllerProvider)
        .removeSong(playlistId, song.id);
    if (!removed) {
      if (context.mounted) _showSnack(context, 'Could not remove song');
      return;
    }

    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            'Removed "${song.title}"',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () {
              unawaited(
                ref
                    .read(playlistsControllerProvider)
                    .restoreSong(playlistId, song, index),
              );
            },
          ),
        ),
      );
  }

  Future<void> _handleMenu(
    BuildContext context,
    WidgetRef ref,
    Playlist playlist,
    _PlaylistMenuAction action,
  ) async {
    switch (action) {
      case _PlaylistMenuAction.addSongs:
        await showAddSongsSheet(context, playlistId);
      case _PlaylistMenuAction.rename:
        await _rename(context, ref, playlist);
      case _PlaylistMenuAction.changeCover:
        await _changeCover(context, ref);
      case _PlaylistMenuAction.delete:
        await _confirmDelete(context, ref, playlist);
    }
  }

  Future<void> _rename(
    BuildContext context,
    WidgetRef ref,
    Playlist playlist,
  ) async {
    final name = await showDialog<String>(
      context: context,
      useRootNavigator: true,
      barrierColor: Colors.black54,
      builder: (_) => _RenameDialog(initialName: playlist.name),
    );

    final trimmed = name?.trim() ?? '';
    if (trimmed.isEmpty) return;

    final renamed = await ref
        .read(playlistsControllerProvider)
        .renamePlaylist(playlistId, trimmed);
    if (!context.mounted) return;
    if (!renamed) _showSnack(context, 'Could not rename playlist');
  }

  Future<void> _changeCover(BuildContext context, WidgetRef ref) async {
    final path = await pickAndStorePlaylistCover();
    if (path == null || !context.mounted) return;

    final updated = await ref
        .read(playlistsControllerProvider)
        .setCover(playlistId, path);
    if (!context.mounted) return;
    if (!updated) _showSnack(context, 'Could not update cover');
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    Playlist playlist,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      barrierColor: Colors.black54,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        backgroundColor: AppColors.surfaceElevated,
        title: const Text('Delete playlist?'),
        content: Text(
          '"${playlist.name}" will be permanently deleted. '
          'The songs themselves stay in your library.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    final deleted = await ref
        .read(playlistsControllerProvider)
        .deletePlaylist(playlistId);
    if (!context.mounted) return;
    if (!deleted) {
      _showSnack(context, 'Could not delete playlist');
      return;
    }

    _goBack(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Deleted "${playlist.name}"'),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  void _goBack(BuildContext context) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(AppRoutes.library);
    }
  }

  void _showSnack(BuildContext context, String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message, maxLines: 1, overflow: TextOverflow.ellipsis),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.onBack, required this.onMenuSelected});

  final VoidCallback onBack;
  final ValueChanged<_PlaylistMenuAction> onMenuSelected;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 2),
      child: Row(
        children: [
          Tooltip(
            message: 'Back',
            child: CircularIconButton(
              icon: Icons.arrow_back_rounded,
              onPressed: onBack,
            ),
          ),
          Expanded(
            child: Center(
              child: Text(
                'Playlist',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: AppColors.textPrimary,
                  letterSpacing: 0.4,
                ),
              ),
            ),
          ),
          PopupMenuButton<_PlaylistMenuAction>(
            tooltip: 'Playlist options',
            useRootNavigator: true,
            color: AppColors.surfaceElevated,
            elevation: 8,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            onSelected: onMenuSelected,
            itemBuilder: (context) => const [
              PopupMenuItem<_PlaylistMenuAction>(
                value: _PlaylistMenuAction.addSongs,
                child: _MenuRow(
                  icon: Icons.playlist_add_rounded,
                  label: 'Add songs',
                ),
              ),
              PopupMenuItem<_PlaylistMenuAction>(
                value: _PlaylistMenuAction.rename,
                child: _MenuRow(
                  icon: Icons.drive_file_rename_outline_rounded,
                  label: 'Rename',
                ),
              ),
              PopupMenuItem<_PlaylistMenuAction>(
                value: _PlaylistMenuAction.changeCover,
                child: _MenuRow(
                  icon: Icons.image_outlined,
                  label: 'Change cover',
                ),
              ),
              PopupMenuDivider(color: AppColors.outline),
              PopupMenuItem<_PlaylistMenuAction>(
                value: _PlaylistMenuAction.delete,
                child: _MenuRow(
                  icon: Icons.delete_outline_rounded,
                  label: 'Delete playlist',
                  color: AppColors.error,
                ),
              ),
            ],
            child: Container(
              width: 44,
              height: 44,
              decoration: const BoxDecoration(
                color: AppColors.surface,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.more_vert_rounded,
                size: 22,
                color: AppColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.initialName});

  final String initialName;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      backgroundColor: AppColors.surfaceElevated,
      title: const Text('Rename playlist'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 40,
        textCapitalization: TextCapitalization.sentences,
        textInputAction: TextInputAction.done,
        onSubmitted: (value) => Navigator.of(context).pop(value),
        decoration: const InputDecoration(hintText: 'Playlist name'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('Rename'),
        ),
      ],
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({
    required this.icon,
    required this.label,
    this.color = AppColors.textPrimary,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: 10),
        Text(label),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.playlist,
    required this.songs,
    required this.owner,
    required this.onPlay,
    required this.onShuffle,
    required this.onAddSongs,
  });

  final Playlist playlist;
  final List<Song> songs;
  final String owner;
  final VoidCallback onPlay;
  final VoidCallback onShuffle;
  final VoidCallback onAddSongs;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final duration = songs.fold(
      Duration.zero,
      (total, song) => total + song.duration,
    );

    return Column(
      children: [
        const SizedBox(height: 4),
        SizedBox(
          width: 160,
          height: 160,
          child: PlaylistCover(
            coverUrl: playlist.coverUrl,
            songs: songs,
            borderRadius: BorderRadius.circular(24),
            placeholderIconSize: 44,
          ),
        ),
        const SizedBox(height: 18),
        Text(
          playlist.name,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: textTheme.headlineMedium?.copyWith(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.w700,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'By $owner · ${_songCount(songs.length)}',
          textAlign: TextAlign.center,
          style: textTheme.bodyMedium,
        ),
        if (songs.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            _formatTotalDuration(duration),
            textAlign: TextAlign.center,
            style: textTheme.bodySmall?.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              AccentPlayButton(size: 56, onPressed: onPlay),
              OutlinedButton.icon(
                onPressed: onShuffle,
                icon: const Icon(Icons.shuffle_rounded, size: 20),
                label: const Text('Shuffle'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.textPrimary,
                  side: const BorderSide(color: AppColors.outline),
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 12,
                  ),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 18),
        Row(
          children: [
            Text(
              'Songs',
              style: textTheme.titleLarge?.copyWith(
                color: AppColors.textPrimary,
              ),
            ),
            const Spacer(),
            if (songs.isNotEmpty)
              Text('${songs.length}', style: textTheme.bodySmall),
          ],
        ),
        const SizedBox(height: 4),
      ],
    );
  }
}

class _PlaylistFooter extends StatelessWidget {
  const _PlaylistFooter({
    required this.loading,
    required this.error,
    required this.onRetry,
    required this.onAddSongs,
  });

  final bool loading;
  final bool error;
  final VoidCallback onRetry;
  final VoidCallback onAddSongs;

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const SongListSkeleton(
        itemCount: 3,
        shrinkWrap: true,
        padding: EdgeInsets.fromLTRB(20, 4, 20, 20),
      );
    }

    final textTheme = Theme.of(context).textTheme;

    if (error) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
        child: Column(
          children: [
            const Icon(
              Icons.cloud_off_rounded,
              size: 54,
              color: AppColors.textSecondary,
            ),
            const SizedBox(height: 14),
            Text('Could not load songs', style: textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              'Please try again.',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium,
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
      child: Column(
        children: [
          const Icon(
            Icons.music_note_rounded,
            size: 54,
            color: AppColors.textSecondary,
          ),
          const SizedBox(height: 14),
          Text('No songs yet', style: textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
            'Add songs from YouTube search to build this playlist.',
            textAlign: TextAlign.center,
            style: textTheme.bodyMedium,
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: onAddSongs,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add songs'),
          ),
        ],
      ),
    );
  }
}

class _PlaylistSkeleton extends StatelessWidget {
  const _PlaylistSkeleton();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Playlist')),
      body: const SongListSkeleton(itemCount: 8),
    );
  }
}

class _PlaylistLoadError extends StatelessWidget {
  const _PlaylistLoadError({required this.onBack, required this.onRetry});

  final VoidCallback onBack;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: onBack,
        ),
        title: const Text('Playlist'),
      ),
      body: CenteredScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.cloud_off_rounded,
              size: 56,
              color: AppColors.textSecondary,
            ),
            const SizedBox(height: 16),
            Text('Could not load playlist', style: textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              'Please try again.',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium,
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

class _MissingPlaylist extends StatelessWidget {
  const _MissingPlaylist({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: onBack,
        ),
        title: const Text('Playlist'),
      ),
      body: CenteredScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.playlist_remove_rounded,
              size: 56,
              color: AppColors.textSecondary,
            ),
            const SizedBox(height: 16),
            Text('Playlist not found', style: textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              'It may have been deleted.',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }
}

String _ownerName(String? raw) {
  final trimmed = raw?.trim() ?? '';
  return trimmed.isEmpty ? 'You' : trimmed;
}

String _songCount(int count) {
  return count == 1 ? '1 song' : '$count songs';
}

String _formatTotalDuration(Duration duration) {
  final totalMinutes = duration.inMinutes;
  if (totalMinutes < 60) return '$totalMinutes min';

  final hours = totalMinutes ~/ 60;
  final minutes = totalMinutes % 60;
  return minutes == 0 ? '$hours hr' : '$hours hr $minutes min';
}
