import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/likes_providers.dart';
import '../../core/providers/playlist_providers.dart';
import '../../core/providers/storage_providers.dart';
import '../../core/theme/app_colors.dart';
import '../../domain/models/playlist.dart';
import '../../domain/models/song.dart';
import '../../shared/widgets/playlist_cover.dart';
import 'create_playlist_sheet.dart';

/// Opens the draggable "Saved in" sheet for [song].
///
/// Changes stay local to the sheet until Done; Cancel or a swipe down discards
/// them.
Future<void> showSavedInSheet(BuildContext context, Song song) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    barrierColor: Colors.black54,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (_) => SavedInSheet(song: song),
  );
}

class SavedInSheet extends ConsumerStatefulWidget {
  const SavedInSheet({super.key, required this.song});

  final Song song;

  @override
  ConsumerState<SavedInSheet> createState() => _SavedInSheetState();
}

class _SavedInSheetState extends ConsumerState<SavedInSheet> {
  final TextEditingController _searchController = TextEditingController();

  bool _ready = false;
  bool _saving = false;
  bool _initialLiked = false;
  bool _draftLiked = false;
  Set<String> _initialPlaylistIds = {};
  Set<String> _draftPlaylistIds = {};

  @override
  void initState() {
    super.initState();
    _loadCurrentSelection();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadCurrentSelection() async {
    var liked = false;
    final playlistIds = <String>{};

    try {
      liked = await ref.read(likesRepositoryProvider).isLiked(widget.song.id);
    } catch (_) {
      liked = false;
    }
    try {
      final playlists = await ref.read(playlistsProvider.future);
      for (final playlist in playlists) {
        if (playlist.songIds.contains(widget.song.id)) {
          playlistIds.add(playlist.id);
        }
      }
    } catch (_) {
      // Storage unavailable: start with nothing selected.
    }

    if (!mounted) return;
    setState(() {
      _initialLiked = liked;
      _draftLiked = liked;
      _initialPlaylistIds = {...playlistIds};
      _draftPlaylistIds = {...playlistIds};
      _ready = true;
    });
  }

  void _toggleLiked() {
    if (!_ready || _saving) return;
    setState(() => _draftLiked = !_draftLiked);
  }

  void _togglePlaylist(String playlistId) {
    if (!_ready || _saving) return;
    setState(() {
      if (!_draftPlaylistIds.remove(playlistId)) {
        _draftPlaylistIds.add(playlistId);
      }
    });
  }

  Future<void> _createAndSelect() async {
    if (!_ready || _saving) return;
    final created = await showCreatePlaylistSheet(context);
    if (created == null || !mounted) return;
    setState(() => _draftPlaylistIds.add(created.id));
  }

  Future<void> _save() async {
    if (!_ready || _saving) return;
    setState(() => _saving = true);

    final likes = ref.read(likesControllerProvider);
    final playlists = ref.read(playlistsControllerProvider);
    final pending = <Future<Object?>>[];

    if (_draftLiked != _initialLiked) {
      pending.add(
        _draftLiked ? likes.like(widget.song) : likes.unlike(widget.song),
      );
    }
    for (final playlistId in _draftPlaylistIds) {
      if (!_initialPlaylistIds.contains(playlistId)) {
        pending.add(playlists.addSong(playlistId, widget.song));
      }
    }
    for (final playlistId in _initialPlaylistIds) {
      if (!_draftPlaylistIds.contains(playlistId)) {
        pending.add(playlists.removeSong(playlistId, widget.song.id));
      }
    }

    await Future.wait(pending);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final playlistsValue = ref.watch(playlistsProvider);
    final playlists = playlistsValue.value ?? const <Playlist>[];
    final query = _searchController.text.trim().toLowerCase();
    final visiblePlaylists = query.isEmpty
        ? playlists
        : [
            for (final playlist in playlists)
              if (playlist.name.toLowerCase().contains(query)) playlist,
          ];

    return AnimatedPadding(
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: FractionallySizedBox(
        heightFactor: 0.82,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 10),
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.outline,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: _saving
                        ? null
                        : () => Navigator.of(context).pop(),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.textSecondary,
                    ),
                    child: const Text('Cancel'),
                  ),
                  TextButton(
                    key: const ValueKey('savedInDoneButton'),
                    onPressed: _ready && !_saving ? _save : null,
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.accentLime,
                      disabledForegroundColor: AppColors.textSecondary,
                    ),
                    child: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.accentLime,
                            ),
                          )
                        : const Text(
                            'Done',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 2, 12, 8),
              child: Row(
                children: [
                  Text('Saved in', style: textTheme.titleLarge),
                  const SizedBox(width: 4),
                  TextButton(
                    key: const ValueKey('savedInNewPlaylistButton'),
                    onPressed: _ready && !_saving ? _createAndSelect : null,
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.accentLime,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text(
                      'New playlist',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 2),
              child: _SavedInRow(
                title: 'Liked Songs',
                subtitle: _likedSubtitle(_draftLiked, !_ready),
                leading: const _LikedThumbnail(),
                selected: _draftLiked,
                onTap: _toggleLiked,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
              child: TextField(
                controller: _searchController,
                onChanged: (_) => setState(() {}),
                textInputAction: TextInputAction.search,
                style: textTheme.bodyLarge?.copyWith(
                  color: AppColors.textPrimary,
                ),
                decoration: InputDecoration(
                  hintText: 'Find playlist',
                  hintStyle: textTheme.bodyMedium,
                  filled: true,
                  fillColor: AppColors.background,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  prefixIcon: const Icon(
                    Icons.search_rounded,
                    color: AppColors.textSecondary,
                  ),
                  suffixIcon: _searchController.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          onPressed: () {
                            _searchController.clear();
                            setState(() {});
                          },
                          icon: const Icon(
                            Icons.close_rounded,
                            color: AppColors.textSecondary,
                          ),
                        ),
                  border: _fieldBorder(AppColors.outline),
                  enabledBorder: _fieldBorder(Colors.transparent),
                  focusedBorder: _fieldBorder(
                    AppColors.accentLime.withValues(alpha: 0.7),
                  ),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 6),
                    child: Text(
                      'My playlists',
                      style: textTheme.labelLarge?.copyWith(
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                  ..._buildPlaylistChildren(
                    textTheme,
                    playlistsValue,
                    visiblePlaylists,
                    query,
                  ),
                  const SizedBox(height: 4),
                  _NewPlaylistRow(
                    onTap: _ready && !_saving ? _createAndSelect : null,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _likedSubtitle(bool selected, bool loading) {
    if (loading) return '';
    return selected ? 'Saved' : 'Not saved';
  }

  List<Widget> _buildPlaylistChildren(
    TextTheme textTheme,
    AsyncValue<List<Playlist>> playlistsValue,
    List<Playlist> visiblePlaylists,
    String query,
  ) {
    if (playlistsValue.isLoading && !playlistsValue.hasValue) {
      return const [
        Padding(
          padding: EdgeInsets.symmetric(vertical: 24),
          child: Center(
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: AppColors.accentLime,
              ),
            ),
          ),
        ),
      ];
    }
    if (playlistsValue.hasError && !playlistsValue.hasValue) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Center(
            child: TextButton.icon(
              onPressed: () => ref.invalidate(playlistsProvider),
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
          ),
        ),
      ];
    }
    if (visiblePlaylists.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 18),
          child: Center(
            child: Text(
              query.isEmpty ? 'No playlists yet' : 'No playlists found',
              style: textTheme.bodyMedium,
            ),
          ),
        ),
      ];
    }
    return [
      for (final playlist in visiblePlaylists)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: _PlaylistSavedRow(
            playlist: playlist,
            selected: _draftPlaylistIds.contains(playlist.id),
            onTap: () => _togglePlaylist(playlist.id),
          ),
        ),
    ];
  }

  OutlineInputBorder _fieldBorder(Color color) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide(color: color, width: 1.2),
    );
  }
}

class _LikedThumbnail extends StatelessWidget {
  const _LikedThumbnail();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF4A3F66), Color(0xFF2E2A3A)],
        ),
        border: Border.all(color: AppColors.outline),
      ),
      child: const Icon(
        Icons.favorite_rounded,
        color: AppColors.accentLime,
        size: 24,
      ),
    );
  }
}

class _PlaylistSavedRow extends ConsumerWidget {
  const _PlaylistSavedRow({
    required this.playlist,
    required this.selected,
    required this.onTap,
  });

  final Playlist playlist;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final songs =
        ref.watch(playlistSongsProvider(playlist.id)).value ?? const <Song>[];

    return _SavedInRow(
      title: playlist.name,
      subtitle: _songCount(playlist.songIds.length),
      leading: SizedBox(
        width: 48,
        height: 48,
        child: PlaylistCover(
          coverUrl: playlist.coverUrl,
          songs: songs,
          borderRadius: BorderRadius.circular(14),
          placeholderIconSize: 20,
        ),
      ),
      selected: selected,
      onTap: onTap,
    );
  }
}

class _NewPlaylistRow extends StatelessWidget {
  const _NewPlaylistRow({required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return InkWell(
      key: const ValueKey('savedInNewPlaylistRow'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: AppColors.background,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.outline),
              ),
              child: const Icon(
                Icons.add_rounded,
                color: AppColors.accentLime,
                size: 24,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                'New playlist',
                style: textTheme.labelLarge?.copyWith(
                  color: AppColors.accentLime,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SavedInRow extends StatelessWidget {
  const _SavedInRow({
    required this.title,
    required this.subtitle,
    required this.leading,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final Widget leading;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Row(
          children: [
            leading,
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelLarge?.copyWith(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Semantics(
              selected: selected,
              label: selected ? 'Selected' : 'Not selected',
              child: Icon(
                selected
                    ? Icons.check_circle_rounded
                    : Icons.add_circle_outline_rounded,
                size: 26,
                color: selected
                    ? AppColors.accentLime
                    : AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _songCount(int count) {
  return count == 1 ? '1 song' : '$count songs';
}
