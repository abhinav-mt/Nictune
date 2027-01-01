import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/song.dart';
import 'playlist_cover.dart';

/// Library row for a playlist or the Liked Songs entry.
///
/// Shows a rounded cover, title, subtitle and a circular dark play button.
class PlaylistTile extends StatelessWidget {
  const PlaylistTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.onPlay,
    this.onTap,
    this.coverUrl,
    this.coverSongs = const [],
    this.cover,
  });

  final String title;
  final String subtitle;
  final VoidCallback onPlay;
  final VoidCallback? onTap;

  /// Explicit cover image, which may be a network URL or a local file path.
  final String? coverUrl;

  /// Songs used to build a 2x2 mosaic when [coverUrl] is not set.
  final List<Song> coverSongs;

  /// Optional custom cover widget, used by the Liked Songs row.
  final Widget? cover;

  static const double _coverSize = 56;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          child: Row(
            children: [
              SizedBox(
                width: _coverSize,
                height: _coverSize,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppTheme.thumbnailRadius),
                  child: _buildCover(),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelLarge?.copyWith(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Tooltip(
                message: 'Play',
                child: Material(
                  color: AppColors.surface,
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: onPlay,
                    customBorder: const CircleBorder(),
                    child: const SizedBox(
                      width: 40,
                      height: 40,
                      child: Icon(
                        Icons.play_arrow_rounded,
                        size: 24,
                        color: AppColors.accentLime,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCover() {
    if (cover != null) return cover!;
    return PlaylistCover(coverUrl: coverUrl, songs: coverSongs);
  }
}
