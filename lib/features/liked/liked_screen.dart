import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers/likes_providers.dart';
import '../../core/routing/app_routes.dart';
import '../../core/theme/app_colors.dart';
import '../../data/youtube/song_filters.dart';
import '../../domain/models/song.dart';
import '../../shared/widgets/accent_play_button.dart';
import '../../shared/widgets/centered_scroll_view.dart';
import '../../shared/widgets/gradient_background.dart';
import '../../shared/widgets/song_actions.dart';
import '../../shared/widgets/song_list_skeleton.dart';
import '../../shared/widgets/song_tile.dart';
import '../library/add_to_playlist_sheet.dart';
import '../player/player_provider.dart';

/// Liked tab: locally stored liked songs that play as one queue.
class LikedScreen extends ConsumerWidget {
  const LikedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final liked = ref.watch(likedSongsProvider);
    // Only the current song id affects the list; ignore position/loading ticks.
    final currentSongId = ref.watch(
      playerProvider.select((player) => player.song?.id),
    );
    final songs = dedupeSongs(liked.value ?? const <Song>[]);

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
                    Text(
                      'Liked Songs',
                      style: Theme.of(context).textTheme.displayLarge,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      liked.hasValue ? _songCount(songs.length) : 'Loading...',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                    if (songs.isNotEmpty) ...[
                      const SizedBox(height: 18),
                      Wrap(
                        spacing: 12,
                        runSpacing: 10,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          AccentPlayButton(
                            size: 56,
                            onPressed: () {
                              unawaited(_playAll(ref, songs, shuffle: false));
                            },
                          ),
                          OutlinedButton.icon(
                            onPressed: () {
                              unawaited(_playAll(ref, songs, shuffle: true));
                            },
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
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: liked.when(
                  loading: () => const SongListSkeleton(),
                  error: (error, stackTrace) => _LikedError(
                    onRetry: () => ref.invalidate(likedSongsProvider),
                  ),
                  data: (songs) {
                    final unique = dedupeSongs(songs);
                    if (unique.isEmpty) {
                      return const _EmptyLiked();
                    }
                    return _LikedList(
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
    WidgetRef ref,
    List<Song> songs, {
    required bool shuffle,
  }) async {
    if (songs.isEmpty) return;
    final player = ref.read(playerProvider.notifier);
    if (shuffle) {
      await player.setShuffle(true);
    }
    await player.playSong(songs.first, context: songs, index: 0);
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
        await _unlike(context, ref, song);
    }
  }

  Future<void> _unlike(BuildContext context, WidgetRef ref, Song song) async {
    await ref.read(likesControllerProvider).unlike(song);
    if (!context.mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text(
            'Removed from Liked Songs',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () {
              unawaited(ref.read(likesControllerProvider).like(song));
            },
          ),
        ),
      );
  }
}

class _LikedList extends StatelessWidget {
  const _LikedList({
    required this.songs,
    required this.currentSongId,
    required this.onPlay,
    required this.onPreResolve,
    required this.onAction,
  });

  final List<Song> songs;
  final String? currentSongId;
  final ValueChanged<int> onPlay;
  final ValueChanged<int> onPreResolve;
  final void Function(Song, SongAction) onAction;

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: songs.length,
      separatorBuilder: (context, index) => const SizedBox(height: 2),
      itemBuilder: (context, index) {
        final song = songs[index];

        return SongTile(
          song: song,
          isCurrent: currentSongId == song.id,
          onTapDown: (_) => onPreResolve(index),
          onTap: () => onPlay(index),
          onLongPress: () => showSongActionsSheet(
            context,
            isLiked: true,
            onSelected: (action) => onAction(song, action),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Unlike',
                onPressed: () => onAction(song, SongAction.toggleLike),
                icon: const Icon(
                  Icons.favorite_rounded,
                  size: 20,
                  color: AppColors.accentLime,
                ),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 36,
                  height: 36,
                ),
                padding: EdgeInsets.zero,
              ),
              SongActionsMenuButton(
                isLiked: true,
                onSelected: (action) => onAction(song, action),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _EmptyLiked extends StatelessWidget {
  const _EmptyLiked();

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return CenteredScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.favorite_border_rounded,
            size: 64,
            color: AppColors.textSecondary,
          ),
          const SizedBox(height: 16),
          Text('No liked songs yet', style: textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
            'Tap the heart on a song to keep it here for later.',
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

class _LikedError extends StatelessWidget {
  const _LikedError({required this.onRetry});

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
          Text('Could not load liked songs', style: textTheme.titleLarge),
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
