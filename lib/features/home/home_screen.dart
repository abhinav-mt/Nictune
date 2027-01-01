import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers/history_providers.dart';
import '../../core/providers/settings_providers.dart';
import '../../core/routing/app_routes.dart';
import '../../core/theme/app_colors.dart';
import '../../data/youtube/home_feed_service.dart';
import '../../data/youtube/song_filters.dart';
import '../../domain/models/song.dart';
import '../../shared/widgets/app_filter_chip.dart';
import '../../shared/widgets/circular_icon_button.dart';
import '../../shared/widgets/featured_card.dart';
import '../../shared/widgets/gradient_background.dart';
import '../../shared/widgets/playlist_cover_card.dart';
import '../player/player_provider.dart';
import 'home_actions.dart';
import 'home_provider.dart';
import 'recommendation_provider.dart';

/// Home tab: greeting, filters and Spotify-style horizontal shelves.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  String? _loadingCardKey;
  String? _loadingPersonalKey;
  Timer? _skeletonTimer;
  bool _showSkeleton = false;

  @override
  void initState() {
    super.initState();
    // Avoid a one-frame loading-skeleton flash when cached shelves arrive a
    // few milliseconds after the first frame. The skeleton only appears if the
    // loading state is still empty after this grace period (cache miss).
    _skeletonTimer = Timer(const Duration(milliseconds: 200), () {
      if (mounted) setState(() => _showSkeleton = true);
    });
  }

  @override
  void dispose() {
    _skeletonTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final home = ref.watch(homeProvider);
    final settings = ref.watch(settingsProvider);

    final rawName = settings.value?.userName.trim() ?? '';
    final userName = rawName.isEmpty ? 'there' : rawName;

    return GradientBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: RefreshIndicator(
            color: AppColors.accentLime,
            backgroundColor: AppColors.surface,
            onRefresh: () async {
              await Future.wait([
                ref.read(homeProvider.notifier).refresh(),
                ref.read(recommendationProvider.notifier).refresh(),
              ]);
            },
            child: ListView(
              // The shell already reserves space for the mini player and nav;
              // this extra padding keeps the final shelf clear of both.
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                _TopRow(
                  onProfile: () => context.push(AppRoutes.profile),
                  onSearch: () => context.go(AppRoutes.search),
                  onLiked: () => context.go(AppRoutes.liked),
                ),
                const SizedBox(height: 22),
                Text(
                  'Hi, $userName',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.displayLarge,
                ),
                const SizedBox(height: 18),
                _FilterChips(
                  selected: home.filter,
                  onSelected: ref.read(homeProvider.notifier).setFilter,
                ),
                const SizedBox(height: 24),
                ..._body(context, home),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _body(BuildContext context, HomeState home) {
    if (home.status == HomeStatus.loading && home.shelves.isEmpty) {
      // While cached shelves are being read (first ~200 ms), leave the Home
      // header visible rather than flashing a loading screen.
      return [_showSkeleton ? const _HomeSkeleton() : const SizedBox.shrink()];
    }

    if (home.status == HomeStatus.failure && home.shelves.isEmpty) {
      return [
        _HomeError(
          message: home.error ?? 'Check your connection and try again.',
          isOffline: home.isOffline,
          onRetry: () {
            unawaited(ref.read(homeProvider.notifier).retry());
          },
        ),
      ];
    }

    final shelves = home.visibleShelves;
    if (shelves.isEmpty) {
      return [
        _FilterEmpty(
          onShowAll: () {
            ref.read(homeProvider.notifier).setFilter(HomeFilter.all);
          },
        ),
      ];
    }

    final personal = home.filter == HomeFilter.all
        ? _personalShelves(context)
        : const <Widget>[];

    final children = <Widget>[];
    for (var index = 0; index < shelves.length; index++) {
      children.add(_shelf(context, shelves[index]));
      // Personal shelves sit right after "Curated & trending".
      if (index == 0) children.addAll(personal);
      if (index != shelves.length - 1) children.add(const SizedBox(height: 28));
    }
    return children;
  }

  /// Recently played and Recommended for you.
  ///
  /// History and likes only choose the seeds; neither list is rendered
  /// directly here.
  List<Widget> _personalShelves(BuildContext context) {
    final recent = dedupeSongs(
      ref.watch(recentHistoryProvider).value ?? const <Song>[],
    );
    final recommendations = ref.watch(recommendationProvider);

    final widgets = <Widget>[];

    if (recent.isNotEmpty) {
      widgets.add(const SizedBox(height: 28));
      widgets.add(
        _personalShelf(
          context,
          keyPrefix: 'recent',
          title: 'Recently played',
          songs: recent.take(10).toList(growable: false),
          onShowAll: () => context.go(AppRoutes.history),
        ),
      );
    }

    switch (recommendations.status) {
      case RecommendationStatus.loading:
        widgets.add(const SizedBox(height: 28));
        widgets.add(const _RecommendationSkeleton());
      case RecommendationStatus.ready:
        widgets.add(const SizedBox(height: 28));
        widgets.add(
          _personalShelf(
            context,
            keyPrefix: 'recommended',
            title: 'Recommended for you',
            songs: recommendations.songs,
            onPlayAll: () {
              unawaited(playHomeList(ref, recommendations.songs));
            },
          ),
        );
      case RecommendationStatus.noSeeds:
        widgets.add(const SizedBox(height: 28));
        widgets.add(const _RecommendationEmptyCard());
      case RecommendationStatus.failed:
        widgets.add(const SizedBox(height: 28));
        widgets.add(
          _RecommendationErrorCard(
            onRetry: () {
              unawaited(ref.read(recommendationProvider.notifier).retry());
            },
          ),
        );
      case RecommendationStatus.hidden:
        break;
    }

    return widgets;
  }

  Widget _personalShelf(
    BuildContext context, {
    required String keyPrefix,
    required String title,
    required List<Song> songs,
    VoidCallback? onPlayAll,
    VoidCallback? onShowAll,
  }) {
    if (songs.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            if (onShowAll != null) ...[
              const SizedBox(width: 8),
              TextButton(
                key: ValueKey('home-show-all-$keyPrefix'),
                onPressed: onShowAll,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.textSecondary,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('Show all'),
              ),
            ],
            if (onPlayAll != null) ...[
              const SizedBox(width: 8),
              TextButton(
                onPressed: onPlayAll,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.textSecondary,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('Play all'),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: _coverCardHeight(context),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            itemCount: songs.length,
            separatorBuilder: (context, index) => const SizedBox(width: 14),
            itemBuilder: (context, index) {
              final song = songs[index];
              final loadingKey = '$keyPrefix:${song.id}';
              return PlaylistCoverCard(
                key: ValueKey('home-personal-$loadingKey'),
                title: song.title,
                subtitle: song.artist,
                typeLabel: 'Song',
                songs: [song],
                coverUrl: song.thumbnailUrl,
                isLoading: _loadingPersonalKey == loadingKey,
                onTapDown: (_) {
                  ref.read(playerProvider.notifier).preResolve(song);
                },
                onPlayTapDown: (_) {
                  ref.read(playerProvider.notifier).preResolve(song);
                },
                onTap: () {
                  unawaited(_playPersonalSong(song, loadingKey));
                },
                onPlay: () {
                  unawaited(_playPersonalSong(song, loadingKey));
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _playPersonalSong(Song song, String loadingKey) async {
    if (_loadingPersonalKey != null) return;
    setState(() => _loadingPersonalKey = loadingKey);

    try {
      await playHomeSong(ref, song);
    } finally {
      if (mounted) setState(() => _loadingPersonalKey = null);
    }
  }

  Widget _shelf(BuildContext context, HomeShelf shelf) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ShelfHeader(
          title: shelf.title,
          onShowAll: () => context.push(
            shelf.kind == HomeShelfKind.songs
                ? AppRoutes.homeSection(shelf.key)
                : AppRoutes.homeSeeAll(shelf.key),
          ),
        ),
        const SizedBox(height: 12),
        switch (shelf.kind) {
          HomeShelfKind.featured => _featuredRow(context, shelf),
          HomeShelfKind.playlists ||
          HomeShelfKind.songs ||
          HomeShelfKind.charts => _coverRow(context, shelf),
        },
      ],
    );
  }

  Widget _featuredRow(BuildContext context, HomeShelf shelf) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final height = 200 + (scale - 1).clamp(0.0, 1.5) * 60;

    return SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        itemCount: shelf.cards.length,
        separatorBuilder: (context, index) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          final card = shelf.cards[index];
          return FeaturedCard(
            key: ValueKey('home-featured-${card.key}'),
            title: card.title,
            description: card.subtitle,
            songs: card.songs,
            onTap: () => context.push(AppRoutes.homeSection(card.key)),
            onPlayTapDown: (_) {
              if (card.songs.isNotEmpty) {
                ref.read(playerProvider.notifier).preResolve(card.songs.first);
              }
            },
            onPlay: () {
              unawaited(_playCard(card));
            },
            onAction: (action) {
              unawaited(_featuredAction(card, action));
            },
          );
        },
      ),
    );
  }

  Widget _coverRow(BuildContext context, HomeShelf shelf) {
    final height = _coverCardHeight(context);

    return SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        itemCount: shelf.cards.length,
        separatorBuilder: (context, index) => const SizedBox(width: 14),
        itemBuilder: (context, index) {
          final card = shelf.cards[index];
          return PlaylistCoverCard(
            key: ValueKey('home-card-${card.key}'),
            title: card.title,
            subtitle: card.subtitle,
            typeLabel: card.typeLabel,
            songs: card.songs,
            coverUrl: card.coverUrl,
            isLoading: _loadingCardKey == card.key,
            onTapDown: (_) {
              if (card.singleSong && card.songs.isNotEmpty) {
                ref.read(playerProvider.notifier).preResolve(card.songs.first);
              }
            },
            onPlayTapDown: (_) {
              if (card.songs.isNotEmpty) {
                ref.read(playerProvider.notifier).preResolve(card.songs.first);
              }
            },
            onTap: () => _tapCard(card),
            onPlay: () {
              unawaited(_playCard(card));
            },
            onLongPress: () => _showCardActions(card),
          );
        },
      ),
    );
  }

  double _coverCardHeight(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    const width = 152.0;
    final typeHeight = scaler.scale(11) * 1.25;
    final titleHeight = scaler.scale(16) * 1.2 * 2;
    final subtitleHeight = scaler.scale(12) * 1.3;
    return width + 8 + typeHeight + 3 + titleHeight + 4 + subtitleHeight + 14;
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
        final song = card.songs.isEmpty ? null : card.songs.first;
        if (song != null) await playHomeSong(ref, song);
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

  Future<List<Song>> _songsForCard(HomeCard card) async {
    if (card.songs.isNotEmpty) return card.songs;
    if (card.sourceId == null) return const [];

    final notifier = ref.read(homeProvider.notifier);
    await notifier.ensureSectionLoaded(card.key);
    return ref.read(homeProvider).sectionByKey(card.key)?.songs ?? const [];
  }

  Future<void> _featuredAction(HomeCard card, FeaturedCardAction action) async {
    final target = switch (action) {
      FeaturedCardAction.playNext => HomeListAction.playNext,
      FeaturedCardAction.addToQueue => HomeListAction.addToQueue,
    };

    await handleHomeListAction(ref, card.songs, target);
    if (!mounted) return;

    final count = card.songs.length;
    final label = action == FeaturedCardAction.playNext
        ? 'Will play next'
        : 'Added to queue';
    showHomeSnack(context, '$label: $count song${count == 1 ? '' : 's'}');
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
}

class _ShelfHeader extends StatelessWidget {
  const _ShelfHeader({required this.title, required this.onShowAll});

  final String title;
  final VoidCallback onShowAll;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.titleLarge,
          ),
        ),
        const SizedBox(width: 8),
        TextButton(
          onPressed: onShowAll,
          style: TextButton.styleFrom(
            foregroundColor: AppColors.textSecondary,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            minimumSize: const Size(0, 32),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text('Show all'),
        ),
      ],
    );
  }
}

class _TopRow extends StatelessWidget {
  const _TopRow({
    required this.onProfile,
    required this.onSearch,
    required this.onLiked,
  });

  final VoidCallback onProfile;
  final VoidCallback onSearch;
  final VoidCallback onLiked;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Tooltip(
          message: 'Profile',
          child: Material(
            color: AppColors.surface,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onProfile,
              customBorder: const CircleBorder(),
              child: const SizedBox(
                width: 44,
                height: 44,
                child: Icon(
                  Icons.person_rounded,
                  size: 24,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
          ),
        ),
        const Spacer(),
        Tooltip(
          message: 'Search',
          child: CircularIconButton(
            icon: Icons.search_rounded,
            onPressed: onSearch,
          ),
        ),
        const SizedBox(width: 10),
        Tooltip(
          message: 'Liked songs',
          child: CircularIconButton(
            icon: Icons.favorite_border_rounded,
            onPressed: onLiked,
          ),
        ),
      ],
    );
  }
}

class _FilterChips extends StatelessWidget {
  const _FilterChips({required this.selected, required this.onSelected});

  final HomeFilter selected;
  final ValueChanged<HomeFilter> onSelected;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final filter in HomeFilter.values) ...[
            AppFilterChip(
              label: filter.label,
              isSelected: selected == filter,
              onTap: () => onSelected(filter),
            ),
            if (filter != HomeFilter.values.last) const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }
}

class _HomeError extends StatelessWidget {
  const _HomeError({
    required this.message,
    required this.isOffline,
    required this.onRetry,
  });

  final String message;
  final bool isOffline;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 24, 8, 24),
      child: Column(
        children: [
          const Icon(
            Icons.cloud_off_rounded,
            size: 56,
            color: AppColors.textSecondary,
          ),
          const SizedBox(height: 16),
          Text(
            isOffline ? 'No connection' : 'Could not load Home',
            style: textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Text(
            isOffline
                ? 'You are offline. Check your network and try again.'
                : message,
            textAlign: TextAlign.center,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodyMedium,
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}

class _FilterEmpty extends StatelessWidget {
  const _FilterEmpty({required this.onShowAll});

  final VoidCallback onShowAll;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 24, 8, 24),
      child: Column(
        children: [
          const Icon(
            Icons.music_off_rounded,
            size: 52,
            color: AppColors.textSecondary,
          ),
          const SizedBox(height: 14),
          Text('Nothing in this section yet', style: textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
            'Try another filter or refresh the page.',
            textAlign: TextAlign.center,
            style: textTheme.bodyMedium,
          ),
          const SizedBox(height: 18),
          OutlinedButton(onPressed: onShowAll, child: const Text('Show all')),
        ],
      ),
    );
  }
}

class _RecommendationSkeleton extends StatelessWidget {
  const _RecommendationSkeleton();

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final cardHeight =
        152 +
        8 +
        scaler.scale(11) * 1.25 +
        3 +
        scaler.scale(16) * 1.2 * 2 +
        4 +
        scaler.scale(12) * 1.3 +
        14;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _ShimmerBox(width: 190, height: 22, radius: 8),
        const SizedBox(height: 14),
        SizedBox(
          height: cardHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: 3,
            separatorBuilder: (context, index) => const SizedBox(width: 14),
            itemBuilder: (context, index) {
              return const SizedBox(
                width: 152,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _ShimmerBox(width: 152, height: 152, radius: 20),
                    SizedBox(height: 10),
                    _ShimmerBox(width: 60, height: 10, radius: 5),
                    SizedBox(height: 6),
                    _ShimmerBox(width: 130, height: 14, radius: 6),
                    SizedBox(height: 6),
                    _ShimmerBox(width: 100, height: 10, radius: 5),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _RecommendationEmptyCard extends StatelessWidget {
  const _RecommendationEmptyCard();

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.auto_awesome_rounded,
            size: 24,
            color: AppColors.accentLime,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Recommended for you', style: textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(
                  "Play a few songs and we'll recommend more.",
                  style: textTheme.bodyMedium,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RecommendationErrorCard extends StatelessWidget {
  const _RecommendationErrorCard({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.auto_awesome_rounded,
            size: 24,
            color: AppColors.textSecondary,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Recommended for you', style: textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(
                  'Could not load recommendations right now.',
                  style: textTheme.bodyMedium,
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          TextButton(
            key: const ValueKey('recommendation-retry'),
            onPressed: onRetry,
            style: TextButton.styleFrom(
              foregroundColor: AppColors.accentLime,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}

class _HomeSkeleton extends StatelessWidget {
  const _HomeSkeleton();

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final cardHeight =
        152 +
        8 +
        scaler.scale(11) * 1.25 +
        3 +
        scaler.scale(16) * 1.2 * 2 +
        4 +
        scaler.scale(12) * 1.3 +
        14;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _ShimmerBox(width: 160, height: 22, radius: 8),
        const SizedBox(height: 14),
        SizedBox(
          height: cardHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: 3,
            separatorBuilder: (context, index) => const SizedBox(width: 14),
            itemBuilder: (context, index) {
              return const SizedBox(
                width: 152,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _ShimmerBox(width: 152, height: 152, radius: 20),
                    SizedBox(height: 10),
                    _ShimmerBox(width: 60, height: 10, radius: 5),
                    SizedBox(height: 6),
                    _ShimmerBox(width: 130, height: 14, radius: 6),
                    SizedBox(height: 6),
                    _ShimmerBox(width: 100, height: 10, radius: 5),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 28),
        const _ShimmerBox(width: 180, height: 22, radius: 8),
        const SizedBox(height: 14),
        SizedBox(
          height: cardHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: 3,
            separatorBuilder: (context, index) => const SizedBox(width: 14),
            itemBuilder: (context, index) {
              return const SizedBox(
                width: 152,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _ShimmerBox(width: 152, height: 152, radius: 20),
                    SizedBox(height: 10),
                    _ShimmerBox(width: 60, height: 10, radius: 5),
                    SizedBox(height: 6),
                    _ShimmerBox(width: 130, height: 14, radius: 6),
                    SizedBox(height: 6),
                    _ShimmerBox(width: 100, height: 10, radius: 5),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _ShimmerBox extends StatelessWidget {
  const _ShimmerBox({required this.height, required this.radius, this.width});

  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: -1.5, end: 2.5),
      duration: const Duration(milliseconds: 1400),
      curve: Curves.easeInOut,
      builder: (context, value, child) {
        return Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            gradient: LinearGradient(
              begin: Alignment(value, 0),
              end: Alignment(value + 1, 0),
              colors: const [
                AppColors.surface,
                AppColors.surfaceElevated,
                AppColors.surface,
              ],
            ),
          ),
        );
      },
    );
  }
}
