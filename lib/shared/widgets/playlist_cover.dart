import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../domain/models/song.dart';
import 'cover_image.dart';

/// Shared playlist artwork.
///
/// Uses [coverUrl] when available, then a 2x2 mosaic of the first four
/// [songs] thumbnails, and finally a music-note placeholder.
class PlaylistCover extends StatelessWidget {
  const PlaylistCover({
    super.key,
    this.coverUrl,
    this.songs = const [],
    this.borderRadius,
    this.placeholderIconSize = 22,
  });

  final String? coverUrl;
  final List<Song> songs;
  final BorderRadius? borderRadius;
  final double placeholderIconSize;

  @override
  Widget build(BuildContext context) {
    final url = coverUrl;
    final Widget image;
    if (url != null && url.isNotEmpty) {
      image = CoverImage(url: url, placeholderIconSize: placeholderIconSize);
    } else if (songs.isNotEmpty) {
      image = _PlaylistMosaic(
        songs: songs,
        placeholderIconSize: placeholderIconSize,
      );
    } else {
      image = CoverImage(url: '', placeholderIconSize: placeholderIconSize);
    }

    final radius = borderRadius;
    if (radius == null) return image;
    return ClipRRect(borderRadius: radius, child: image);
  }
}

class _PlaylistMosaic extends StatelessWidget {
  const _PlaylistMosaic({
    required this.songs,
    required this.placeholderIconSize,
  });

  final List<Song> songs;
  final double placeholderIconSize;

  @override
  Widget build(BuildContext context) {
    final items = songs.take(4).toList(growable: false);
    if (items.isEmpty) {
      return CoverImage(url: '', placeholderIconSize: placeholderIconSize);
    }
    if (items.length == 1) {
      return CoverImage(
        url: items.first.thumbnailUrl,
        placeholderIconSize: placeholderIconSize,
      );
    }

    return Column(
      children: [
        Expanded(
          child: Row(
            children: [
              Expanded(child: _cell(items, 0)),
              Expanded(child: _cell(items, 1)),
            ],
          ),
        ),
        Expanded(
          child: Row(
            children: [
              Expanded(child: _cell(items, 2)),
              Expanded(child: _cell(items, 3)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _cell(List<Song> items, int index) {
    if (index >= items.length) {
      return const ColoredBox(color: AppColors.surfaceElevated);
    }
    return CoverImage(
      url: items[index].thumbnailUrl,
      placeholderIconSize: placeholderIconSize * 0.55,
    );
  }
}
