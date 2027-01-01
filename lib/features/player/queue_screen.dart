import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers/likes_providers.dart';
import '../../core/routing/app_routes.dart';
import '../../core/theme/app_colors.dart';
import '../../domain/models/app_settings.dart';
import '../../domain/models/song.dart';
import '../../shared/widgets/centered_scroll_view.dart';
import '../../shared/widgets/gradient_background.dart';
import '../../shared/widgets/song_actions.dart';
import '../../shared/widgets/song_tile.dart';
import '../library/add_to_playlist_sheet.dart';
import 'player_provider.dart';

/// Full-screen queue opened from Now Playing.
///
/// The current song stays fixed at the top; only "Next up" is reorderable.
class QueueScreen extends ConsumerWidget {
  const QueueScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Position ticks fire many times per second; only queue/transport changes
    // should rebuild this screen.
    final (
      song,
      queue,
      currentIndex,
      shuffle,
      repeatMode,
      autoplayIds,
      preparing,
    ) = ref.watch(
      playerProvider.select(
        (player) => (
          player.song,
          player.queue,
          player.currentIndex,
          player.shuffle,
          player.repeatMode,
          player.autoplayIds,
          player.preparing,
        ),
      ),
    );
    final upcomingStart = currentIndex + 1;
    final upcoming =
        song != null && upcomingStart >= 0 && upcomingStart <= queue.length
        ? queue.sublist(upcomingStart)
        : const <Song>[];

    return GradientBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Column(
            children: [
              _TopBar(
                onClose: () => _close(context),
                onClearQueue: upcoming.isEmpty
                    ? null
                    : () => _clearQueue(context, ref, upcoming.length),
              ),
              if (song != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 2, 20, 2),
                  child: Row(
                    children: [
                      Expanded(
                        child: _QueueToggle(
                          icon: Icons.shuffle_rounded,
                          label: shuffle ? 'Shuffle on' : 'Shuffle',
                          active: shuffle,
                          onTap: () {
                            unawaited(
                              ref.read(playerProvider.notifier).toggleShuffle(),
                            );
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _QueueToggle(
                          icon: repeatMode == RepeatMode.one
                              ? Icons.repeat_one_rounded
                              : Icons.repeat_rounded,
                          label: switch (repeatMode) {
                            RepeatMode.off => 'Repeat',
                            RepeatMode.all => 'All',
                            RepeatMode.one => 'One',
                          },
                          active: repeatMode != RepeatMode.off,
                          onTap: () {
                            unawaited(
                              ref
                                  .read(playerProvider.notifier)
                                  .cycleRepeatMode(),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: song == null
                    ? const _EmptyQueue()
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                            child: Text(
                              'Now playing',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(color: AppColors.textPrimary),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                            child: _CurrentSongTile(
                              song: song,
                              onAction: (actionContext, actionSong, action) =>
                                  _handleSongAction(
                                    actionContext,
                                    ref,
                                    actionSong,
                                    action,
                                  ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Next up',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleLarge
                                        ?.copyWith(
                                          color: AppColors.textPrimary,
                                        ),
                                  ),
                                ),
                                if (upcoming.isNotEmpty) ...[
                                  const SizedBox(width: 12),
                                  Flexible(
                                    child: Text(
                                      '${upcoming.length} song'
                                      '${upcoming.length == 1 ? '' : 's'}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.end,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: AppColors.textSecondary,
                                          ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          Expanded(
                            child: upcoming.isEmpty
                                ? (preparing
                                      ? const _LoadingUpcoming()
                                      : const _EmptyUpcoming())
                                : _UpcomingList(
                                    songs: upcoming,
                                    nextUpStart: upcomingStart,
                                    autoplayIds: autoplayIds,
                                    onAction: (context, song, action) =>
                                        _handleSongAction(
                                          context,
                                          ref,
                                          song,
                                          action,
                                        ),
                                  ),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _clearQueue(BuildContext context, WidgetRef ref, int count) {
    unawaited(ref.read(playerProvider.notifier).clearUpcoming());
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(count == 1 ? 'Cleared 1 song' : 'Cleared $count songs'),
          behavior: SnackBarBehavior.floating,
        ),
      );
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

  void _close(BuildContext context) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(AppRoutes.home);
    }
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.onClose, required this.onClearQueue});

  final VoidCallback onClose;
  final VoidCallback? onClearQueue;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
      child: Row(
        children: [
          _RoundButton(
            icon: Icons.close_rounded,
            tooltip: 'Close queue',
            onPressed: onClose,
          ),
          Expanded(
            child: Center(
              child: Text(
                'Queue',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: AppColors.textPrimary,
                  letterSpacing: 0.4,
                ),
              ),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Queue options',
            useRootNavigator: true,
            color: AppColors.surfaceElevated,
            elevation: 8,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            onSelected: (value) {
              if (value == 'clear') onClearQueue?.call();
            },
            itemBuilder: (context) => [
              PopupMenuItem<String>(
                value: 'clear',
                enabled: onClearQueue != null,
                child: const Row(
                  children: [
                    Icon(
                      Icons.playlist_remove_rounded,
                      size: 20,
                      color: AppColors.textPrimary,
                    ),
                    SizedBox(width: 10),
                    Text('Clear queue'),
                  ],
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
                Icons.more_horiz_rounded,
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

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      shape: const CircleBorder(),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, size: 22, color: AppColors.textPrimary),
        constraints: const BoxConstraints.tightFor(width: 44, height: 44),
        padding: EdgeInsets.zero,
      ),
    );
  }
}

class _QueueToggle extends StatelessWidget {
  const _QueueToggle({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final foreground = active ? AppColors.onAccent : AppColors.textPrimary;
    final style = Theme.of(context).textTheme.labelMedium?.copyWith(
      color: foreground,
      fontWeight: FontWeight.w600,
    );

    return Semantics(
      button: true,
      selected: active,
      label: label,
      child: Material(
        color: active ? AppColors.accentLime : AppColors.surface,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 18, color: foreground),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CurrentSongTile extends ConsumerWidget {
  const _CurrentSongTile({required this.song, required this.onAction});

  final Song song;
  final void Function(BuildContext, Song, SongAction) onAction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isLiked = ref.watch(isLikedProvider(song.id)).value ?? false;

    return SongTile(
      song: song,
      isCurrent: true,
      onLongPress: () => showSongActionsSheet(
        context,
        isLiked: isLiked,
        onSelected: (action) => onAction(context, song, action),
      ),
      trailing: SongActionsMenuButton(
        isLiked: isLiked,
        onSelected: (action) => onAction(context, song, action),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    );
  }
}

class _UpcomingList extends ConsumerWidget {
  const _UpcomingList({
    required this.songs,
    required this.nextUpStart,
    required this.autoplayIds,
    required this.onAction,
  });

  final List<Song> songs;
  final int nextUpStart;
  final Set<String> autoplayIds;
  final void Function(BuildContext, Song, SongAction) onAction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final firstAutoplayIndex = songs.indexWhere(
      (song) => autoplayIds.contains(song.id),
    );

    return ReorderableListView.builder(
      buildDefaultDragHandles: false,
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 24),
      itemCount: songs.length,
      proxyDecorator: (child, index, animation) {
        return Material(color: Colors.transparent, child: child);
      },
      onReorder: (oldIndex, newIndex) {
        var target = newIndex;
        if (target > oldIndex) target -= 1;
        if (target == oldIndex) return;

        final absoluteOld = nextUpStart + oldIndex;
        final absoluteNew = nextUpStart + target;
        unawaited(
          ref
              .read(playerProvider.notifier)
              .reorderQueue(absoluteOld, absoluteNew),
        );
      },
      itemBuilder: (context, index) {
        final song = songs[index];
        final absoluteIndex = nextUpStart + index;
        final showAutoplayLabel = index == firstAutoplayIndex;
        final isLiked = ref.watch(isLikedProvider(song.id)).value ?? false;

        return Column(
          key: ValueKey('queue-item-$absoluteIndex-${song.id}'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showAutoplayLabel) const _AutoplayLabel(),
            Dismissible(
              key: ValueKey('queue-dismiss-$absoluteIndex-${song.id}'),
              direction: DismissDirection.endToStart,
              background: Container(
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.only(right: 22),
                decoration: BoxDecoration(
                  color: AppColors.error.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Icon(
                  Icons.delete_outline_rounded,
                  color: AppColors.error,
                ),
              ),
              onDismissed: (_) => _remove(
                context,
                ref,
                absoluteIndex: absoluteIndex,
                song: song,
              ),
              child: SongTile(
                song: song,
                dragIndex: index,
                onTapDown: (_) {
                  ref.read(playerProvider.notifier).preResolve(song);
                },
                onTap: () {
                  unawaited(
                    ref.read(playerProvider.notifier).jumpTo(absoluteIndex),
                  );
                },
                onLongPress: () => showSongActionsSheet(
                  context,
                  isLiked: isLiked,
                  onSelected: (action) => onAction(context, song, action),
                ),
                onRemove: () => _remove(
                  context,
                  ref,
                  absoluteIndex: absoluteIndex,
                  song: song,
                ),
                trailing: SongActionsMenuButton(
                  isLiked: isLiked,
                  onSelected: (action) => onAction(context, song, action),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  void _remove(
    BuildContext context,
    WidgetRef ref, {
    required int absoluteIndex,
    required Song song,
  }) {
    final wasAutoplay = autoplayIds.contains(song.id);
    unawaited(ref.read(playerProvider.notifier).removeFromQueue(absoluteIndex));

    final messenger = ScaffoldMessenger.of(context);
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
                    .read(playerProvider.notifier)
                    .insertInQueue(absoluteIndex, song, autoplay: wasAutoplay),
              );
            },
          ),
        ),
      );
  }
}

class _AutoplayLabel extends StatelessWidget {
  const _AutoplayLabel();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 6),
      child: Row(
        children: [
          const Icon(
            Icons.auto_awesome_rounded,
            size: 15,
            color: AppColors.featuredLavender,
          ),
          const SizedBox(width: 6),
          Text(
            'Autoplay: similar songs',
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: AppColors.featuredLavender,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyQueue extends StatelessWidget {
  const _EmptyQueue();

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return CenteredScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.queue_music_rounded,
            size: 64,
            color: AppColors.textSecondary,
          ),
          const SizedBox(height: 16),
          Text('Your queue is empty', style: textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
            'Play a song and it will show up here with similar songs '
            'queued up next.',
            textAlign: TextAlign.center,
            style: textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
}

class _LoadingUpcoming extends StatelessWidget {
  const _LoadingUpcoming();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Row(
        children: [
          const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Finding similar songs…',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyUpcoming extends StatelessWidget {
  const _EmptyUpcoming();

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return CenteredScrollView(
      padding: const EdgeInsets.fromLTRB(32, 8, 32, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.auto_awesome_rounded,
            size: 40,
            color: AppColors.textSecondary,
          ),
          const SizedBox(height: 12),
          Text('Nothing up next', style: textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            'Autoplay will add similar songs when this one ends.',
            textAlign: TextAlign.center,
            style: textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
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
