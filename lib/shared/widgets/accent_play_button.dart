import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';

/// Lime circular play button with configurable size.
class AccentPlayButton extends StatelessWidget {
  const AccentPlayButton({
    super.key,
    required this.onPressed,
    this.onTapDown,
    this.size = 52,
    this.icon = Icons.play_arrow_rounded,
    this.isLoading = false,
  });

  final VoidCallback onPressed;
  final GestureTapDownCallback? onTapDown;
  final double size;
  final IconData icon;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.accentLime,
      shape: const CircleBorder(),
      child: InkWell(
        onTap: onPressed,
        onTapDown: onTapDown,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: size,
          height: size,
          child: Center(
            child: isLoading
                ? SizedBox(
                    width: size * 0.36,
                    height: size * 0.36,
                    child: const CircularProgressIndicator(
                      strokeWidth: 2.6,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        AppColors.onAccent,
                      ),
                    ),
                  )
                : Icon(icon, size: size * 0.54, color: AppColors.onAccent),
          ),
        ),
      ),
    );
  }
}
