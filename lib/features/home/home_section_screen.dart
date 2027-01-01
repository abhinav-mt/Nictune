import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers/likes_providers.dart';
import '../../core/routing/app_routes.dart';
import '../../core/theme/app_colors.dart';
import '../../domain/models/song.dart';
import '../../shared/widgets/accent_play_button.dart';
import '../../shared/widgets/centered_scroll_view.dart';
import '../../shared/widgets/circular_icon_button.dart';
import '../../shared/widgets/gradient_background.dart';
import '../../shared/widgets/playlist_cover.dart';
import '../../shared/widgets/song_actions.dart';
import '../../shared/widgets/song_list_skeleton.dart';
import '../../shared/widgets/song_tile.dart';
import '../library/add_to_playlist_sheet.dart';
import '../player/player_provider.dart';
import 'home_provider.dart';

/// Read-only list of the songs in one Home section.
///
/// Song shelves are already loaded. Playlist and chart cards may fetch their
/// songs the first time the list is opened.
class HomeSectionScreen extends ConsumerStatefulWidget {
  const HomeSectionScreen({super.key, required this.sectionKey});

  final String sectionKey;

  @override
  ConsumerState<HomeSectionScreen> createState() => _HomeSectionScreenState();
}

class _HomeSectionScreenState extends ConsumerState<HomeSectionScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(homeProvider.notifier).ensureSectionLoaded(widget.sectionKey);
    });
  }

  @override
  void didUpdateWidget(covariant HomeSectionScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sectionKey != widget.sectionKey) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        ref.read(homeProvider.notifier).ensureSectionLoaded(widget.sectionKey);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final home = ref.watch(homeProvider);
    final section = home.sectionByKey(widget.sectionKey);
    final currentSongId = ref.watch(playerProvider).song?.id;

    if (section == null) {
      if (home.status == HomeStatus.loading) {
        return _SectionLoading(onBack: () => _goBack(context));
      }
      return _MissingSection(onBack: () => _goBack(context));
    }

    if (section.songs.isEmpty &&
        (section.isLoading || (section.isLazy && section.error == null))) {
      return _SectionLoading(onBack: () => _goBack(context));
    }

    if (section.songs.isEmpty) {
      return _SectionEmpty(
        message: section.error ?? 'No songs found in this list.',
        onBack: () => _goBack(context),
        onRetry: section.sourceId == null
            ? null
            : () {
                unawaited(
                  ref
                      .read(homeProvider.notifier)
                      .retrySection(widget.sectionKey),
                );
              },
      );
    }

    return GradientBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _TopBar(onBack: () => _goBack(context)),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 32),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                      child: _Header(
                        section: section,
                        onPlay: () {
                          unawaited(_playAll(context, ref, section.songs));
                        },
                        onShuffle: () {
                          unawaited(
                            _playAll(
                              context,
                              ref,
                              section.songs,
                              shuffle: true,
                            ),
                          );
                        },
                      ),
                    ),
                    for (var index = 0; index < section.songs.length; index++)
                      _SongRow(
                        key: ValueKey('home-section-song-$index'),
                        song: section.songs[index],
                        isCurrent: section.songs[index].id == currentSongId,
                        onTap: () {
                          unawaited(_playFrom(ref, section.songs, index));
                        },
                        onLongPress: () => showSongActionsSheet(
                          context,
                          isLiked:
                              ref
                                  .read(
                                    isLikedProvider(section.songs[index].id),
                                  )
                                  .value ??
                              false,
                          onSelected: (action) => _handleSongAction(
                            context,
                            ref,
                            section.songs[index],
                            action,
                          ),
                        ),
                        onSelected: (action) => _handleSongAction(
                          context,
                          ref,
                          section.songs[index],
                          action,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _playAll(
    BuildContext context,
    WidgetRef ref,
    List<Song> songs, {
    bool shuffle = false,
  }) async {
    if (songs.isEmpty) {
      _showSnack(context, 'No songs in this section');
      return;
    }

    final player = ref.read(playerProvider.notifier);
    if (shuffle) await player.setShuffle(true);
    await player.playSong(songs.first, context: songs, index: 0);
  }

  Future<void> _playFrom(WidgetRef ref, List<Song> songs, int index) {
    if (index < 0 || index >= songs.length) return Future.value();
    return ref
        .read(playerProvider.notifier)
        .playSong(songs[index], context: songs, index: index);
  }

  Future<void> _handleSongAction(
    BuildContext context,
    WidgetRef ref,
    Song song,
    SongAction action,
  ) async {
    switch (action) {
      case SongAction.playNext:
        await ref.read(playerProvider.notifier).playNext(song);
        if (!context.mounted) return;
        _showSnack(context, 'Will play next: ${song.title}');
      case SongAction.addToQueue:
        await ref.read(playerProvider.notifier).addToQueue(song);
        if (!context.mounted) return;
        _showSnack(context, 'Added to queue: ${song.title}');
      case SongAction.addToPlaylist:
        await showAddToPlaylistSheet(context, song);
      case SongAction.toggleLike:
        final liked = await ref.read(likesControllerProvider).toggleLike(song);
        if (!context.mounted || liked == null) return;
        _showSnack(
          context,
          liked ? 'Added to Liked Songs' : 'Removed from Liked Songs',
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

  void _showSnack(BuildContext context, String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message, maxLines: 1, overflow: TextOverflow.ellipsis),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }
}

class _SongRow extends ConsumerWidget {
  const _SongRow({
    super.key,
    required this.song,
    required this.isCurrent,
    required this.onTap,
    required this.onLongPress,
    required this.onSelected,
  });

  final Song song;
  final bool isCurrent;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final ValueChanged<SongAction> onSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isLiked = ref.watch(isLikedProvider(song.id)).value ?? false;

    return SongTile(
      song: song,
      isCurrent: isCurrent,
      onTap: onTap,
      onTapDown: (_) {
        ref.read(playerProvider.notifier).preResolve(song);
      },
      onLongPress: onLongPress,
      trailing: SongActionsMenuButton(isLiked: isLiked, onSelected: onSelected),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 2),
      child: Row(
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
                'Home',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: AppColors.textPrimary,
                  letterSpacing: 0.4,
                ),
              ),
            ),
          ),
          const SizedBox(width: 44),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.section,
    required this.onPlay,
    required this.onShuffle,
  });

  final HomeSection section;
  final VoidCallback onPlay;
  final VoidCallback onShuffle;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final songs = section.songs;

    return Column(
      children: [
        const SizedBox(height: 4),
        SizedBox(
          width: 160,
          height: 160,
          child: PlaylistCover(
            songs: songs,
            borderRadius: BorderRadius.circular(24),
            placeholderIconSize: 44,
          ),
        ),
        const SizedBox(height: 18),
        Text(
          section.title,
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
          section.subtitle,
          textAlign: TextAlign.center,
          style: textTheme.bodyMedium,
        ),
        const SizedBox(height: 18),
        Wrap(
          spacing: 12,
          runSpacing: 10,
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            AccentPlayButton(size: 56, onPressed: onPlay),
            OutlinedButton.icon(
              onPressed: onShuffle,
              icon: const Icon(Icons.shuffle_rounded, size: 20),
              label: const Text('Shuffle'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.textPrimary,
                side: const BorderSide(color: AppColors.outline),
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 12,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            Text(
              'Songs',
              style: textTheme.titleLarge?.copyWith(
                color: AppColors.textPrimary,
              ),
            ),
            const Spacer(),
            Text('${songs.length}', style: textTheme.bodySmall),
          ],
        ),
        const SizedBox(height: 4),
      ],
    );
  }
}

class _SectionLoading extends StatelessWidget {
  const _SectionLoading({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return GradientBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _TopBar(onBack: onBack),
              const Expanded(
                child: SongListSkeleton(
                  itemCount: 8,
                  padding: EdgeInsets.fromLTRB(20, 8, 20, 24),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionEmpty extends StatelessWidget {
  const _SectionEmpty({
    required this.message,
    required this.onBack,
    this.onRetry,
  });

  final String message;
  final VoidCallback onBack;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return GradientBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _TopBar(onBack: onBack),
              Expanded(
                child: CenteredScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.music_off_rounded,
                        size: 56,
                        color: AppColors.textSecondary,
                      ),
                      const SizedBox(height: 16),
                      Text('Nothing here yet', style: textTheme.titleLarge),
                      const SizedBox(height: 8),
                      Text(
                        message,
                        textAlign: TextAlign.center,
                        style: textTheme.bodyMedium,
                      ),
                      if (onRetry != null) ...[
                        const SizedBox(height: 18),
                        FilledButton.icon(
                          onPressed: onRetry,
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Try again'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MissingSection extends StatelessWidget {
  const _MissingSection({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: onBack,
        ),
        title: const Text('Home'),
      ),
      body: CenteredScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.music_off_rounded,
              size: 56,
              color: AppColors.textSecondary,
            ),
            const SizedBox(height: 16),
            Text('Section not available', style: textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              'Go back and refresh Home to load it again.',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }
}
