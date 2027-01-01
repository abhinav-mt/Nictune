import '../../domain/models/song.dart';

/// Longest video accepted as a playable song. Drops mixes and compilations.
const Duration maxPlayableSongDuration = Duration(minutes: 10);

/// Shortest video accepted by radio autoplay. Drops clips, shorts and intros.
const Duration minRadioSongDuration = Duration(seconds: 90);

/// Longest video accepted by radio autoplay. Drops long mixes and albums.
const Duration maxRadioSongDuration = Duration(minutes: 8);

/// Titles that usually indicate a mix, compilation, or full album.
final RegExp compilationTitlePattern = RegExp(
  r'\b(mix|mashup|compilation|medley|jukebox|playlist|non[\s-]?stop|full\s+album|all\s+songs)\b',
  caseSensitive: false,
);

/// Extra noise that makes a video a poor radio candidate.
///
/// Kept separate from [compilationTitlePattern] so the trending rows are not
/// over-filtered by rules that only matter for a radio queue.
final RegExp radioBlockedTitlePattern = RegExp(
  r'\b(8d|8-d|slowed|reverb|reverbed|status|trailer|teaser|scene|scenes|'
  r'interview|reaction|react|full\s+movie|short\s+film|shorts|non[\s-]?stop|'
  r'jukebox|mashup|medley|compilation|playlist|full\s+album|all\s+songs)\b',
  caseSensitive: false,
);

/// Whether [song] is a normal song-length track rather than a mix or album.
///
/// Shared by trending rows and autoplay so both apply the same rules.
bool isPlayableSong(Song song) {
  return song.duration <= maxPlayableSongDuration &&
      !compilationTitlePattern.hasMatch(song.title);
}

/// Whether [song] fits the tighter duration and noise rules for radio.
bool isRadioSong(Song song) {
  if (song.duration < minRadioSongDuration ||
      song.duration > maxRadioSongDuration) {
    return false;
  }
  return !compilationTitlePattern.hasMatch(song.title) &&
      !radioBlockedTitlePattern.hasMatch(song.title);
}

/// Removes duplicate ids and near-duplicate titles while preserving order.
///
/// Used by every song list so the same upload or a re-upload of the same song
/// never appears twice in one shelf, grid or list.
List<Song> dedupeSongs(Iterable<Song> songs) {
  final result = <Song>[];
  final ids = <String>{};
  final titles = <String>{};

  for (final song in songs) {
    if (!ids.add(song.id)) continue;
    final title = normalizeSongTitle(song.title);
    if (title.isNotEmpty && !titles.add(title)) continue;
    result.add(song);
  }

  return result;
}

/// Lowercases and strips common YouTube noise so near-duplicate uploads of the
/// same song compare equal.
///
/// Unicode letters are preserved so Malayalam, Tamil, Telugu and other
/// non-Latin titles are not silently dropped by duplicate filtering.
String normalizeSongTitle(String title) {
  var text = title.toLowerCase();

  // Drop bracketed and parenthesized segments, e.g. "(Official Video)".
  text = text.replaceAll(RegExp(r'[\(\[\{][^\)\]\}]*[\)\]\}]'), ' ');

  // Drop the usual upload suffixes. Longer phrases come first so
  // "video song" disappears before the bare "audio" rule can split it.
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
  ];
  for (final phrase in noise) {
    text = text.replaceAll(phrase, ' ');
  }

  // Remove punctuation and collapse whitespace, keeping letters from any
  // script so non-Latin titles still compare correctly.
  text = text.replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ');
  return text.trim().replaceAll(RegExp(r'\s+'), ' ');
}
