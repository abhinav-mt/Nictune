import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';

/// Loading placeholder shaped like a list of [SongTile] rows.
///
/// Screens use this instead of a bare spinner so the layout does not jump from
/// a centered indicator to a full list once local or network data arrives.
class SongListSkeleton extends StatelessWidget {
  const SongListSkeleton({
    super.key,
    this.itemCount = 8,
    this.padding = const EdgeInsets.fromLTRB(12, 6, 12, 24),
    this.shrinkWrap = false,
  });

  final int itemCount;
  final EdgeInsetsGeometry padding;

  /// Use inside an existing scroll view, such as a sheet footer.
  final bool shrinkWrap;

  @override
  Widget build(BuildContext context) {
    if (shrinkWrap) {
      return Padding(
        padding: padding,
        child: Column(
          children: [
            for (var index = 0; index < itemCount; index++) ...[
              if (index != 0) const SizedBox(height: 14),
              const _SkeletonRow(),
            ],
          ],
        ),
      );
    }

    return ListView.separated(
      padding: padding,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: itemCount,
      separatorBuilder: (context, index) => const SizedBox(height: 14),
      itemBuilder: (context, index) => const _SkeletonRow(),
    );
  }
}

class _SkeletonRow extends StatelessWidget {
  const _SkeletonRow();

  @override
  Widget build(BuildContext context) {
    final barColor = AppColors.surfaceElevated.withValues(alpha: 0.8);

    return Opacity(
      opacity: 0.75,
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: barColor,
              borderRadius: BorderRadius.circular(AppTheme.thumbnailRadius),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FractionallySizedBox(
                  widthFactor: 0.7,
                  child: Container(
                    height: 12,
                    decoration: BoxDecoration(
                      color: barColor,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                ),
                const SizedBox(height: 9),
                FractionallySizedBox(
                  widthFactor: 0.4,
                  child: Container(
                    height: 10,
                    decoration: BoxDecoration(
                      color: barColor.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(5),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
