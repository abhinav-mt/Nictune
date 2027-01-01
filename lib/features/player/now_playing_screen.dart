import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers/playlist_providers.dart';
import '../../core/routing/app_routes.dart';
import '../../core/theme/app_colors.dart';
import '../../domain/models/app_settings.dart';
import '../../domain/models/song.dart';
import '../../shared/widgets/accent_play_button.dart';
import '../../shared/widgets/circular_icon_button.dart';
import '../../shared/widgets/seek_bar.dart';
import '../library/saved_in_sheet.dart';
import 'player_provider.dart';
import 'widgets/now_playing_background.dart';

/// Full-screen Now Playing screen opened from the mini player.
class NowPlayingScreen extends ConsumerStatefulWidget {
  const NowPlayingScreen({super.key});

  @override
  ConsumerState<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends ConsumerState<NowPlayingScreen> {
  double _dragOffset = 0;

  void _handleVerticalDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (_dragOffset > 90 || velocity > 700) {
      _goBack(context);
    }
    _dragOffset = 0;
  }

  @override
  Widget build(BuildContext context) {
    // Only song/transport changes rebuild the screen. Position ticks are
    // isolated inside _SeekSection so the blurred background, artwork and
    // controls are not rebuilt many times per second.
    final (song, playing, isLoading, shuffle, repeatMode) = ref.watch(
      playerProvider.select(
        (player) => (
          player.song,
          player.playing,
          player.isLoading,
          player.shuffle,
          player.repeatMode,
        ),
      ),
    );

    if (song == null) {
      return _EmptyNowPlaying(onBack: () => _goBack(context));
    }

    final saved = ref.watch(isSongSavedProvider(song.id));

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragStart: (_) => _dragOffset = 0,
      onVerticalDragUpdate: (details) => _dragOffset += details.delta.dy,
      onVerticalDragEnd: _handleVerticalDragEnd,
      child: NowPlayingBackground(
        imageUrl: song.thumbnailUrl,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              child: Column(
                children: [
                  _TopBar(
                    onBack: () => _goBack(context),
                    saved: saved,
                    onOpenSavedIn: () {
                      final current = ref.read(playerProvider).song;
                      if (current == null) return;
                      unawaited(showSavedInSheet(context, current));
                    },
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final target = MediaQuery.sizeOf(context).width * 0.72;
                        final size = math.min(
                          math.min(target, constraints.maxWidth),
                          math.min(constraints.maxHeight, 420.0),
                        );
                        return Center(
                          child: _Artwork(url: song.thumbnailUrl, size: size),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 16),
                  _SongInfo(song: song),
                  const SizedBox(height: 18),
                  KeyedSubtree(
                    key: ValueKey(song.id),
                    child: const _SeekSection(),
                  ),
                  const SizedBox(height: 18),
                  _Controls(
                    playing: playing,
                    isLoading: isLoading,
                    shuffle: shuffle,
                    repeatMode: repeatMode,
                    onShuffle: () {
                      unawaited(
                        ref.read(playerProvider.notifier).toggleShuffle(),
                      );
                    },
                    onPrevious: () {
                      unawaited(ref.read(playerProvider.notifier).previous());
                    },
                    onNext: () {
                      unawaited(ref.read(playerProvider.notifier).next());
                    },
                    onRepeat: () {
                      unawaited(
                        ref.read(playerProvider.notifier).cycleRepeatMode(),
                      );
                    },
                    onQueue: () {
                      unawaited(context.push(AppRoutes.queue));
                    },
                    onPlayPause: () {
                      unawaited(
                        ref.read(playerProvider.notifier).togglePlayPause(),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.onBack,
    required this.saved,
    required this.onOpenSavedIn,
  });

  final VoidCallback onBack;
  final bool saved;
  final VoidCallback onOpenSavedIn;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Tooltip(
          message: 'Back',
          child: CircularIconButton(
            icon: Icons.arrow_back_rounded,
            onPressed: onBack,
          ),
        ),
        Expanded(
          child: Center(
            child: Text(
              'Now Playing',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: AppColors.textPrimary,
                letterSpacing: 0.4,
              ),
            ),
          ),
        ),
        Tooltip(
          message: 'Saved in',
          child: _LikeButton(saved: saved, onPressed: onOpenSavedIn),
        ),
      ],
    );
  }
}

class _LikeButton extends StatefulWidget {
  const _LikeButton({required this.saved, required this.onPressed});

  final bool saved;
  final VoidCallback onPressed;

  @override
  State<_LikeButton> createState() => _LikeButtonState();
}

class _LikeButtonState extends State<_LikeButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  );
  late final Animation<double> _scale = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween<double>(
        begin: 1,
        end: 1.28,
      ).chain(CurveTween(curve: Curves.easeOut)),
      weight: 45,
    ),
    TweenSequenceItem(
      tween: Tween<double>(
        begin: 1.28,
        end: 1,
      ).chain(CurveTween(curve: Curves.easeIn)),
      weight: 55,
    ),
  ]).animate(_controller);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _handleTap() {
    _controller.forward(from: 0);
    widget.onPressed();
  }

  @override
  Widget build(BuildContext context) {
    return ScaleTransition(
      scale: _scale,
      child: CircularIconButton(
        icon: widget.saved
            ? Icons.favorite_rounded
            : Icons.favorite_border_rounded,
        iconColor: widget.saved ? AppColors.accentLime : AppColors.textPrimary,
        onPressed: _handleTap,
      ),
    );
  }
}

class _Artwork extends StatelessWidget {
  const _Artwork({required this.url, required this.size});

  final String url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      width: size,
      height: size,
      color: AppColors.surfaceElevated,
      child: Icon(
        Icons.music_note_rounded,
        size: size * 0.28,
        color: AppColors.textSecondary,
      ),
    );

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.5),
            blurRadius: 40,
            offset: const Offset(0, 20),
          ),
        ],
      ),
      child: ClipOval(
        child: url.isEmpty
            ? placeholder
            : CachedNetworkImage(
                imageUrl: url,
                width: size,
                height: size,
                fit: BoxFit.cover,
                memCacheWidth: (size * MediaQuery.devicePixelRatioOf(context))
                    .round()
                    .clamp(300, 1024),
                placeholder: (context, url) => placeholder,
                errorWidget: (context, url, error) => placeholder,
              ),
      ),
    );
  }
}

class _SongInfo extends StatelessWidget {
  const _SongInfo({required this.song});

  final Song song;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Column(
      children: [
        Text(
          song.title,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: textTheme.headlineMedium?.copyWith(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.w700,
            height: 1.15,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          song.artist,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary),
        ),
      ],
    );
  }
}

class _SeekSection extends ConsumerWidget {
  const _SeekSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (position, duration) = ref.watch(
      playerProvider.select((player) => (player.position, player.duration)),
    );
    final textTheme = Theme.of(context).textTheme;
    final total = duration ?? Duration.zero;
    final safePosition = position > total ? total : position;
    final remaining = total - safePosition;
    final remainingLabel = total > Duration.zero
        ? '-${_formatDuration(remaining)}'
        : '--:--';

    return Column(
      children: [
        SeekBar(
          position: safePosition,
          duration: total,
          onSeek: (position) {
            unawaited(ref.read(playerProvider.notifier).seek(position));
          },
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              _formatDuration(safePosition),
              style: textTheme.bodySmall?.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
            Text(
              remainingLabel,
              style: textTheme.bodySmall?.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Controls extends StatelessWidget {
  const _Controls({
    required this.playing,
    required this.isLoading,
    required this.shuffle,
    required this.repeatMode,
    required this.onShuffle,
    required this.onPrevious,
    required this.onNext,
    required this.onRepeat,
    required this.onQueue,
    required this.onPlayPause,
  });

  final bool playing;
  final bool isLoading;
  final bool shuffle;
  final RepeatMode repeatMode;
  final VoidCallback onShuffle;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onRepeat;
  final VoidCallback onQueue;
  final VoidCallback onPlayPause;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _ControlButton(
          icon: Icons.shuffle_rounded,
          tooltip: shuffle ? 'Shuffle on' : 'Shuffle off',
          active: shuffle,
          onPressed: onShuffle,
        ),
        _ControlButton(
          icon: Icons.skip_previous_rounded,
          tooltip: 'Previous',
          onPressed: onPrevious,
        ),
        Tooltip(
          message: playing ? 'Pause' : 'Play',
          child: AccentPlayButton(
            size: 68,
            icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
            isLoading: isLoading,
            onPressed: onPlayPause,
          ),
        ),
        _ControlButton(
          icon: Icons.skip_next_rounded,
          tooltip: 'Next',
          onPressed: onNext,
        ),
        _ControlButton(
          icon: repeatMode == RepeatMode.one
              ? Icons.repeat_one_rounded
              : Icons.repeat_rounded,
          tooltip: switch (repeatMode) {
            RepeatMode.off => 'Repeat off',
            RepeatMode.all => 'Repeat all',
            RepeatMode.one => 'Repeat one',
          },
          active: repeatMode != RepeatMode.off,
          onPressed: onRepeat,
        ),
        _ControlButton(
          icon: Icons.queue_music_rounded,
          tooltip: 'Queue',
          onPressed: onQueue,
        ),
      ],
    );
  }
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(
        icon,
        size: 28,
        color: active ? AppColors.accentLime : AppColors.textPrimary,
      ),
      visualDensity: VisualDensity.compact,
    );
  }
}

class _EmptyNowPlaying extends StatelessWidget {
  const _EmptyNowPlaying({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return NowPlayingBackground(
      imageUrl: '',
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: Column(
              children: [
                Row(
                  children: [
                    Tooltip(
                      message: 'Back',
                      child: CircularIconButton(
                        icon: Icons.arrow_back_rounded,
                        onPressed: onBack,
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                const Icon(
                  Icons.music_off_rounded,
                  size: 64,
                  color: AppColors.textSecondary,
                ),
                const SizedBox(height: 16),
                Text('Nothing playing', style: textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(
                  'Pick a song to start listening.',
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium,
                ),
                const Spacer(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

void _goBack(BuildContext context) {
  if (context.canPop()) {
    context.pop();
  } else {
    context.go(AppRoutes.home);
  }
}

String _formatDuration(Duration duration) {
  final totalSeconds = duration.inSeconds;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;

  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}';
  }

  return '$minutes:${seconds.toString().padLeft(2, '0')}';
}
