import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/song.dart';

/// Reusable song row used by the queue and other lists.
///
/// Shows a rounded thumbnail, title and artist. Optional trailing widgets,
/// a drag handle for [ReorderableListView], a remove button, and a highlighted
/// style for the currently playing song.
class SongTile extends StatelessWidget {
  const SongTile({
    super.key,
    required this.song,
    this.onTap,
    this.onTapDown,
    this.onLongPress,
    this.trailing,
    this.isCurrent = false,
    this.dragIndex,
    this.onRemove,
    this.removeTooltip = 'Remove from queue',
    this.padding = const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
  });

  final Song song;
  final VoidCallback? onTap;

  /// Fired as soon as the row is pressed so stream resolution can begin before
  /// the tap completes.
  final GestureTapDownCallback? onTapDown;
  final VoidCallback? onLongPress;

  /// Extra widget shown at the end of the row, before the built-in controls.
  final Widget? trailing;

  /// Highlights the row with the lime accent and shows a playing indicator.
  final bool isCurrent;

  /// When set, a drag handle is shown that reorders the item at this index.
  final int? dragIndex;

  /// When set, a small remove button is shown.
  final VoidCallback? onRemove;

  final String removeTooltip;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final radius = BorderRadius.circular(16);

    final tail = <Widget>[
      if (trailing != null) trailing!,
      if (isCurrent) const _PlayingIndicator(),
      if (onRemove != null)
        IconButton(
          tooltip: removeTooltip,
          onPressed: onRemove,
          icon: const Icon(Icons.close_rounded),
          iconSize: 20,
          color: AppColors.textSecondary,
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints.tightFor(width: 36, height: 36),
          padding: EdgeInsets.zero,
        ),
      if (dragIndex != null)
        ReorderableDragStartListener(
          index: dragIndex!,
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 6),
            child: Icon(
              Icons.drag_handle_rounded,
              size: 22,
              color: AppColors.textSecondary,
            ),
          ),
        ),
    ];

    return Material(
      color: isCurrent
          ? AppColors.accentLime.withValues(alpha: 0.10)
          : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: isCurrent
            ? BorderSide(color: AppColors.accentLime.withValues(alpha: 0.35))
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onTapDown: onTapDown,
        onLongPress: onLongPress,
        child: Padding(
          padding: padding,
          child: Row(
            children: [
              _Thumbnail(url: song.thumbnailUrl),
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
                        color: isCurrent
                            ? AppColors.accentLime
                            : AppColors.textPrimary,
                        fontWeight: isCurrent
                            ? FontWeight.w700
                            : FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      song.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (tail.isNotEmpty) const SizedBox(width: 8),
              ...tail,
            ],
          ),
        ),
      ),
    );
  }
}

class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.url});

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

class _PlayingIndicator extends StatelessWidget {
  const _PlayingIndicator();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: 4),
      child: Icon(
        Icons.graphic_eq_rounded,
        size: 22,
        color: AppColors.accentLime,
      ),
    );
  }
}
