import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

/// Picks an image from the gallery and copies it into the app documents
/// directory so the playlist cover survives restarts.
///
/// Returns the stored file path, or `null` when the picker was cancelled or
/// the image could not be stored.
Future<String?> pickAndStorePlaylistCover() async {
  try {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1200,
      imageQuality: 85,
    );
    if (picked == null) return null;

    final documents = await getApplicationDocumentsDirectory();
    final coversDir = Directory(
      '${documents.path}${Platform.pathSeparator}playlist_covers',
    );
    if (!await coversDir.exists()) {
      await coversDir.create(recursive: true);
    }

    final extension = _fileExtension(picked.path);
    final target = File(
      '${coversDir.path}${Platform.pathSeparator}'
      'cover_${DateTime.now().microsecondsSinceEpoch}.$extension',
    );
    final copied = await File(picked.path).copy(target.path);
    return copied.path;
  } catch (error) {
    debugPrint('Cover pick skipped: $error');
    return null;
  }
}

String _fileExtension(String path) {
  final dot = path.lastIndexOf('.');
  if (dot < 0 || dot == path.length - 1) return 'jpg';

  final extension = path.substring(dot + 1).toLowerCase();
  if (extension.isEmpty || extension.length > 5) return 'jpg';
  return extension;
}
