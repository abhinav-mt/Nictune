import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../domain/models/song.dart';
import 'accent_play_button.dart';
import 'playlist_cover.dart';

/// Spotify-style cover card used by the Home shelves.
///
/// The artwork is the card: there is no heavy background. The type label, title
/// and subtitle sit directly on the page below a square cover.
class PlaylistCoverCard extends StatelessWidget {
  const PlaylistCoverCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.typeLabel,
    required this.songs,
    this.coverUrl,
    this.onTap,
    this.onTapDown,
    this.onPlay,
    this.onPlayTapDown,
    this.onLongPress,
    this.isLoading = false,
    this.width = 152,
  });

  final String title;
  final String subtitle;
  final String typeLabel;
  final List<Song> songs;
  final String? coverUrl;
  final VoidCallback? onTap;
  final GestureTapDownCallback? onTapDown;
  final VoidCallback? onPlay;
  final GestureTapDownCallback? onPlayTapDown;
  final VoidCallback? onLongPress;
  final bool isLoading;
  final double width;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return SizedBox(
      width: width,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          onTapDown: onTapDown,
          onLongPress: onLongPress,
          borderRadius: BorderRadius.circular(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              AspectRatio(
                aspectRatio: 1,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    PlaylistCover(
                      coverUrl: coverUrl,
                      songs: songs,
                      borderRadius: BorderRadius.circular(20),
                      placeholderIconSize: 34,
                    ),
                    Positioned(
                      right: 8,
                      bottom: 8,
                      child: AccentPlayButton(
                        size: 40,
                        isLoading: isLoading,
                        onPressed: onPlay ?? () {},
                        onTapDown: onPlayTapDown,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                typeLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelSmall?.copyWith(
                  color: AppColors.textSecondary,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: textTheme.titleMedium?.copyWith(
                  color: AppColors.textPrimary,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 4),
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
      ),
    );
  }
}
