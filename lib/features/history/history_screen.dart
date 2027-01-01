import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers/history_providers.dart';
import '../../core/providers/likes_providers.dart';
import '../../core/routing/app_routes.dart';
import '../../core/theme/app_colors.dart';
import '../../data/youtube/song_filters.dart';
import '../../domain/models/song.dart';
import '../../domain/repositories/history_repository.dart';
import '../../shared/widgets/centered_scroll_view.dart';
import '../../shared/widgets/gradient_background.dart';
import '../../shared/widgets/song_actions.dart';
import '../../shared/widgets/song_list_skeleton.dart';
import '../../shared/widgets/song_tile.dart';
import '../library/add_to_playlist_sheet.dart';
import '../player/player_provider.dart';

/// History tab: every song you've played, newest first, playing as one queue.
class HistoryScreen extends ConsumerWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(historySongsProvider);
    // Only the current song id affects the list; ignore position/loading ticks.
    final currentSongId = ref.watch(
      playerProvider.select((player) => player.song?.id),
    );
    final songs = dedupeSongs(history.value ?? const <Song>[]);

    return GradientBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'History',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.displayLarge,
                          ),
                        ),
                        if (songs.isNotEmpty) ...[
                          const SizedBox(width: 12),
                          _ClearHistoryButton(
                            onPressed: () =>
                                unawaited(_confirmClear(context, ref)),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      history.hasValue
                          ? _songCount(songs.length)
                          : history.hasError
                          ? 'Could not load history'
                          : 'Loading...',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: history.when(
                  loading: () => const SongListSkeleton(),
                  error: (error, stackTrace) => _HistoryError(
                    onRetry: () => ref.invalidate(historySongsProvider),
                  ),
                  data: (songs) {
                    final unique = dedupeSongs(songs);
                    if (unique.isEmpty) {
                      return const _EmptyHistory();
                    }
                    return _HistoryList(
                      songs: unique,
                      currentSongId: currentSongId,
                      onPlay: (index) {
                        unawaited(_playFrom(ref, unique, index));
                      },
                      onPreResolve: (index) {
                        ref
                            .read(playerProvider.notifier)
                            .preResolve(unique[index]);
                      },
                      onAction: (song, action) =>
                          _handleAction(context, ref, song, action),
                      onRemoveFromHistory: (song) =>
                          unawaited(_removeFromHistory(context, ref, song)),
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

  Future<void> _playFrom(WidgetRef ref, List<Song> songs, int index) {
    if (index < 0 || index >= songs.length) return Future.value();
    return ref
        .read(playerProvider.notifier)
        .playSong(songs[index], context: songs, index: index);
  }

  Future<void> _handleAction(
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

  Future<void> _removeFromHistory(
    BuildContext context,
    WidgetRef ref,
    Song song,
  ) async {
    final controller = ref.read(historyControllerProvider);
    final removed = await controller.removeSong(song.id);
    if (!context.mounted) return;
    if (removed == null) {
      _showSnack(context, 'Could not remove from history');
      return;
    }

    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('Removed from history'),
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () {
              unawaited(_undoRemove(context, controller, removed));
            },
          ),
        ),
      );
  }

  Future<void> _undoRemove(
    BuildContext context,
    HistoryController controller,
    RemovedHistoryEntry entry,
  ) async {
    final restored = await controller.restoreEntry(entry);
    if (!context.mounted) return;
    if (!restored) _showSnack(context, 'Could not restore history');
  }

  Future<void> _confirmClear(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      barrierColor: Colors.black54,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text('Clear history?'),
        content: const Text(
          'This removes every song from your listening history. Your '
          'playlists and liked songs stay as they are.',
        ),
        actions: [
          TextButton(
            key: const ValueKey('history-clear-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const ValueKey('history-clear-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: AppColors.onAccent,
            ),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final cleared = await ref.read(historyControllerProvider).clear();
    if (!context.mounted) return;
    if (cleared) {
      ref.invalidate(historySongsProvider);
      ref.invalidate(recentHistoryProvider);
    }
    _showSnack(
      context,
      cleared ? 'History cleared' : 'Could not clear history',
    );
  }
}

class _HistoryList extends ConsumerWidget {
  const _HistoryList({
    required this.songs,
    required this.currentSongId,
    required this.onPlay,
    required this.onPreResolve,
    required this.onAction,
    required this.onRemoveFromHistory,
  });

  final List<Song> songs;
  final String? currentSongId;
  final ValueChanged<int> onPlay;
  final ValueChanged<int> onPreResolve;
  final void Function(Song, SongAction) onAction;
  final ValueChanged<Song> onRemoveFromHistory;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      itemCount: songs.length,
      separatorBuilder: (context, index) => const SizedBox(height: 2),
      itemBuilder: (context, index) {
        final song = songs[index];
        final isLiked = ref.watch(isLikedProvider(song.id)).value ?? false;

        return SongTile(
          song: song,
          isCurrent: currentSongId == song.id,
          onTapDown: (_) => onPreResolve(index),
          onTap: () => onPlay(index),
          onLongPress: () => showSongActionsSheet(
            context,
            isLiked: isLiked,
            onSelected: (action) => onAction(song, action),
            onRemoveFromHistory: () => onRemoveFromHistory(song),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                key: ValueKey('history-like-${song.id}'),
                tooltip: isLiked ? 'Unlike' : 'Like',
                onPressed: () => onAction(song, SongAction.toggleLike),
                icon: Icon(
                  isLiked
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  size: 20,
                  color: isLiked
                      ? AppColors.accentLime
                      : AppColors.textSecondary,
                ),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 36,
                  height: 36,
                ),
                padding: EdgeInsets.zero,
              ),
              SongActionsMenuButton(
                isLiked: isLiked,
                onSelected: (action) => onAction(song, action),
                onRemoveFromHistory: () => onRemoveFromHistory(song),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ClearHistoryButton extends StatelessWidget {
  const _ClearHistoryButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        key: const ValueKey('history-clear-button'),
        tooltip: 'Clear history',
        onPressed: onPressed,
        icon: const Icon(
          Icons.delete_outline_rounded,
          size: 22,
          color: AppColors.textPrimary,
        ),
        constraints: const BoxConstraints.tightFor(width: 44, height: 44),
        padding: EdgeInsets.zero,
      ),
    );
  }
}

class _EmptyHistory extends StatelessWidget {
  const _EmptyHistory();

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return CenteredScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.history_rounded,
            size: 64,
            color: AppColors.textSecondary,
          ),
          const SizedBox(height: 16),
          Text('No history yet', style: textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
            'Songs you play will show up here so you can find them again.',
            textAlign: TextAlign.center,
            style: textTheme.bodyMedium,
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: () => context.go(AppRoutes.search),
            icon: const Icon(Icons.search_rounded),
            label: const Text('Find songs'),
          ),
        ],
      ),
    );
  }
}

class _HistoryError extends StatelessWidget {
  const _HistoryError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return CenteredScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.cloud_off_rounded,
            size: 56,
            color: AppColors.textSecondary,
          ),
          const SizedBox(height: 16),
          Text('Could not load history', style: textTheme.titleLarge),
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
    );
  }
}

String _songCount(int count) {
  return count == 1 ? '1 song' : '$count songs';
}

void _showSnack(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message, maxLines: 1, overflow: TextOverflow.ellipsis),
        behavior: SnackBarBehavior.floating,
      ),
    );
}
