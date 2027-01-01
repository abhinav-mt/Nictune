import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';

/// Actions available from a song's three-dot menu and long-press sheet.
enum SongAction { playNext, addToQueue, addToPlaylist, toggleLike }

/// Three-dot button that opens the shared song action menu.
///
/// [onRemoveFromPlaylist] adds a "Remove from this playlist" entry when set.
/// [onRemoveFromHistory] adds a "Remove from history" entry at the bottom when
/// set (History screen only).
class SongActionsMenuButton extends StatelessWidget {
  const SongActionsMenuButton({
    super.key,
    required this.isLiked,
    required this.onSelected,
    this.onRemoveFromPlaylist,
    this.onRemoveFromHistory,
    this.iconSize = 20,
  });

  final bool isLiked;
  final ValueChanged<SongAction> onSelected;
  final VoidCallback? onRemoveFromPlaylist;
  final VoidCallback? onRemoveFromHistory;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<SongAction>(
      tooltip: 'Song options',
      // Open on the root navigator so the menu and its dismiss barrier cover
      // the whole screen, including the mini player and bottom navigation bar.
      useRootNavigator: true,
      color: AppColors.surfaceElevated,
      elevation: 8,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      onSelected: onSelected,
      itemBuilder: (context) => <PopupMenuEntry<SongAction>>[
        const PopupMenuItem<SongAction>(
          value: SongAction.playNext,
          child: _MenuRow(
            icon: Icons.playlist_play_rounded,
            label: 'Play next',
          ),
        ),
        const PopupMenuItem<SongAction>(
          value: SongAction.addToQueue,
          child: _MenuRow(
            icon: Icons.queue_music_rounded,
            label: 'Add to queue',
          ),
        ),
        const PopupMenuItem<SongAction>(
          value: SongAction.addToPlaylist,
          child: _MenuRow(
            icon: Icons.playlist_add_rounded,
            label: 'Add to playlist',
          ),
        ),
        const PopupMenuDivider(color: AppColors.outline),
        PopupMenuItem<SongAction>(
          value: SongAction.toggleLike,
          child: _MenuRow(
            icon: isLiked
                ? Icons.favorite_rounded
                : Icons.favorite_border_rounded,
            label: isLiked ? 'Unlike' : 'Like',
            iconColor: isLiked ? AppColors.accentLime : AppColors.textPrimary,
          ),
        ),
        if (onRemoveFromPlaylist != null) ...[
          const PopupMenuDivider(color: AppColors.outline),
          PopupMenuItem<SongAction>(
            onTap: onRemoveFromPlaylist,
            child: const _MenuRow(
              icon: Icons.playlist_remove_rounded,
              label: 'Remove from this playlist',
              iconColor: AppColors.error,
            ),
          ),
        ],
        if (onRemoveFromHistory != null) ...[
          const PopupMenuDivider(color: AppColors.outline),
          PopupMenuItem<SongAction>(
            key: const ValueKey('remove-from-history-action'),
            onTap: onRemoveFromHistory,
            child: const _MenuRow(
              icon: Icons.delete_outline_rounded,
              label: 'Remove from history',
              iconColor: AppColors.error,
            ),
          ),
        ],
      ],
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Icon(
          Icons.more_vert_rounded,
          size: iconSize,
          color: AppColors.textSecondary,
        ),
      ),
    );
  }
}

/// Bottom-sheet version of [SongActionsMenuButton], used on long-press.
Future<void> showSongActionsSheet(
  BuildContext context, {
  required bool isLiked,
  required ValueChanged<SongAction> onSelected,
  VoidCallback? onRemoveFromPlaylist,
  VoidCallback? onRemoveFromHistory,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    barrierColor: Colors.black54,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetContext) {
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.outline,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(height: 12),
            _SheetRow(
              icon: Icons.playlist_play_rounded,
              label: 'Play next',
              onTap: () {
                Navigator.of(sheetContext).pop();
                onSelected(SongAction.playNext);
              },
            ),
            _SheetRow(
              icon: Icons.queue_music_rounded,
              label: 'Add to queue',
              onTap: () {
                Navigator.of(sheetContext).pop();
                onSelected(SongAction.addToQueue);
              },
            ),
            _SheetRow(
              icon: Icons.playlist_add_rounded,
              label: 'Add to playlist',
              onTap: () {
                Navigator.of(sheetContext).pop();
                onSelected(SongAction.addToPlaylist);
              },
            ),
            _SheetRow(
              icon: isLiked
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              label: isLiked ? 'Unlike' : 'Like',
              iconColor: isLiked ? AppColors.accentLime : AppColors.textPrimary,
              onTap: () {
                Navigator.of(sheetContext).pop();
                onSelected(SongAction.toggleLike);
              },
            ),
            if (onRemoveFromPlaylist != null)
              _SheetRow(
                icon: Icons.playlist_remove_rounded,
                label: 'Remove from this playlist',
                iconColor: AppColors.error,
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  onRemoveFromPlaylist();
                },
              ),
            if (onRemoveFromHistory != null)
              _SheetRow(
                icon: Icons.delete_outline_rounded,
                label: 'Remove from history',
                iconColor: AppColors.error,
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  onRemoveFromHistory();
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      );
    },
  );
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({
    required this.icon,
    required this.label,
    this.iconColor = AppColors.textPrimary,
  });

  final IconData icon;
  final String label;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 20, color: iconColor),
        const SizedBox(width: 10),
        Flexible(
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ],
    );
  }
}

class _SheetRow extends StatelessWidget {
  const _SheetRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.iconColor = AppColors.textPrimary,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon, color: iconColor),
      title: Text(label),
      onTap: onTap,
    );
  }
}
