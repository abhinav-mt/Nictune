import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/playlist_providers.dart';
import '../../core/theme/app_colors.dart';
import '../../domain/models/playlist.dart';
import '../../shared/widgets/cover_image.dart';
import 'playlist_cover_picker.dart';

/// Opens the create-playlist sheet and returns the created playlist.
Future<Playlist?> showCreatePlaylistSheet(BuildContext context) {
  return showModalBottomSheet<Playlist>(
    context: context,
    useRootNavigator: true,
    barrierColor: Colors.black54,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (context) => const CreatePlaylistSheet(),
  );
}

class CreatePlaylistSheet extends ConsumerStatefulWidget {
  const CreatePlaylistSheet({super.key});

  @override
  ConsumerState<CreatePlaylistSheet> createState() =>
      _CreatePlaylistSheetState();
}

class _CreatePlaylistSheetState extends ConsumerState<CreatePlaylistSheet> {
  static const int _maxNameLength = 40;

  final TextEditingController _controller = TextEditingController();

  String? _coverUrl;
  bool _picking = false;
  bool _creating = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _canCreate =>
      _controller.text.trim().isNotEmpty && !_creating && !_picking;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final keyboardInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 14, 20, keyboardInset + 22),
      child: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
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
            const SizedBox(height: 18),
            Text('New playlist', style: textTheme.titleLarge),
            const SizedBox(height: 16),
            TextField(
              controller: _controller,
              autofocus: true,
              maxLength: _maxNameLength,
              textInputAction: TextInputAction.done,
              style: textTheme.bodyLarge?.copyWith(
                color: AppColors.textPrimary,
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _create(),
              decoration: InputDecoration(
                hintText: 'Playlist name',
                hintStyle: textTheme.bodyMedium,
                filled: true,
                fillColor: AppColors.background,
                counterStyle: textTheme.bodySmall,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(
                    color: AppColors.accentLime.withValues(alpha: 0.7),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                _CoverPicker(
                  coverUrl: _coverUrl,
                  picking: _picking,
                  onTap: _pickCover,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Cover image', style: textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text(
                        _coverUrl == null
                            ? 'Optional. Pick an image from your gallery.'
                            : 'Looking good.',
                        style: textTheme.bodySmall,
                      ),
                      if (_coverUrl != null)
                        TextButton(
                          onPressed: () => setState(() => _coverUrl = null),
                          style: TextButton.styleFrom(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(0, 32),
                            foregroundColor: AppColors.textSecondary,
                          ),
                          child: const Text('Remove cover'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _creating
                      ? null
                      : () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: 10),
                FilledButton(
                  onPressed: _canCreate ? _create : null,
                  child: _creating
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: AppColors.onAccent,
                          ),
                        )
                      : const Text('Create'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickCover() async {
    if (_picking) return;
    setState(() => _picking = true);

    final path = await pickAndStorePlaylistCover();
    if (!mounted) return;
    setState(() {
      _picking = false;
      if (path != null) _coverUrl = path;
    });
  }

  Future<void> _create() async {
    if (!_canCreate) return;
    setState(() => _creating = true);

    final playlist = await ref
        .read(playlistsControllerProvider)
        .createPlaylist(_controller.text, coverUrl: _coverUrl);
    if (!mounted) return;

    if (playlist == null) {
      setState(() => _creating = false);
      _showSnack('Could not create playlist.');
      return;
    }

    Navigator.of(context).pop(playlist);
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
  }
}

class _CoverPicker extends StatelessWidget {
  const _CoverPicker({
    required this.coverUrl,
    required this.picking,
    required this.onTap,
  });

  final String? coverUrl;
  final bool picking;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final url = coverUrl;

    return Tooltip(
      message: 'Pick a cover image',
      child: InkWell(
        onTap: picking ? null : onTap,
        borderRadius: BorderRadius.circular(16),
        child: SizedBox(
          width: 84,
          height: 84,
          child: picking
              ? Container(
                  decoration: BoxDecoration(
                    color: AppColors.background,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: const Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: AppColors.accentLime,
                      ),
                    ),
                  ),
                )
              : url != null
              ? CoverImage(url: url, borderRadius: BorderRadius.circular(16))
              : Container(
                  decoration: BoxDecoration(
                    color: AppColors.background,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.outline),
                  ),
                  child: const Icon(
                    Icons.add_photo_alternate_outlined,
                    size: 28,
                    color: AppColors.textSecondary,
                  ),
                ),
        ),
      ),
    );
  }
}
