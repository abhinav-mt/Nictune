import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers/likes_providers.dart';
import '../../core/providers/playlist_providers.dart';
import '../../core/providers/settings_providers.dart';
import '../../core/routing/app_routes.dart';
import '../../core/theme/app_colors.dart';
import '../../domain/models/playlist.dart';
import '../../domain/models/song.dart';
import '../../shared/widgets/centered_scroll_view.dart';
import '../../shared/widgets/gradient_background.dart';
import '../../shared/widgets/playlist_tile.dart';
import '../../shared/widgets/song_tile.dart';
import '../liked/liked_route.dart';
import '../player/player_provider.dart';
import 'create_playlist_sheet.dart';

enum _LibraryFilter { all, playlists, likedSongs }

/// My Music tab: playlists, liked songs entry and playlist creation.
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  _LibraryFilter _filter = _LibraryFilter.all;

  @override
  Widget build(BuildContext context) {
    final playlistsValue = ref.watch(playlistsProvider);
    final likedValue = ref.watch(likedSongsProvider);
    final settings = ref.watch(settingsProvider);

    final playlists = playlistsValue.value ?? const <Playlist>[];
    final likedSongs = likedValue.value ?? const <Song>[];
    final owner = _ownerName(settings.value?.userName);
    final currentSongId = ref.watch(playerProvider).song?.id;

    return GradientBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'My Music',
                        style: Theme.of(context).textTheme.displayLarge,
                      ),
                    ),
                    _LibraryMenu(onCreate: _openCreateSheet),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              _FilterRow(
                selected: _filter,
                onSelected: (filter) => setState(() => _filter = filter),
              ),
              const SizedBox(height: 6),
              Expanded(
                child: _buildContent(
                  playlistsValue: playlistsValue,
                  likedValue: likedValue,
                  playlists: playlists,
                  likedSongs: likedSongs,
                  owner: owner,
                  currentSongId: currentSongId,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildContent({
    required AsyncValue<List<Playlist>> playlistsValue,
    required AsyncValue<List<Song>> likedValue,
    required List<Playlist> playlists,
    required List<Song> likedSongs,
    required String owner,
    required String? currentSongId,
  }) {
    final needsPlaylists = _filter != _LibraryFilter.likedSongs;
    final needsLiked = _filter != _LibraryFilter.playlists;

    final loading =
        (needsPlaylists &&
            playlistsValue.isLoading &&
            !playlistsValue.hasValue) ||
        (needsLiked && likedValue.isLoading && !likedValue.hasValue);
    if (loading) return const _LibrarySkeleton();

    final failed =
        (needsPlaylists &&
            playlistsValue.hasError &&
            !playlistsValue.hasValue) ||
        (needsLiked && likedValue.hasError && !likedValue.hasValue);
    if (failed) {
      return _LibraryError(
        onRetry: () {
          ref.invalidate(playlistsProvider);
          ref.invalidate(likedSongsProvider);
        },
      );
    }

    final showLiked = _filter != _LibraryFilter.playlists;
    final showPlaylists = _filter != _LibraryFilter.likedSongs;
    final children = <Widget>[];

    if (showLiked) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: PlaylistTile(
            title: 'Liked Songs',
            subtitle: 'By $owner · ${_songCount(likedSongs.length)}',
            cover: const _LikedCover(),
            onTap: () => openLikedTab(context),
            onPlay: () => unawaited(_playLiked()),
          ),
        ),
      );
    }

    if (_filter == _LibraryFilter.likedSongs) {
      for (var i = 0; i < likedSongs.length; i++) {
        final song = likedSongs[i];
        children.add(
          SongTile(
            song: song,
            isCurrent: song.id == currentSongId,
            onTapDown: (_) {
              ref.read(playerProvider.notifier).preResolve(song);
            },
            onTap: () => unawaited(_playLikedAt(i)),
          ),
        );
      }
    } else if (showPlaylists) {
      for (final playlist in playlists) {
        children.add(
          _PlaylistRow(
            playlist: playlist,
            owner: owner,
            onTap: () => context.push(AppRoutes.playlistDetail(playlist.id)),
            onPlay: () => unawaited(_playPlaylist(playlist.id)),
          ),
        );
      }
      if (playlists.isEmpty) {
        children.add(_EmptyPlaylists(onCreate: _openCreateSheet));
      }
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      children: children,
    );
  }

  Future<void> _playLiked() async {
    final songs = ref.read(likedSongsProvider).value ?? const <Song>[];
    if (songs.isEmpty) {
      _showSnack('No liked songs yet');
      return;
    }
    await ref
        .read(playerProvider.notifier)
        .playSong(songs.first, context: songs, index: 0);
  }

  Future<void> _playLikedAt(int index) async {
    final songs = ref.read(likedSongsProvider).value ?? const <Song>[];
    if (index < 0 || index >= songs.length) return;
    await ref
        .read(playerProvider.notifier)
        .playSong(songs[index], context: songs, index: index);
  }

  Future<void> _playPlaylist(String playlistId) async {
    final songs = await ref.read(playlistSongsProvider(playlistId).future);
    if (!mounted) return;

    if (songs.isEmpty) {
      _showSnack('Playlist is empty');
      return;
    }
    await ref
        .read(playerProvider.notifier)
        .playSong(songs.first, context: songs, index: 0);
  }

  Future<void> _openCreateSheet() async {
    final playlist = await showCreatePlaylistSheet(context);
    if (!mounted || playlist == null) return;
    _showSnack('Created "${playlist.name}"');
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

class _FilterRow extends StatelessWidget {
  const _FilterRow({required this.selected, required this.onSelected});

  final _LibraryFilter selected;
  final ValueChanged<_LibraryFilter> onSelected;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: [
          for (final filter in _LibraryFilter.values)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilterChip(
                label: Text(_label(filter)),
                selected: selected == filter,
                showCheckmark: false,
                onSelected: (_) => onSelected(filter),
                backgroundColor: AppColors.surface,
                selectedColor: AppColors.accentLime,
                side: BorderSide.none,
                shape: const StadiumBorder(),
                labelStyle: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: selected == filter
                      ? AppColors.onAccent
                      : AppColors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _label(_LibraryFilter filter) {
    return switch (filter) {
      _LibraryFilter.all => 'All',
      _LibraryFilter.playlists => 'Playlists',
      _LibraryFilter.likedSongs => 'Liked Songs',
    };
  }
}

class _LibraryMenu extends StatelessWidget {
  const _LibraryMenu({required this.onCreate});

  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'Library options',
      useRootNavigator: true,
      color: AppColors.surfaceElevated,
      elevation: 8,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      onSelected: (value) {
        if (value == 'create') onCreate();
      },
      itemBuilder: (context) => const [
        PopupMenuItem<String>(
          value: 'create',
          child: Row(
            children: [
              Icon(
                Icons.playlist_add_rounded,
                size: 20,
                color: AppColors.textPrimary,
              ),
              SizedBox(width: 10),
              Text('Create playlist'),
            ],
          ),
        ),
      ],
      child: Container(
        width: 44,
        height: 44,
        decoration: const BoxDecoration(
          color: AppColors.surface,
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.more_vert_rounded,
          size: 22,
          color: AppColors.textPrimary,
        ),
      ),
    );
  }
}

class _PlaylistRow extends ConsumerWidget {
  const _PlaylistRow({
    required this.playlist,
    required this.owner,
    required this.onTap,
    required this.onPlay,
  });

  final Playlist playlist;
  final String owner;
  final VoidCallback onTap;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final songs =
        ref.watch(playlistSongsProvider(playlist.id)).value ?? const <Song>[];

    return PlaylistTile(
      title: playlist.name,
      subtitle: 'By $owner · ${_songCount(playlist.songIds.length)}',
      coverUrl: playlist.coverUrl,
      coverSongs: songs.take(4).toList(growable: false),
      onTap: onTap,
      onPlay: onPlay,
    );
  }
}

class _LikedCover extends StatelessWidget {
  const _LikedCover();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.accentLime, AppColors.featuredLavender],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.favorite_rounded,
          size: 28,
          color: AppColors.onAccent,
        ),
      ),
    );
  }
}

class _EmptyPlaylists extends StatelessWidget {
  const _EmptyPlaylists({required this.onCreate});

  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 44, 20, 24),
      child: Column(
        children: [
          const Icon(
            Icons.playlist_add_rounded,
            size: 58,
            color: AppColors.textSecondary,
          ),
          const SizedBox(height: 16),
          Text('No playlists yet', style: textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
            'Create a playlist to collect the songs you love.',
            textAlign: TextAlign.center,
            style: textTheme.bodyMedium,
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: onCreate,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Create playlist'),
          ),
        ],
      ),
    );
  }
}

class _LibrarySkeleton extends StatelessWidget {
  const _LibrarySkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      physics: const NeverScrollableScrollPhysics(),
      itemCount: 6,
      separatorBuilder: (context, index) => const SizedBox(height: 16),
      itemBuilder: (context, index) => const _SkeletonRow(),
    );
  }
}

class _SkeletonRow extends StatelessWidget {
  const _SkeletonRow();

  @override
  Widget build(BuildContext context) {
    final color = AppColors.surfaceElevated.withValues(alpha: 0.8);

    return Opacity(
      opacity: 0.75,
      child: Row(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FractionallySizedBox(
                  widthFactor: 0.6,
                  child: Container(
                    height: 12,
                    decoration: BoxDecoration(
                      color: color,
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
                      color: color.withValues(alpha: 0.6),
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

class _LibraryError extends StatelessWidget {
  const _LibraryError({required this.onRetry});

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
          Text('Could not load your library', style: textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
            'Please try again.',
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

String _ownerName(String? raw) {
  final trimmed = raw?.trim() ?? '';
  return trimmed.isEmpty ? 'You' : trimmed;
}

String _songCount(int count) {
  return count == 1 ? '1 Song' : '$count Songs';
}
