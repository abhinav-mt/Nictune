import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/routing/app_routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/models/song.dart';
import '../player_provider.dart';

/// Persistent mini player shown above the floating navigation bar.
///
/// It collapses to zero height when no song is loaded and animates in/out as
/// the current song changes.
class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Only the song identity drives the outer player/height animation and
    // artwork. Position ticks must not rebuild the whole mini player.
    final song = ref.watch(playerProvider.select((player) => player.song));

    return AnimatedSize(
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      alignment: Alignment.bottomCenter,
      child: song == null
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: _MiniPlayerSurface(song: song),
            ),
    );
  }
}

class _MiniPlayerSurface extends ConsumerWidget {
  const _MiniPlayerSurface({required this.song});

  final Song song;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textTheme = Theme.of(context).textTheme;
    final (playing, isLoading) = ref.watch(
      playerProvider.select(
        (player) => (player.playing, player.isLoading),
      ),
    );

    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: AppColors.outline.withValues(alpha: 0.6)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.push(AppRoutes.nowPlaying),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 10, 8),
              child: Row(
                children: [
                  _Artwork(url: song.thumbnailUrl),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          song.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.labelLarge?.copyWith(
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          song.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  _MiniPlayPauseButton(
                    playing: playing,
                    isLoading: isLoading,
                    onPressed: () {
                      unawaited(
                        ref.read(playerProvider.notifier).togglePlayPause(),
                      );
                    },
                  ),
                ],
              ),
            ),
            const _MiniProgressBar(),
          ],
        ),
      ),
    );
  }
}

/// Isolates the per-position rebuild to the 3 px progress line.
class _MiniProgressBar extends ConsumerWidget {
  const _MiniProgressBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(
      playerProvider.select((player) => player.progress),
    );

    return RepaintBoundary(
      child: LinearProgressIndicator(
        value: progress,
        minHeight: 3,
        backgroundColor: AppColors.outline.withValues(alpha: 0.6),
        valueColor: const AlwaysStoppedAnimation<Color>(AppColors.accentLime),
      ),
    );
  }
}

class _Artwork extends StatelessWidget {
  const _Artwork({required this.url});

  static const double _size = 48;

  final String url;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      width: _size,
      height: _size,
      color: AppColors.surfaceElevated,
      child: const Icon(
        Icons.music_note_rounded,
        size: 22,
        color: AppColors.textSecondary,
      ),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(AppTheme.thumbnailRadius),
      child: url.isEmpty
          ? placeholder
          : CachedNetworkImage(
              imageUrl: url,
              width: _size,
              height: _size,
              fit: BoxFit.cover,
              memCacheWidth: 160,
              placeholder: (context, url) => placeholder,
              errorWidget: (context, url, error) => placeholder,
            ),
    );
  }
}

class _MiniPlayPauseButton extends StatelessWidget {
  const _MiniPlayPauseButton({
    required this.playing,
    required this.isLoading,
    required this.onPressed,
  });

  final bool playing;
  final bool isLoading;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: isLoading ? 'Loading' : (playing ? 'Pause' : 'Play'),
      button: true,
      child: Material(
        color: AppColors.accentLime,
        shape: const CircleBorder(),
        child: InkWell(
          onTap: onPressed,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 40,
            height: 40,
            child: Center(
              child: isLoading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          AppColors.onAccent,
                        ),
                      ),
                    )
                  : Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      size: 24,
                      color: AppColors.onAccent,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
