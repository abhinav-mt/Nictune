import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:palette_generator/palette_generator.dart';

import '../../../core/theme/app_colors.dart';

/// Full-screen blurred glow derived from the current artwork's palette.
///
/// Falls back to the purple/pink/lime accent glow when the artwork is missing
/// or the palette cannot be extracted.
class NowPlayingBackground extends StatefulWidget {
  const NowPlayingBackground({
    super.key,
    required this.imageUrl,
    required this.child,
  });

  final String imageUrl;
  final Widget child;

  @override
  State<NowPlayingBackground> createState() => _NowPlayingBackgroundState();
}

class _NowPlayingBackgroundState extends State<NowPlayingBackground> {
  static const List<Color> _fallbackColors = [
    AppColors.featuredLavender,
    Color(0xFFE86FA8),
    AppColors.accentLime,
  ];

  List<Color> _colors = _fallbackColors;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _loadPalette(widget.imageUrl);
  }

  @override
  void didUpdateWidget(covariant NowPlayingBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.imageUrl != oldWidget.imageUrl) {
      _loadPalette(widget.imageUrl);
    }
  }

  Future<void> _loadPalette(String url) async {
    final request = ++_request;

    if (url.isEmpty) {
      if (mounted && !identical(_colors, _fallbackColors)) {
        setState(() => _colors = _fallbackColors);
      }
      return;
    }

    try {
      final palette = await PaletteGenerator.fromImageProvider(
        CachedNetworkImageProvider(url),
        size: const Size(120, 120),
        maximumColorCount: 8,
      );
      if (!mounted || request != _request) return;
      setState(() => _colors = _extractColors(palette));
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() => _colors = _fallbackColors);
    }
  }

  List<Color> _extractColors(PaletteGenerator palette) {
    final dominant = palette.dominantColor?.color;
    final vibrant = palette.vibrantColor?.color ?? palette.mutedColor?.color;
    final light =
        palette.lightVibrantColor?.color ??
        palette.lightMutedColor?.color ??
        palette.mutedColor?.color;

    final colors = <Color>[
      _soften(dominant ?? _fallbackColors[0]),
      _soften(vibrant ?? _fallbackColors[1]),
      _soften(light ?? _fallbackColors[2]),
    ];

    // If the palette is nearly monochrome, mix in the fallback accents so the
    // glow still has some variation.
    if (colors.toSet().length < 2) {
      colors[1] = _fallbackColors[1];
      colors[2] = _fallbackColors[2];
    }

    return colors;
  }

  Color _soften(Color color) {
    // Blend toward the dark background so white text stays readable.
    var softened = Color.lerp(color, AppColors.background, 0.3)!;
    if (softened.computeLuminance() > 0.4) {
      softened = Color.lerp(softened, AppColors.background, 0.3)!;
    }
    return softened;
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: AppColors.background),
        Positioned.fill(
          child: RepaintBoundary(
            child: IgnorePointer(
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 80, sigmaY: 80),
                child: Stack(
                  children: [
                    Positioned(
                      top: -90,
                      left: -90,
                      child: _Glow(size: 320, color: _colors[0]),
                    ),
                    Positioned(
                      top: 10,
                      right: -80,
                      child: _Glow(size: 280, color: _colors[1]),
                    ),
                    Positioned(
                      bottom: -40,
                      left: -70,
                      child: _Glow(size: 260, color: _colors[2]),
                    ),
                    Positioned(
                      top: 210,
                      right: -60,
                      child: _Glow(size: 220, color: _colors[1]),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        // Keep the top bar and controls readable over the glow.
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                AppColors.background.withValues(alpha: 0.35),
                Colors.transparent,
                AppColors.background.withValues(alpha: 0.55),
              ],
              stops: const [0, 0.45, 1],
            ),
          ),
        ),
        widget.child,
      ],
    );
  }
}

class _Glow extends StatelessWidget {
  const _Glow({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 700),
      curve: Curves.easeInOut,
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color.withValues(alpha: 0.5),
      ),
    );
  }
}
