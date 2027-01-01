import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/playlist_providers.dart';
import '../../core/theme/app_colors.dart';
import '../../data/youtube/youtube_exceptions.dart';
import '../../domain/models/song.dart';
import '../../shared/widgets/song_list_skeleton.dart';
import '../../shared/widgets/song_tile.dart';
import '../search/search_provider.dart';

/// Bottom sheet that searches YouTube and adds songs to a playlist.
Future<void> showAddSongsSheet(BuildContext context, String playlistId) {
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
    builder: (sheetContext) => Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
      ),
      child: FractionallySizedBox(
        heightFactor: 0.85,
        child: AddSongsSheet(playlistId: playlistId),
      ),
    ),
  );
}

class AddSongsSheet extends ConsumerStatefulWidget {
  const AddSongsSheet({super.key, required this.playlistId});

  final String playlistId;

  @override
  ConsumerState<AddSongsSheet> createState() => _AddSongsSheetState();
}

class _AddSongsSheetState extends ConsumerState<AddSongsSheet> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  Timer? _debounce;
  int _generation = 0;

  String _query = '';
  List<Song> _results = const [];
  bool _loading = false;
  bool _failed = false;
  bool _offline = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final playlist = ref.watch(playlistProvider(widget.playlistId)).value;
    final songIds = playlist?.songIds.toSet() ?? const <String>{};
    final textTheme = Theme.of(context).textTheme;

    return Column(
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
          padding: const EdgeInsets.fromLTRB(20, 14, 12, 4),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Add songs', style: textTheme.titleLarge),
                    if (playlist != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        playlist.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall,
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(
                  Icons.close_rounded,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
          child: TextField(
            controller: _controller,
            focusNode: _focusNode,
            textInputAction: TextInputAction.search,
            keyboardType: TextInputType.text,
            autocorrect: false,
            onChanged: _onQueryChanged,
            onSubmitted: (value) => _submit(value),
            style: textTheme.bodyLarge?.copyWith(color: AppColors.textPrimary),
            decoration: InputDecoration(
              hintText: 'Search songs, artists...',
              hintStyle: textTheme.bodyMedium,
              filled: true,
              fillColor: AppColors.background,
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
              prefixIcon: const Icon(
                Icons.search_rounded,
                color: AppColors.textSecondary,
              ),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear search',
                      onPressed: _clear,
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
        Expanded(child: _buildBody(songIds)),
      ],
    );
  }

  OutlineInputBorder _fieldBorder(Color color) {
    return OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide(color: color, width: 1.2),
    );
  }

  Widget _buildBody(Set<String> songIds) {
    final textTheme = Theme.of(context).textTheme;

    if (_query.isEmpty) {
      return _Hint(
        icon: Icons.playlist_add_rounded,
        title: 'Find songs to add',
        message: 'Search for a song and tap + to add it to this playlist.',
        textTheme: textTheme,
      );
    }
    if (_loading) {
      return const SongListSkeleton(
        itemCount: 7,
        padding: EdgeInsets.fromLTRB(12, 2, 12, 20),
      );
    }
    if (_failed) {
      return _Hint(
        icon: Icons.cloud_off_rounded,
        title: _offline ? 'No connection' : 'Could not search',
        message: _offline
            ? 'You are offline. Check your network and try again.'
            : 'Check your connection and try again.',
        textTheme: textTheme,
        action: FilledButton.icon(
          onPressed: _retry,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Retry'),
        ),
      );
    }
    if (_results.isEmpty) {
      return _Hint(
        icon: Icons.search_off_rounded,
        title: 'No results',
        message: 'Nothing found for "$_query". Try another song.',
        textTheme: textTheme,
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 20),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: _results.length,
      separatorBuilder: (context, index) => const SizedBox(height: 2),
      itemBuilder: (context, index) {
        final song = _results[index];
        final added = songIds.contains(song.id);

        return SongTile(
          song: song,
          onTap: added ? null : () => _add(song),
          trailing: IconButton(
            tooltip: added ? 'Already added' : 'Add to playlist',
            onPressed: added ? null : () => _add(song),
            icon: Icon(
              added
                  ? Icons.check_circle_rounded
                  : Icons.add_circle_outline_rounded,
              color: added ? AppColors.accentLime : AppColors.textSecondary,
            ),
          ),
        );
      },
    );
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    final generation = ++_generation;

    if (trimmed.isEmpty) {
      setState(() {
        _query = '';
        _results = const [];
        _loading = false;
        _failed = false;
        _offline = false;
      });
      return;
    }

    setState(() {
      _query = trimmed;
      _results = const [];
      _loading = true;
      _failed = false;
      _offline = false;
    });

    _debounce = Timer(ref.read(searchDebounceProvider), () {
      unawaited(_search(trimmed, generation));
    });
  }

  void _submit(String value) {
    _debounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) return;

    final generation = ++_generation;
    setState(() {
      _query = trimmed;
      _results = const [];
      _loading = true;
      _failed = false;
      _offline = false;
    });
    unawaited(_search(trimmed, generation));
  }

  void _retry() {
    final query = _query;
    if (query.isEmpty) return;

    final generation = ++_generation;
    setState(() {
      _results = const [];
      _loading = true;
      _failed = false;
      _offline = false;
    });
    unawaited(_search(query, generation));
  }

  Future<void> _search(String query, int generation) async {
    try {
      final results = await ref.read(songSearcherProvider)(query);
      if (!mounted || generation != _generation) return;
      setState(() {
        _results = results;
        _loading = false;
        _failed = false;
        _offline = false;
      });
    } catch (error) {
      debugPrint('Add songs search failed: $error');
      if (!mounted || generation != _generation) return;
      setState(() {
        _results = const [];
        _loading = false;
        _failed = true;
        _offline = error is NoNetworkException;
      });
    }
  }

  Future<void> _add(Song song) async {
    final added = await ref
        .read(playlistsControllerProvider)
        .addSong(widget.playlistId, song);
    if (!mounted) return;
    if (!added) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Could not add song'),
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
  }

  void _clear() {
    _controller.clear();
    _focusNode.requestFocus();
    _onQueryChanged('');
  }
}

class _Hint extends StatelessWidget {
  const _Hint({
    required this.icon,
    required this.title,
    required this.message,
    required this.textTheme,
    this.action,
  });

  final IconData icon;
  final String title;
  final String message;
  final TextTheme textTheme;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: AppColors.textSecondary),
            const SizedBox(height: 14),
            Text(title, style: textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: textTheme.bodyMedium,
            ),
            if (action != null) ...[const SizedBox(height: 18), action!],
          ],
        ),
      ),
    );
  }
}
