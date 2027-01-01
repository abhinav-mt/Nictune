import 'song.dart';

/// Languages the Home feed can be built for.
///
/// All language-to-query mapping lives in this file so Home only needs to ask
/// a language for its searches.
enum ContentLanguage {
  malayalam('Malayalam', 'malayalam'),
  tamil('Tamil', 'tamil'),
  hindi('Hindi', 'hindi'),
  telugu('Telugu', 'telugu'),
  kannada('Kannada', 'kannada'),
  english('English', 'english');

  const ContentLanguage(this.displayName, this.queryName);

  final String displayName;

  /// Lower-case language name used in search queries.
  final String queryName;

  /// Charts only make sense as the optional "India charts" shelf for these.
  bool get usesIndiaCharts =>
      this == ContentLanguage.hindi || this == ContentLanguage.english;

  List<String> get trendingQueries => [
    '$queryName trending songs',
    '$queryName viral songs',
  ];

  List<String> get newReleaseQueries => [
    'new $queryName songs',
    '$queryName new releases',
  ];

  List<String> get topQueries => [
    '$queryName top songs',
    '$queryName hit songs',
  ];

  /// Cover-card collections shown in "Top daily playlists".
  List<HomeCollectionQuery> get collectionQueries {
    const collections = [
      (label: 'Melody', slug: 'melody', query: 'melody songs'),
      (label: 'Romantic', slug: 'romantic', query: 'romantic songs'),
      (label: 'Sad', slug: 'sad', query: 'sad songs'),
      (label: '90s Hits', slug: '90s', query: '90s hits'),
      (label: 'Evergreen', slug: 'evergreen', query: 'old evergreen songs'),
      (label: 'Mass', slug: 'mass', query: 'mass songs'),
      (label: 'Party', slug: 'party', query: 'party songs'),
    ];

    return [
      for (final collection in collections)
        HomeCollectionQuery(
          title: '$displayName ${collection.label}',
          slug: collection.slug,
          query: '$queryName ${collection.query}',
        ),
    ];
  }

  /// Playlist searches tried for "top 50"/"hits" cover cards.
  List<String> get playlistQueries => [
    '$queryName top 50 songs',
    '$queryName hits playlist',
  ];

  /// Reads the persisted value, falling back to Malayalam for older settings.
  static ContentLanguage fromStorage(Object? value) {
    if (value is String) {
      final lower = value.trim().toLowerCase();
      for (final language in values) {
        if (language.name == lower ||
            language.queryName == lower ||
            language.displayName.toLowerCase() == lower) {
          return language;
        }
      }
    }
    return ContentLanguage.malayalam;
  }
}

/// One collection query with the title and stable key used by Home.
class HomeCollectionQuery {
  const HomeCollectionQuery({
    required this.title,
    required this.slug,
    required this.query,
  });

  final String title;
  final String slug;
  final String query;
}

/// Script ranges used to recognise a language in song metadata.
final Map<ContentLanguage, RegExp> _languageScripts = {
  ContentLanguage.malayalam: RegExp(r'[\u0D00-\u0D7F]'),
  ContentLanguage.tamil: RegExp(r'[\u0B80-\u0BFF]'),
  ContentLanguage.hindi: RegExp(r'[\u0900-\u097F]'),
  ContentLanguage.telugu: RegExp(r'[\u0C00-\u0C7F]'),
  ContentLanguage.kannada: RegExp(r'[\u0C80-\u0CFF]'),
};

const Map<ContentLanguage, List<String>> _languageKeywords = {
  ContentLanguage.malayalam: ['malayalam', 'mollywood'],
  ContentLanguage.tamil: ['tamil', 'kollywood'],
  ContentLanguage.hindi: ['hindi', 'bollywood'],
  ContentLanguage.telugu: ['telugu', 'tollywood'],
  ContentLanguage.kannada: ['kannada', 'sandalwood'],
  ContentLanguage.english: ['english'],
};

const Map<ContentLanguage, List<String>> _knownChannels = {
  ContentLanguage.malayalam: [
    'satyam audios',
    'manorama music',
    'millennium audios',
    'muzik247',
    'think music',
    'sony music south',
    'saregama malayalam',
    'mathrubhumi',
    'goodwill entertainments',
  ],
  ContentLanguage.tamil: [
    'saregama tamil',
    't-series tamil',
    'sony music south',
    'think music',
    'lahari music',
    'sunnxt',
  ],
  ContentLanguage.hindi: [
    't-series',
    'sony music india',
    'zee music',
    'tips official',
    'yrf',
    'saregama music',
  ],
  ContentLanguage.telugu: [
    'aditya music',
    't-series telugu',
    'sony music south',
    'lahari music',
  ],
  ContentLanguage.kannada: [
    'ashwini audio',
    'anand audio',
    'lahari music',
    'saregama kannada',
  ],
  ContentLanguage.english: ['records', 'music'],
};

const Map<ContentLanguage, List<String>> _otherLanguageMarkers = {
  ContentLanguage.malayalam: [
    'hindi',
    'bollywood',
    'tamil',
    'kollywood',
    'telugu',
    'tollywood',
    'kannada',
    'sandalwood',
    'punjabi',
    'bhojpuri',
    'marathi',
    'gujarati',
  ],
  ContentLanguage.tamil: [
    'malayalam',
    'mollywood',
    'hindi',
    'bollywood',
    'telugu',
    'tollywood',
    'kannada',
    'sandalwood',
    'punjabi',
    'bhojpuri',
  ],
  ContentLanguage.hindi: [
    'malayalam',
    'mollywood',
    'tamil',
    'kollywood',
    'telugu',
    'tollywood',
    'kannada',
    'sandalwood',
    'punjabi',
    'bhojpuri',
  ],
  ContentLanguage.telugu: [
    'malayalam',
    'mollywood',
    'tamil',
    'kollywood',
    'hindi',
    'bollywood',
    'kannada',
    'sandalwood',
    'punjabi',
    'bhojpuri',
  ],
  ContentLanguage.kannada: [
    'malayalam',
    'mollywood',
    'tamil',
    'kollywood',
    'hindi',
    'bollywood',
    'telugu',
    'tollywood',
    'punjabi',
    'bhojpuri',
  ],
  ContentLanguage.english: [
    'malayalam',
    'mollywood',
    'tamil',
    'kollywood',
    'hindi',
    'bollywood',
    'telugu',
    'tollywood',
    'kannada',
    'sandalwood',
    'punjabi',
    'bhojpuri',
  ],
};

/// Read-only lookup of channel languages learned from previously seen songs.
///
/// Implementations live outside the domain layer so guard and filtering code
/// can consult the learned map synchronously without knowing about storage.
abstract interface class ChannelLanguageLookup {
  ContentLanguage? learnedLanguageForChannel(String channel);
}

const List<String> _ambiguousChannels = [
  'sony music south',
  'saregama',
  'think music',
  'lahari',
  'aditya',
  'zee music south',
];

bool _containsAny(String lowerText, List<String> words) {
  for (final word in words) {
    if (lowerText.contains(word)) return true;
  }
  return false;
}

/// Whether [channel] is a multi-language label that must not be used as a
/// positive language signal on its own.
bool isAmbiguousMultiLanguageChannel(String channel) {
  final lower = channel.toLowerCase();
  if (!_containsAny(lower, _ambiguousChannels)) return false;
  // Labels that explicitly name a language (for example "Saregama Tamil")
  // are language-specific rather than generic multi-language labels.
  for (final entry in _languageKeywords.entries) {
    if (entry.key == ContentLanguage.english) continue;
    if (_containsAny(lower, entry.value)) return false;
  }
  return true;
}

/// Whether [text] contains [language]'s script.
bool hasLanguageScript(String text, ContentLanguage language) {
  final script = _languageScripts[language];
  return script != null && script.hasMatch(text);
}

/// Whether [text] contains a script belonging to a language other than
/// [language] (from the shared Home language mapping).
bool hasOtherLanguageScript(String text, ContentLanguage language) {
  for (final entry in _languageScripts.entries) {
    if (entry.key == language) continue;
    if (entry.value.hasMatch(text)) return true;
  }
  return false;
}

/// Whether [text] contains an explicit positive keyword for [language]
/// (for example "malayalam" or "mollywood").
bool hasLanguageKeyword(String text, ContentLanguage language) {
  final keywords = _languageKeywords[language] ?? const [];
  return _containsAny(text.toLowerCase(), keywords);
}

/// Whether [text] explicitly mentions a different language (its language
/// keywords or the shared "other language" markers such as Bollywood,
/// Kollywood, Tollywood or Sandalwood).
bool hasOtherLanguageKeyword(String text, ContentLanguage language) {
  final lower = text.toLowerCase();
  final markers = _otherLanguageMarkers[language] ?? const [];
  if (_containsAny(lower, markers)) return true;
  for (final entry in _languageKeywords.entries) {
    if (entry.key == language || entry.key == ContentLanguage.english) {
      continue;
    }
    if (_containsAny(lower, entry.value)) return true;
  }
  return false;
}

/// Whether [channel] matches one of [language]'s allowlisted labels.
bool channelMatchesLanguage(String channel, ContentLanguage language) {
  final lower = channel.toLowerCase();
  final channels = _knownChannels[language] ?? const [];
  return _containsAny(lower, channels);
}

/// Whether [channel] belongs to another language's allowlist without also
/// being allowlisted for [language] (shared south-Indian labels stay allowed).
bool channelMatchesOtherLanguage(String channel, ContentLanguage language) {
  if (channelMatchesLanguage(channel, language)) return false;
  final lower = channel.toLowerCase();
  for (final entry in _knownChannels.entries) {
    if (entry.key == language || entry.key == ContentLanguage.english) {
      continue;
    }
    if (_containsAny(lower, entry.value)) return true;
  }
  return false;
}

ContentLanguage? _uniqueChannelLanguage(String channel) {
  // Generic multi-language labels (Sony Music South, Saregama, Think Music,
  // Lahari, Aditya, Zee Music South) are never a positive language signal on
  // their own; they need a title/description/tags signal or learned counts.
  if (isAmbiguousMultiLanguageChannel(channel)) return null;
  final lower = channel.toLowerCase();
  final matches = <ContentLanguage>[];
  for (final entry in _knownChannels.entries) {
    // English's generic "records"/"music" labels are not distinctive enough
    // to infer a seed's language on their own.
    if (entry.key == ContentLanguage.english) continue;
    if (_containsAny(lower, entry.value)) matches.add(entry.key);
  }
  return matches.length == 1 ? matches.first : null;
}

ContentLanguage? _scriptOrKeywordLanguage(String text) {
  final lower = text.toLowerCase();
  for (final entry in _languageScripts.entries) {
    if (entry.value.hasMatch(lower)) return entry.key;
  }
  for (final entry in _languageKeywords.entries) {
    if (_containsAny(lower, entry.value)) return entry.key;
  }
  return null;
}

/// Detects a language from arbitrary metadata using the single shared Home
/// mapping: scripts first, then explicit keywords, then unique channel labels.
ContentLanguage? detectContentLanguage(String text) {
  final language = _scriptOrKeywordLanguage(text);
  if (language != null) return language;
  return _uniqueChannelLanguage(text);
}

String _songTextWithExtras(Song song) {
  return [
    song.title,
    song.artist,
    ...song.tags,
    if (song.description.trim().isNotEmpty) song.description,
  ].join(' ');
}

/// Detects a song's language from its title, channel, tags and description.
ContentLanguage? contentLanguageForSong(Song song) {
  final fromText = _scriptOrKeywordLanguage(_songTextWithExtras(song));
  if (fromText != null) return fromText;
  return _uniqueChannelLanguage(song.artist);
}

/// Detects the language of a song that carries a clear script or keyword
/// signal, ignoring shared/multi-language channel labels.
///
/// Scripts take precedence over keywords. If the metadata mentions more than
/// one script or more than one language keyword, the signal is ambiguous and
/// `null` is returned so the caller does not learn a wrong channel language.
ContentLanguage? clearLanguageSignalForSong(Song song) {
  final text = _songTextWithExtras(song);
  final scriptLanguages = <ContentLanguage>[];
  for (final entry in _languageScripts.entries) {
    if (entry.value.hasMatch(text)) scriptLanguages.add(entry.key);
  }
  if (scriptLanguages.length == 1) return scriptLanguages.single;
  if (scriptLanguages.length > 1) return null;

  final lower = text.toLowerCase();
  final keywordLanguages = <ContentLanguage>[];
  for (final entry in _languageKeywords.entries) {
    if (_containsAny(lower, entry.value)) keywordLanguages.add(entry.key);
  }
  return keywordLanguages.length == 1 ? keywordLanguages.single : null;
}

/// Votes on the language of a radio batch from the items that carry a clear
/// language signal (script, keyword or unique channel).
///
/// No-signal items are skipped. The winning language must account for at least
/// 40% of the signal-bearing items; ties are broken by enum order.
ContentLanguage? voteLanguageForSongs(
  Iterable<Song> songs, {
  ChannelLanguageLookup? channelLanguages,
}) {
  final counts = <ContentLanguage, int>{};
  var signalCount = 0;
  for (final song in songs) {
    final language =
        contentLanguageForSong(song) ??
        channelLanguages?.learnedLanguageForChannel(song.artist);
    if (language == null) continue;
    counts[language] = (counts[language] ?? 0) + 1;
    signalCount++;
  }
  if (signalCount == 0) return null;

  var winnerCount = 0;
  for (final language in ContentLanguage.values) {
    final count = counts[language] ?? 0;
    if (count > winnerCount) winnerCount = count;
  }
  if (winnerCount == 0) return null;
  // Require >= 40% of all signal-bearing items.
  if (winnerCount * 5 < signalCount * 2) return null;
  final winners = [
    for (final language in ContentLanguage.values)
      if ((counts[language] ?? 0) == winnerCount) language,
  ];
  // A tie is not a clear vote; the caller falls back to the setting.
  return winners.length == 1 ? winners.single : null;
}

const Map<ContentLanguage, List<String>> _lightLanguageKeywords = {
  ContentLanguage.malayalam: ['malayalam', 'mollywood'],
  ContentLanguage.tamil: ['tamil', 'kollywood'],
  ContentLanguage.hindi: ['hindi', 'bollywood', 't-series', 'zee music'],
  ContentLanguage.telugu: ['telugu', 'tollywood'],
  ContentLanguage.kannada: ['kannada'],
  ContentLanguage.english: [],
};

/// Light autoplay language filter.
///
/// Returns a reason only when [song] positively shows a language other than
/// [language] in its title or channel: another language's script, or an
/// explicit other-language keyword (Tamil, Telugu, Kannada, Hindi, Bollywood,
/// Kollywood, Tollywood, T-Series, Zee Music, ...). Songs with no language
/// signal are never dropped here.
String? lightLanguageDropReason(Song song, ContentLanguage language) {
  final text = '${song.title} ${song.artist}';
  for (final entry in _languageScripts.entries) {
    if (entry.key == language) continue;
    if (entry.value.hasMatch(text)) return '${entry.key.queryName} script';
  }
  final lower = text.toLowerCase();
  for (final entry in _lightLanguageKeywords.entries) {
    if (entry.key == language) continue;
    for (final keyword in entry.value) {
      if (lower.contains(keyword)) return 'keyword "$keyword"';
    }
  }
  return null;
}

/// Maps a stored/displayed language name (e.g. `Malayalam`) back to its enum.
ContentLanguage? contentLanguageFromName(String? name) {
  if (name == null) return null;
  final lower = name.trim().toLowerCase();
  if (lower.isEmpty) return null;
  for (final language in ContentLanguage.values) {
    if (language.name == lower ||
        language.queryName == lower ||
        language.displayName.toLowerCase() == lower) {
      return language;
    }
  }
  return null;
}

/// Strict language check applied to each search batch on language shelves.
///
/// A result is kept only when it carries a positive signal for [language]: the
/// title or channel uses the language script, mentions its name (for Malayalam
/// "malayalam" or "mollywood"), or comes from a known label on the small
/// allowlist. Results with no language signal are dropped, so a Malayalam shelf
/// does not fill with unrelated uploads. Anything that explicitly belongs to
/// another language is rejected even if it contains a weak match.
bool matchesLanguage(
  Song song,
  ContentLanguage language, {
  ChannelLanguageLookup? channelLanguages,
}) {
  final text = '${song.title} ${song.artist}'.toLowerCase();
  final fullText = _songTextWithExtras(song).toLowerCase();
  final learned = channelLanguages?.learnedLanguageForChannel(song.artist);

  // A channel learned as another language is a denylist for this shelf.
  if (learned != null && learned != language) return false;

  // Any other Indian script is a strong signal that the result belongs to a
  // different language shelf, unless this language's own script is present too.
  final hasOwnScript = hasLanguageScript(text, language);
  final hasOtherScript = hasOtherLanguageScript(text, language);
  if (hasOtherScript && !hasOwnScript) return false;

  if (hasOwnScript) return true;

  final markers = _otherLanguageMarkers[language] ?? const [];
  if (markers.any(text.contains)) return false;
  if (hasOtherLanguageScript(fullText, language)) return false;

  if (hasLanguageKeyword(text, language)) return true;

  // A channel learned as this language passes without a title signal.
  if (learned == language) return true;

  if (channelMatchesLanguage(song.artist, language)) return true;

  // No positive language signal: drop it from the language shelf.
  return false;
}
