import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers/likes_providers.dart';
import '../../core/routing/app_routes.dart';
import '../../core/theme/app_colors.dart';
import '../../data/youtube/home_feed_service.dart';
import '../../domain/models/song.dart';
import '../../shared/widgets/accent_play_button.dart';
import '../../shared/widgets/centered_scroll_view.dart';
import '../../shared/widgets/circular_icon_button.dart';
import '../../shared/widgets/gradient_background.dart';
import '../../shared/widgets/playlist_cover.dart';
import '../../shared/widgets/playlist_cover_card.dart';
import '../../shared/widgets/song_actions.dart';
import '../../shared/widgets/song_tile.dart';
import '../library/add_to_playlist_sheet.dart';
import '../player/player_provider.dart';
import 'home_actions.dart';
import 'home_provider.dart';

/// "Show all" view for one Home shelf.
///
/// Collection shelves use a two-column grid of the same cover cards. Song
/// shelves fall back to the read-only song list.
class HomeSeeAllScreen extends ConsumerStatefulWidget {
  const HomeSeeAllScreen({super.key, required this.shelfKey});

  final String shelfKey;

  @override
  ConsumerState<HomeSeeAllScreen> createState() => _HomeSeeAllScreenState();
}

class _HomeSeeAllScreenState extends ConsumerState<HomeSeeAllScreen> {
  String? _loadingCardKey;

  @override
  Widget build(BuildContext context) {
    final home = ref.watch(homeProvider);
    final shelf = home.shelfByKey(widget.shelfKey);

    if (shelf == null) {
      return _MissingShelf(onBack: () => _goBack(context));
    }

    return GradientBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _TopBar(title: shelf.title, onBack: () => _goBack(context)),
              Expanded(
                child: shelf.kind == HomeShelfKind.songs
                    ? _SongListBody(
                        shelf: shelf,
                        onPlay: () => _playSongs(shelf.songs),
                        onShuffle: () => _playSongs(shelf.songs, shuffle: true),
                      )
                    : _grid(shelf),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _grid(HomeShelf shelf) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const horizontalPadding = 20.0;
        const spacing = 16.0;
        final width =
            (constraints.maxWidth - horizontalPadding * 2 - spacing) / 2;
        final scaler = MediaQuery.textScalerOf(context);
        final height =
            width +
            8 +
            scaler.scale(11) * 1.25 +
            3 +
            scaler.scale(16) * 1.2 * 2 +
            4 +
            scaler.scale(12) * 1.3 +
            14;

        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            crossAxisSpacing: spacing,
            mainAxisSpacing: 20,
            childAspectRatio: width / height,
          ),
          itemCount: shelf.cards.length,
          itemBuilder: (context, index) {
            final card = shelf.cards[index];
            return PlaylistCoverCard(
              key: ValueKey('see-all-${card.key}'),
              width: width,
              title: card.title,
              subtitle: card.subtitle,
              typeLabel: card.typeLabel,
              songs: card.songs,
              coverUrl: card.coverUrl,
              isLoading: _loadingCardKey == card.key,
              onTapDown: (_) {
                if (card.singleSong && card.songs.isNotEmpty) {
                  ref
                      .read(playerProvider.notifier)
                      .preResolve(card.songs.first);
                }
              },
              onPlayTapDown: (_) {
                if (card.songs.isNotEmpty) {
                  ref
                      .read(playerProvider.notifier)
                      .preResolve(card.songs.first);
                }
              },
              onTap: () => _tapCard(card),
              onPlay: () {
                unawaited(_playCard(card));
              },
              onLongPress: () => _showCardActions(card),
            );
          },
        );
      },
    );
  }

  void _tapCard(HomeCard card) {
    if (card.singleSong) {
      unawaited(_playCard(card));
      return;
    }
    context.push(AppRoutes.homeSection(card.key));
  }

  Future<void> _playCard(HomeCard card) async {
    if (_loadingCardKey != null) return;
    setState(() => _loadingCardKey = card.key);

    try {
      if (card.singleSong) {
        if (card.songs.isNotEmpty) {
          await playHomeSong(ref, card.songs.first);
        }
        return;
      }

      final songs = await _songsForCard(card);
      if (songs.isEmpty) {
        if (mounted) showHomeSnack(context, 'Could not load this playlist');
        return;
      }
      await playHomeList(ref, songs);
    } finally {
      if (mounted) setState(() => _loadingCardKey = null);
    }
  }

  Future<void> _playSongs(List<Song> songs, {bool shuffle = false}) async {
    if (songs.isEmpty) return;
    await playHomeList(ref, songs, shuffle: shuffle);
  }

  Future<List<Song>> _songsForCard(HomeCard card) async {
    if (card.songs.isNotEmpty) return card.songs;
    if (card.sourceId == null) return const [];

    final notifier = ref.read(homeProvider.notifier);
    await notifier.ensureSectionLoaded(card.key);
    return ref.read(homeProvider).sectionByKey(card.key)?.songs ?? const [];
  }

  void _showCardActions(HomeCard card) {
    showModalBottomSheet<void>(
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
              const SizedBox(height: 10),
              ListTile(
                leading: const Icon(
                  Icons.playlist_play_rounded,
                  color: AppColors.textPrimary,
                ),
                title: const Text('Play next'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  unawaited(_applyCardAction(card, HomeListAction.playNext));
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.queue_music_rounded,
                  color: AppColors.textPrimary,
                ),
                title: const Text('Add to queue'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  unawaited(_applyCardAction(card, HomeListAction.addToQueue));
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  Future<void> _applyCardAction(HomeCard card, HomeListAction action) async {
    final songs = await _songsForCard(card);
    if (!mounted) return;
    if (songs.isEmpty) {
      showHomeSnack(context, 'Could not load this playlist');
      return;
    }

    await handleHomeListAction(ref, songs, action);
    if (!mounted) return;

    final count = songs.length;
    final label = action == HomeListAction.playNext
        ? 'Will play next'
        : 'Added to queue';
    showHomeSnack(context, '$label: $count song${count == 1 ? '' : 's'}');
  }

  void _goBack(BuildContext context) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(AppRoutes.home);
    }
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.title, required this.onBack});

  final String title;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
      child: Row(
        children: [
          Tooltip(
            message: 'Back',
            child: CircularIconButton(
              icon: Icons.arrow_back_rounded,
              onPressed: onBack,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
        ],
      ),
    );
  }
}

class _SongListBody extends ConsumerWidget {
  const _SongListBody({
    required this.shelf,
    required this.onPlay,
    required this.onShuffle,
  });

  final HomeShelf shelf;
  final VoidCallback onPlay;
  final VoidCallback onShuffle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textTheme = Theme.of(context).textTheme;
    final currentSongId = ref.watch(playerProvider).song?.id;

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 32),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
          child: Row(
            children: [
              SizedBox(
                width: 96,
                height: 96,
                child: PlaylistCover(
                  songs: shelf.songs,
                  borderRadius: BorderRadius.circular(20),
                  placeholderIconSize: 30,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${shelf.songs.length} songs',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        AccentPlayButton(size: 48, onPressed: onPlay),
                        OutlinedButton.icon(
                          onPressed: onShuffle,
                          icon: const Icon(Icons.shuffle_rounded, size: 18),
                          label: const Text('Shuffle'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.textPrimary,
                            side: const BorderSide(color: AppColors.outline),
                            shape: const StadiumBorder(),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        for (var index = 0; index < shelf.songs.length; index++)
          _SongRow(
            key: ValueKey('see-all-song-$index'),
            song: shelf.songs[index],
            songs: shelf.songs,
            index: index,
            isCurrent: shelf.songs[index].id == currentSongId,
          ),
      ],
    );
  }
}

class _SongRow extends ConsumerWidget {
  const _SongRow({
    super.key,
    required this.song,
    required this.songs,
    required this.index,
    required this.isCurrent,
  });

  final Song song;
  final List<Song> songs;
  final int index;
  final bool isCurrent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isLiked = ref.watch(isLikedProvider(song.id)).value ?? false;

    return SongTile(
      song: song,
      isCurrent: isCurrent,
      onTapDown: (_) {
        ref.read(playerProvider.notifier).preResolve(song);
      },
      onTap: () {
        unawaited(
          ref
              .read(playerProvider.notifier)
              .playSong(song, context: songs, index: index),
        );
      },
      onLongPress: () => _showActions(context, ref, isLiked),
      trailing: SongActionsMenuButton(
        isLiked: isLiked,
        onSelected: (action) => _handleAction(context, ref, action),
      ),
    );
  }

  void _showActions(BuildContext context, WidgetRef ref, bool isLiked) {
    unawaited(
      showSongActionsSheet(
        context,
        isLiked: isLiked,
        onSelected: (action) => _handleAction(context, ref, action),
      ),
    );
  }

  Future<void> _handleAction(
    BuildContext context,
    WidgetRef ref,
    SongAction action,
  ) async {
    switch (action) {
      case SongAction.playNext:
        await ref.read(playerProvider.notifier).playNext(song);
        if (!context.mounted) return;
        showHomeSnack(context, 'Will play next: ${song.title}');
      case SongAction.addToQueue:
        await ref.read(playerProvider.notifier).addToQueue(song);
        if (!context.mounted) return;
        showHomeSnack(context, 'Added to queue: ${song.title}');
      case SongAction.addToPlaylist:
        await showAddToPlaylistSheet(context, song);
      case SongAction.toggleLike:
        final liked = await ref.read(likesControllerProvider).toggleLike(song);
        if (!context.mounted || liked == null) return;
        showHomeSnack(
          context,
          liked ? 'Added to Liked Songs' : 'Removed from Liked Songs',
        );
    }
  }
}

class _MissingShelf extends StatelessWidget {
  const _MissingShelf({required this.onBack});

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
            Text('Shelf not available', style: textTheme.titleLarge),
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
