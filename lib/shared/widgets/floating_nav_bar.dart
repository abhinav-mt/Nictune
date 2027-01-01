import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';

/// Descriptor for a single item in [FloatingNavBar].
class FloatingNavItem {
  const FloatingNavItem({required this.label, required this.icon});

  final String label;
  final IconData icon;
}

/// Floating rounded pill bottom navigation bar with lime active indicator.
class FloatingNavBar extends StatelessWidget {
  const FloatingNavBar({
    super.key,
    required this.currentIndex,
    required this.onTap,
    this.items = defaultItems,
  });

  final int currentIndex;
  final ValueChanged<int> onTap;
  final List<FloatingNavItem> items;

  static const List<FloatingNavItem> defaultItems = [
    FloatingNavItem(label: 'Home', icon: Icons.home_rounded),
    FloatingNavItem(label: 'Search', icon: Icons.search_rounded),
    FloatingNavItem(label: 'Library', icon: Icons.library_music_rounded),
    FloatingNavItem(label: 'History', icon: Icons.history_rounded),
    FloatingNavItem(label: 'Liked', icon: Icons.favorite_rounded),
  ];

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Container(
          height: 68,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: AppColors.outline.withValues(alpha: 0.6)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.45),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              // Shrink the tap circles slightly on narrow phones so all tabs
              // fit comfortably on one row inside the pill.
              const gap = 2.0;
              final buttonSize =
                  ((constraints.maxWidth - gap * (items.length - 1)) /
                          items.length)
                      .clamp(36.0, 48.0)
                      .toDouble();
              return Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  for (var i = 0; i < items.length; i++)
                    _NavBarButton(
                      item: items[i],
                      isActive: i == currentIndex,
                      onTap: () => onTap(i),
                      size: buttonSize,
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _NavBarButton extends StatelessWidget {
  const _NavBarButton({
    required this.item,
    required this.isActive,
    required this.onTap,
    required this.size,
  });

  final FloatingNavItem item;
  final bool isActive;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: item.label,
      button: true,
      selected: isActive,
      child: Tooltip(
        message: item.label,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            customBorder: const CircleBorder(),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isActive ? AppColors.accentLime : Colors.transparent,
              ),
              child: Icon(
                item.icon,
                size: size * 0.5,
                color: isActive ? AppColors.onAccent : AppColors.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
