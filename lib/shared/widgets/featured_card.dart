import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../domain/models/song.dart';
import 'cover_image.dart';

/// Actions offered by the three-dot menu on a [FeaturedCard].
enum FeaturedCardAction { playNext, addToQueue }

/// Large lavender Home card with artwork, play and overflow actions.
class FeaturedCard extends StatelessWidget {
  const FeaturedCard({
    super.key,
    required this.title,
    required this.description,
    required this.onPlay,
    this.onPlayTapDown,
    this.songs = const [],
    this.onTap,
    this.onAction,
    this.width = 300,
  });

  final String title;
  final String description;
  final List<Song> songs;
  final VoidCallback onPlay;
  final GestureTapDownCallback? onPlayTapDown;
  final VoidCallback? onTap;
  final ValueChanged<FeaturedCardAction>? onAction;
  final double width;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final thumbnail = songs.isEmpty ? '' : songs.first.thumbnailUrl;

    return SizedBox(
      width: width,
      child: Material(
        color: AppColors.featuredLavender,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 10, 12, 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleMedium?.copyWith(
                                color: AppColors.onAccent,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (onAction != null)
                            PopupMenuButton<FeaturedCardAction>(
                              tooltip: 'List options',
                              useRootNavigator: true,
                              color: AppColors.surfaceElevated,
                              elevation: 8,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 38,
                                minHeight: 38,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                              icon: const Icon(
                                Icons.more_vert_rounded,
                                size: 22,
                                color: AppColors.onAccent,
                              ),
                              onSelected: onAction,
                              itemBuilder: (context) => const [
                                PopupMenuItem<FeaturedCardAction>(
                                  value: FeaturedCardAction.playNext,
                                  child: _CardMenuRow(
                                    icon: Icons.playlist_play_rounded,
                                    label: 'Play next',
                                  ),
                                ),
                                PopupMenuItem<FeaturedCardAction>(
                                  value: FeaturedCardAction.addToQueue,
                                  child: _CardMenuRow(
                                    icon: Icons.queue_music_rounded,
                                    label: 'Add to queue',
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Expanded(
                        child: Text(
                          description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            color: AppColors.onAccent.withValues(alpha: 0.72),
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Tooltip(
                        message: 'Play',
                        child: Material(
                          color: AppColors.background,
                          shape: const CircleBorder(),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: onPlay,
                            onTapDown: onPlayTapDown,
                            customBorder: const CircleBorder(),
                            child: const SizedBox(
                              width: 42,
                              height: 42,
                              child: Icon(
                                Icons.play_arrow_rounded,
                                size: 26,
                                color: AppColors.accentLime,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Center(
                  child: SizedBox(
                    width: 96,
                    height: 96,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: CoverImage(
                        url: thumbnail,
                        placeholderIconSize: 28,
                      ),
                    ),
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

class _CardMenuRow extends StatelessWidget {
  const _CardMenuRow({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 20, color: AppColors.textPrimary),
        const SizedBox(width: 10),
        Text(label),
      ],
    );
  }
}
