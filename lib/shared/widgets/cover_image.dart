import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';

/// Displays a cover from either an `http(s)` URL or a local file path.
///
/// Falls back to a dark music-note placeholder when the image is empty or
/// cannot be loaded.
class CoverImage extends StatelessWidget {
  const CoverImage({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
    this.borderRadius,
    this.placeholderIconSize = 22,
    this.memCacheWidth = 400,
  });

  final String url;
  final BoxFit fit;
  final BorderRadius? borderRadius;
  final double placeholderIconSize;

  /// Width, in physical pixels, to decode cached artwork at. Cards display
  /// around 150 dp (roughly 400 px at 2.6x density); decoding larger originals
  /// wastes memory and slows list scrolling.
  final int? memCacheWidth;

  bool get _isNetwork =>
      url.startsWith('http://') || url.startsWith('https://');

  @override
  Widget build(BuildContext context) {
    final placeholder = _CoverPlaceholder(iconSize: placeholderIconSize);

    Widget child;
    if (url.isEmpty) {
      child = placeholder;
    } else if (_isNetwork) {
      child = CachedNetworkImage(
        imageUrl: url,
        fit: fit,
        memCacheWidth: memCacheWidth,
        placeholder: (context, url) => placeholder,
        errorWidget: (context, url, error) => placeholder,
      );
    } else {
      child = Image.file(
        File(url),
        fit: fit,
        errorBuilder: (context, error, stackTrace) => placeholder,
      );
    }

    final radius = borderRadius;
    if (radius != null) {
      return ClipRRect(borderRadius: radius, child: child);
    }
    return child;
  }
}

class _CoverPlaceholder extends StatelessWidget {
  const _CoverPlaceholder({required this.iconSize});

  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.surfaceElevated,
      child: Center(
        child: Icon(
          Icons.music_note_rounded,
          size: iconSize,
          color: AppColors.textSecondary,
        ),
      ),
    );
  }
}
