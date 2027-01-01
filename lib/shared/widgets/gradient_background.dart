import 'dart:ui';

import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';

/// Ambient blurred purple, pink, and lime glow behind the top of the screen.
class GradientBackground extends StatelessWidget {
  const GradientBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(color: AppColors.background),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            top: -90,
            left: -60,
            right: -60,
            height: 320,
            child: RepaintBoundary(
              child: IgnorePointer(
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 70, sigmaY: 70),
                  child: Stack(
                    children: [
                      Positioned(
                        top: 20,
                        left: 20,
                        child: _GlowBlob(
                          size: 200,
                          color: AppColors.featuredLavender.withValues(
                            alpha: 0.35,
                          ),
                        ),
                      ),
                      Positioned(
                        top: 0,
                        right: 30,
                        child: _GlowBlob(
                          size: 180,
                          color: const Color(0xFFE86FA8).withValues(alpha: 0.25),
                        ),
                      ),
                      Positioned(
                        top: 80,
                        left: 130,
                        child: _GlowBlob(
                          size: 150,
                          color: AppColors.accentLime.withValues(alpha: 0.18),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }
}

class _GlowBlob extends StatelessWidget {
  const _GlowBlob({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
    );
  }
}
