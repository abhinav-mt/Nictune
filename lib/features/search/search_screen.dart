import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/likes_providers.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/song.dart';
import '../../shared/widgets/centered_scroll_view.dart';
import '../../shared/widgets/song_actions.dart';
import '../../shared/widgets/song_tile.dart';
import '../player/player_provider.dart';
import '../library/add_to_playlist_sheet.dart';
import 'search_provider.dart';

/// Search tab: debounced YouTube search with locally stored recent queries.
class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen>
    with WidgetsBindingObserver {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  bool _keyboardVisible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // The provider is not auto-disposed, so the query survives tab switches.
    _controller.text = ref.read(searchProvider).query;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    // Read the view directly: the shell Scaffold removes bottom view insets
    // before this screen builds, so MediaQuery here reports zero.
    final keyboardVisible = View.of(context).viewInsets.bottom > 0;
    if (_keyboardVisible && !keyboardVisible && _focusNode.hasFocus) {
      // Android consumes the first back press to hide the keyboard. If that
      // leaves the field focused, the next back would only unfocus it; drop
      // focus here so the following back returns to Home.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _focusNode.hasFocus) _focusNode.unfocus();
      });
    }
    _keyboardVisible = keyboardVisible;
  }

  @override
  Widget build(BuildContext context) {
    final search = ref.watch(searchProvider);
    // Only the current song id affects the list; ignore position/loading ticks.
    final currentSongId = ref.watch(
      playerProvider.select((player) => player.song?.id),
    );

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
              child: TextField(
                controller: _controller,
                focusNode: _focusNode,
                textInputAction: TextInputAction.search,
                keyboardType: TextInputType.text,
                autocorrect: false,
                style: Theme.of(
                  context,
                ).textTheme.bodyLarge?.copyWith(color: AppColors.textPrimary),
                onChanged: ref.read(searchProvider.notifier).onQueryChanged,
                onSubmitted: (value) {
                  _focusNode.unfocus();
                  unawaited(ref.read(searchProvider.notifier).submit(value));
                },
                decoration: InputDecoration(
                  hintText: 'Search songs, artists...',
                  hintStyle: Theme.of(context).textTheme.bodyMedium,
                  filled: true,
                  fillColor: AppColors.surface,
                  contentPadding: const EdgeInsets.symmetric(vertical: 14),
                  prefixIcon: const Icon(
                    Icons.search_rounded,
                    color: AppColors.textSecondary,
                  ),
                  suffixIcon: search.hasQuery
                      ? IconButton(
                          tooltip: 'Clear search',
                          onPressed: _clear,
                          icon: const Icon(
                            Icons.close_rounded,
                            color: AppColors.textSecondary,
                          ),
                        )
                      : null,
                  border: _fieldBorder(AppColors.outline),
                  enabledBorder: _fieldBorder(Colors.transparent),
                  focusedBorder: _fieldBorder(
                    AppColors.accentLime.withValues(alpha: 0.7),
                  ),
                ),
              ),
            ),
            Expanded(
              child: _SearchBody(
                search: search,
                currentSongId: currentSongId,
                onPlay: _playSong,
                onPlayNext: _playNext,
                onAddToQueue: _addToQueue,
                onToggleLike: _toggleLike,
                onRetry: () {
                  _focusNode.unfocus();
                  unawaited(ref.read(searchProvider.notifier).retry());
                },
                onRecentTap: _searchRecent,
                onRemoveRecent: (query) => unawaited(
                  ref.read(searchProvider.notifier).removeRecentSearch(query),
                ),
                onClearRecent: () => unawaited(
                  ref.read(searchProvider.notifier).clearRecentSearches(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  OutlineInputBorder _fieldBorder(Color color) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppTheme.chipRadius),
      borderSide: BorderSide(color: color, width: 1.2),
    );
  }

  void _clear() {
    _controller.clear();
    _focusNode.requestFocus();
    ref.read(searchProvider.notifier).onQueryChanged('');
  }

  void _searchRecent(String query) {
    _controller.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    _focusNode.unfocus();
    unawaited(ref.read(searchProvider.notifier).submit(query));
  }

  Future<void> _playSong(Song song) async {
    final query = ref.read(searchProvider).query;
    unawaited(ref.read(searchProvider.notifier).addRecentSearch(query));
    // History is recorded by the audio service exactly once, when playback
    // actually starts. Recording here as well produced duplicate rows.
    await ref
        .read(playerProvider.notifier)
        .playSong(song, autoplayRelated: true);
  }

  Future<void> _playNext(Song song) async {
    await ref.read(playerProvider.notifier).playNext(song);
    _showSnack('Will play next: ${song.title}');
  }

  Future<void> _addToQueue(Song song) async {
    await ref.read(playerProvider.notifier).addToQueue(song);
    _showSnack('Added to queue: ${song.title}');
  }

  Future<void> _toggleLike(Song song) async {
    final liked = await ref.read(likesControllerProvider).toggleLike(song);
    if (liked == null) return;
    _showSnack(liked ? 'Added to Liked Songs' : 'Removed from Liked Songs');
  }

  void _showSnack(String message) {
    if (!mounted) return;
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

class _SearchBody extends ConsumerWidget {
  const _SearchBody({
    required this.search,
    required this.currentSongId,
    required this.onPlay,
    required this.onPlayNext,
    required this.onAddToQueue,
    required this.onToggleLike,
    required this.onRetry,
    required this.onRecentTap,
    required this.onRemoveRecent,
    required this.onClearRecent,
  });

  final SearchState search;
  final String? currentSongId;
  final ValueChanged<Song> onPlay;
  final ValueChanged<Song> onPlayNext;
  final ValueChanged<Song> onAddToQueue;
  final ValueChanged<Song> onToggleLike;
  final VoidCallback onRetry;
  final ValueChanged<String> onRecentTap;
  final ValueChanged<String> onRemoveRecent;
  final VoidCallback onClearRecent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!search.hasQuery && search.status == SearchStatus.idle) {
      return _RecentSearches(
        searches: search.recentSearches,
        onTap: onRecentTap,
        onRemove: onRemoveRecent,
        onClearAll: onClearRecent,
      );
    }

    if (search.status == SearchStatus.loading) {
      return const _SearchSkeleton();
    }

    if (search.status == SearchStatus.failure) {
      return _SearchError(
        message: search.error ?? 'Search failed.',
        isOffline: search.isOffline,
        onRetry: onRetry,
      );
    }

    if (search.results.isEmpty) {
      return _NoResults(query: search.query.trim());
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 120),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: search.results.length,
      separatorBuilder: (context, index) => const SizedBox(height: 2),
      itemBuilder: (context, index) {
        final song = search.results[index];
        final isLiked = ref.watch(isLikedProvider(song.id)).value ?? false;

        return SongTile(
          song: song,
          isCurrent: currentSongId == song.id,
          onTapDown: (_) {
            ref.read(playerProvider.notifier).preResolve(song);
          },
          onTap: () => onPlay(song),
          onLongPress: () => showSongActionsSheet(
            context,
            isLiked: isLiked,
            onSelected: (action) => _handleAction(context, song, action),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _formatDuration(song.duration),
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: AppColors.textSecondary),
              ),
              SongActionsMenuButton(
                isLiked: isLiked,
                onSelected: (action) => _handleAction(context, song, action),
              ),
            ],
          ),
        );
      },
    );
  }

  void _handleAction(BuildContext context, Song song, SongAction action) {
    switch (action) {
      case SongAction.playNext:
        onPlayNext(song);
      case SongAction.addToQueue:
        onAddToQueue(song);
      case SongAction.addToPlaylist:
        unawaited(showAddToPlaylistSheet(context, song));
      case SongAction.toggleLike:
        onToggleLike(song);
    }
  }
}

class _RecentSearches extends StatelessWidget {
  const _RecentSearches({
    required this.searches,
    required this.onTap,
    required this.onRemove,
    required this.onClearAll,
  });

  final List<String> searches;
  final ValueChanged<String> onTap;
  final ValueChanged<String> onRemove;
  final VoidCallback onClearAll;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    if (searches.isEmpty) {
      return CenteredScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.search_rounded,
              size: 64,
              color: AppColors.textSecondary,
            ),
            const SizedBox(height: 16),
            Text('Find your next favourite', style: textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              'Search for songs and artists. Recent searches will appear here.',
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium,
            ),
          ],
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 120),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Recent searches',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.titleMedium,
              ),
            ),
            const SizedBox(width: 8),
            TextButton(onPressed: onClearAll, child: const Text('Clear all')),
          ],
        ),
        const SizedBox(height: 4),
        for (final query in searches)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Container(
              width: 38,
              height: 38,
              decoration: const BoxDecoration(
                color: AppColors.surface,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.history_rounded,
                size: 19,
                color: AppColors.textSecondary,
              ),
            ),
            title: Text(
              query,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodyLarge?.copyWith(
                color: AppColors.textPrimary,
              ),
            ),
            trailing: IconButton(
              tooltip: 'Remove recent search',
              onPressed: () => onRemove(query),
              icon: const Icon(
                Icons.close_rounded,
                size: 18,
                color: AppColors.textSecondary,
              ),
              visualDensity: VisualDensity.compact,
            ),
            onTap: () => onTap(query),
          ),
      ],
    );
  }
}

class _SearchSkeleton extends StatelessWidget {
  const _SearchSkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 120),
      physics: const NeverScrollableScrollPhysics(),
      itemCount: 7,
      separatorBuilder: (context, index) => const SizedBox(height: 14),
      itemBuilder: (context, index) => const _SkeletonRow(),
    );
  }
}

class _SkeletonRow extends StatelessWidget {
  const _SkeletonRow();

  @override
  Widget build(BuildContext context) {
    final barColor = AppColors.surfaceElevated.withValues(alpha: 0.8);

    return Opacity(
      opacity: 0.75,
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: barColor,
              borderRadius: BorderRadius.circular(AppTheme.thumbnailRadius),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FractionallySizedBox(
                  widthFactor: 0.7,
                  child: Container(
                    height: 12,
                    decoration: BoxDecoration(
                      color: barColor,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                ),
                const SizedBox(height: 9),
                FractionallySizedBox(
                  widthFactor: 0.4,
                  child: Container(
                    height: 10,
                    decoration: BoxDecoration(
                      color: barColor.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(5),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SearchError extends StatelessWidget {
  const _SearchError({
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

    return CenteredScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.cloud_off_rounded,
            size: 56,
            color: AppColors.textSecondary,
          ),
          const SizedBox(height: 16),
          Text(
            isOffline ? 'No connection' : 'Could not search',
            style: textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Text(
            isOffline
                ? 'You are offline. Check your network and try again.'
                : message,
            textAlign: TextAlign.center,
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

class _NoResults extends StatelessWidget {
  const _NoResults({required this.query});

  final String query;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return CenteredScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.search_off_rounded,
            size: 56,
            color: AppColors.textSecondary,
          ),
          const SizedBox(height: 16),
          Text('No results', style: textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
            query.isEmpty
                ? 'Try a different song or artist.'
                : 'Nothing found for "$query". Try another song or artist.',
            textAlign: TextAlign.center,
            style: textTheme.bodyMedium,
          ),
        ],
      ),
    );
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
