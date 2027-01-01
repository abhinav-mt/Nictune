import '../../domain/models/song.dart';

/// Normalized, lowercase artist key used for artist caps and feedback weight.
String normalizeRadioArtist(String artist) => _cleanGroup(artist);

/// Extracts the movie/album group from a title.
///
/// Recognises `(From "X")`, `[From X]`, `- X`, and `| X`. Falls back to the
/// artist when no group is present.
String groupKeyForSong(Song song) {
  final explicit = explicitGroupKeyForSong(song);
  if (explicit != null) return explicit;
  return _cleanGroup(song.artist);
}

/// Extracts only an explicit movie/album name from the title.
///
/// Returns `null` when the title has no movie/album marker, so callers can
/// distinguish "same album" from the artist-name fallback of [groupKeyForSong].
String? explicitGroupKeyForSong(Song song) {
  final title = song.title;

  final fromMatch = RegExp(
    r'''[\(\[]\s*from\s+(?:the\s+(?:movie|film)\s+)?["']?(.+?)["']?\s*[\)\]]''',
    caseSensitive: false,
  ).firstMatch(title);
  if (fromMatch != null) {
    final value = _cleanGroup(fromMatch.group(1));
    if (value.isNotEmpty) return value;
  }

  final pipeMatch = RegExp(r'\|\s*([^|]+)').firstMatch(title);
  if (pipeMatch != null) {
    final value = _cleanGroup(pipeMatch.group(1));
    if (value.isNotEmpty) return value;
  }

  final dashMatch = RegExp(r'\s[-–—]\s([^-–—|]+)').firstMatch(title);
  if (dashMatch != null) {
    final value = _cleanGroup(dashMatch.group(1));
    if (value.isNotEmpty && !_isNoiseGroup(value)) return value;
  }

  return null;
}

String _cleanGroup(String? raw) {
  if (raw == null) return '';

  var text = raw.toLowerCase();
  text = text.replaceAll(RegExp(r'[\(\[\{][^\)\]\}]*[\)\]\}]'), ' ');

  const noise = <String>[
    'official music video',
    'official video',
    'official audio',
    'lyrical video',
    'lyric video',
    'full video song',
    'video song',
    'audio song',
    'full song',
    'lyrical',
    'lyrics',
    'music video',
    'remastered',
    'audio',
    'song',
    'video',
  ];
  for (final phrase in noise) {
    text = text.replaceAll(phrase, ' ');
  }

  text = text.replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ');
  return text.trim().replaceAll(RegExp(r'\s+'), ' ');
}

bool _isNoiseGroup(String value) {
  const noise = {
    'lyrical',
    'lyrics',
    'official',
    'video',
    'audio',
    'song',
    'music',
    'full',
    'hd',
    '4k',
    'remastered',
    'version',
  };
  return value.isEmpty || noise.contains(value);
}
