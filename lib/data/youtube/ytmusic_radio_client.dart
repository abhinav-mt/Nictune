import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../core/utils/debug_log.dart';
import '../../domain/models/song.dart';
import 'visionos_client.dart';
import 'youtube_exceptions.dart';

/// One page of YouTube Music's radio queue.
class RadioPage {
  const RadioPage({this.songs = const [], this.continuation});

  static const RadioPage empty = RadioPage();

  final List<Song> songs;
  final String? continuation;

  bool get isEmpty => songs.isEmpty;
}

/// An album, playlist, or chart card returned by a YouTube Music browse shelf.
class YtMusicCollection {
  const YtMusicCollection({
    required this.title,
    required this.browseId,
    this.subtitle = '',
    this.thumbnailUrl = '',
  });

  final String title;
  final String browseId;
  final String subtitle;
  final String thumbnailUrl;
}

/// One browse shelf with its playable songs and any collection cards.
class YtMusicSection {
  const YtMusicSection({
    required this.title,
    this.songs = const [],
    this.collections = const [],
  });

  final String title;
  final List<Song> songs;
  final List<YtMusicCollection> collections;

  bool get isEmpty => songs.isEmpty && collections.isEmpty;
}

/// Longest browse result accepted as a playable song.
const Duration maxBrowseSongDuration = Duration(minutes: 12);

/// Talks to YouTube Music's InnerTube `next` and `browse` endpoints.
///
/// Kept isolated so a YouTube change only needs a fix in this file. No login,
/// cookies, or stream URLs are used here: responses only supply song metadata,
/// collection IDs, and continuation tokens.
class YtMusicRadioClient {
  YtMusicRadioClient({http.Client? httpClient})
    : _http = httpClient ?? http.Client(),
      _ownsHttpClient = httpClient == null;

  static const String endpoint =
      'https://music.youtube.com/youtubei/v1/next?prettyPrint=false';

  /// InnerTube browse endpoint used by Home charts and explore data.
  static const String browseEndpoint =
      'https://music.youtube.com/youtubei/v1/browse?prettyPrint=false';

  // Keep all client identity values in one place.
  static const String clientName = 'WEB_REMIX';
  static const String clientVersion = '1.20250310.01.00';
  static const String hl = 'en';
  static const String gl = 'IN';

  static const Duration _timeout = Duration(seconds: 10);

  static const Map<String, String> _headers = {
    'Content-Type': 'application/json',
    'Origin': 'https://music.youtube.com',
    'Referer': 'https://music.youtube.com/',
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
        'AppleWebKit/537.36 (KHTML, like Gecko) '
        'Chrome/124.0.0.0 Safari/537.36',
  };

  final http.Client _http;
  final bool _ownsHttpClient;

  /// Fetches the first radio page for [seed], or the next page for a
  /// [continuation] token.
  Future<RadioPage> fetchPage(Song seed, {String? continuation}) async {
    final body = _buildBody(seed, continuation: continuation);

    try {
      final response = await _http
          .post(Uri.parse(endpoint), headers: _headers, body: jsonEncode(body))
          .timeout(_timeout);

      if (response.statusCode != HttpStatus.ok) {
        throw YoutubeServiceException(
          'YouTube Music radio request failed '
          '(HTTP ${response.statusCode}).',
        );
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map) {
        throw const YoutubeServiceException(
          'YouTube Music radio response was invalid.',
        );
      }

      final map = Map<String, dynamic>.from(decoded);
      VisitorDataStore.record(map['responseContext']?['visitorData']);
      final page = parseRadioPage(map);
      _logPage(seed.id, page);
      return page;
    } on YoutubeServiceException {
      rethrow;
    } on TimeoutException {
      throw const NoNetworkException();
    } on SocketException {
      throw const NoNetworkException();
    } on HttpException {
      throw const NoNetworkException();
    } on FormatException {
      throw const YoutubeServiceException(
        'YouTube Music radio response was invalid.',
      );
    } catch (error) {
      throw YoutubeServiceException(
        'YouTube Music radio request failed: $error',
      );
    }
  }

  /// Browses a YouTube Music page and returns its raw JSON response.
  ///
  /// [extraBody] is merged into the request body, for example the chart
  /// country selector. Parsing is left to the caller so one network call can
  /// feed several Home categories.
  Future<Map<String, dynamic>> browse(
    String browseId, {
    Map<String, dynamic>? extraBody,
  }) async {
    final body = <String, dynamic>{
      'context': _context,
      'browseId': browseId,
      if (extraBody != null) ...extraBody,
    };

    try {
      final response = await _http
          .post(
            Uri.parse(browseEndpoint),
            headers: _headers,
            body: jsonEncode(body),
          )
          .timeout(_timeout);

      if (response.statusCode != HttpStatus.ok) {
        throw YoutubeServiceException(
          'YouTube Music browse request failed '
          '(HTTP ${response.statusCode}).',
        );
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map) {
        throw const YoutubeServiceException(
          'YouTube Music browse response was invalid.',
        );
      }

      final map = Map<String, dynamic>.from(decoded);
      VisitorDataStore.record(map['responseContext']?['visitorData']);
      return map;
    } on YoutubeServiceException {
      rethrow;
    } on TimeoutException {
      throw const NoNetworkException();
    } on SocketException {
      throw const NoNetworkException();
    } on HttpException {
      throw const NoNetworkException();
    } on FormatException {
      throw const YoutubeServiceException(
        'YouTube Music browse response was invalid.',
      );
    } catch (error) {
      throw YoutubeServiceException(
        'YouTube Music browse request failed: $error',
      );
    }
  }

  /// Fetches the YouTube Music charts for [country].
  Future<List<YtMusicSection>> getCharts({String country = 'IN'}) async {
    final json = await browse(
      'FEmusic_charts',
      extraBody: {
        'formData': {
          'selectedValues': [country],
        },
      },
    );
    final sections = parseYtMusicSections(json);
    _logSections('charts($country)', sections);
    return sections;
  }

  /// Fetches the YouTube Music explore page.
  Future<List<YtMusicSection>> getExplore() async {
    final json = await browse('FEmusic_explore');
    final sections = parseYtMusicSections(json);
    _logSections('explore', sections);
    return sections;
  }

  /// Loads every playable song inside an album or playlist.
  ///
  /// The same defensive shelf parser is used as for charts and explore, so a
  /// changed page layout degrades to fewer songs instead of throwing.
  Future<List<Song>> getCollectionSongs(String browseId) async {
    final json = await browse(browseId);
    final sections = parseYtMusicSections(json);

    final songs = <Song>[];
    final seenIds = <String>{};
    for (final section in sections) {
      for (final song in section.songs) {
        if (seenIds.add(song.id)) songs.add(song);
      }
    }

    final titles = sections.map((section) => section.title).toList();
    debugLog(
      'YTMusic collection $browseId sections=${sections.length} '
      'titles=$titles songs=${songs.length}',
    );
    return songs;
  }

  void _logSections(String source, List<YtMusicSection> sections) {
    final summaries = sections
        .map(
          (section) =>
              '${section.title.isEmpty ? '(untitled)' : section.title}'
              '(${section.songs.length}s/${section.collections.length}c)',
        )
        .toList(growable: false);
    final songCount = sections.fold<int>(
      0,
      (total, section) => total + section.songs.length,
    );
    debugLog(
      'YTMusic browse $source sections=${sections.length} '
      'songs=$songCount titles=$summaries',
    );
  }

  /// Closes the internally created HTTP client.
  void dispose() {
    if (_ownsHttpClient) _http.close();
  }

  Map<String, dynamic> get _context => {
    'client': {
      'clientName': clientName,
      'clientVersion': clientVersion,
      'hl': hl,
      'gl': gl,
    },
  };

  Map<String, dynamic> _buildBody(Song seed, {String? continuation}) {
    if (continuation != null && continuation.isNotEmpty) {
      return {'context': _context, 'continuation': continuation};
    }

    return {
      'context': _context,
      'videoId': seed.id,
      'playlistId': 'RDAMVM${seed.id}',
      'params': 'wAEB',
      'isAudioOnly': true,
      'tunerSettingValue': 'AUTOMIX_SETTING_NORMAL',
      'watchEndpointMusicSupportedConfigs': {
        'watchEndpointMusicConfig': {
          'hasPersistentPlaylistPanel': true,
          'musicVideoType': 'MUSIC_VIDEO_TYPE_ATV',
        },
      },
    };
  }

  void _logPage(String seedId, RadioPage page) {
    final titles = page.songs.take(5).map((song) => song.title).toList();
    debugLog(
      'YTMusic radio seed=$seedId songs=${page.songs.length} '
      'continuation=${page.continuation != null} first5=$titles',
    );
  }
}

/// Parses a YouTube Music `next` response defensively.
///
/// Missing keys produce an empty page (or skip the affected item) instead of
/// throwing. Only malformed JSON is rejected by [YtMusicRadioClient].
RadioPage parseRadioPage(Map<String, dynamic> json) {
  final panel = _findPlaylistPanel(json);
  if (panel == null) {
    debugLog('YTMusic radio parse: missing playlistPanelRenderer');
    return RadioPage.empty;
  }

  final continuation = _parseContinuation(panel);
  final contents = panel['contents'];
  if (contents is! List) {
    debugLog('YTMusic radio parse: missing playlistPanelRenderer.contents');
    return RadioPage(continuation: continuation);
  }

  final songs = <Song>[];
  final seenIds = <String>{};

  for (final item in contents) {
    final renderer = _videoRenderer(item);
    if (renderer == null) continue;

    final song = _parseSong(renderer);
    if (song == null) continue;
    if (!seenIds.add(song.id)) continue;
    songs.add(song);
  }

  return RadioPage(songs: songs, continuation: continuation);
}

/// Parses every browse shelf in a YouTube Music `browse` response.
///
/// Shelves are discovered recursively instead of relying on one fixed path,
/// because charts, explore, albums, and playlists all nest them differently.
/// Malformed or incomplete entries are skipped rather than throwing.
List<YtMusicSection> parseYtMusicSections(Map<String, dynamic> root) {
  final shelves = <Map<String, dynamic>>[];
  _collectShelfRenderers(root, shelves);

  final sections = <YtMusicSection>[];
  for (final shelf in shelves) {
    final title = _shelfTitle(shelf);
    final contents = shelf['contents'];
    if (contents is! List) continue;

    final songs = <Song>[];
    final collections = <YtMusicCollection>[];
    final songIds = <String>{};
    final collectionIds = <String>{};

    for (final rawItem in contents) {
      final item = _asMap(rawItem);
      if (item == null) continue;

      final responsive = _asMap(item['musicResponsiveListItemRenderer']);
      if (responsive != null) {
        final song = _parseBrowseSong(responsive);
        if (song != null && songIds.add(song.id)) songs.add(song);
        continue;
      }

      final twoRow = _asMap(item['musicTwoRowItemRenderer']);
      if (twoRow != null) {
        final song = _parseTwoRowSong(twoRow);
        if (song != null && songIds.add(song.id)) {
          songs.add(song);
          continue;
        }

        final collection = _parseCollection(twoRow);
        if (collection != null && collectionIds.add(collection.browseId)) {
          collections.add(collection);
        }
      }
    }

    if (songs.isEmpty && collections.isEmpty) continue;
    sections.add(
      YtMusicSection(
        title: title,
        songs: List<Song>.unmodifiable(songs),
        collections: List<YtMusicCollection>.unmodifiable(collections),
      ),
    );
  }

  return List<YtMusicSection>.unmodifiable(sections);
}

const List<String> _shelfRendererKeys = [
  'musicCarouselShelfRenderer',
  'musicShelfRenderer',
  'musicPlaylistShelfRenderer',
  'musicDescriptionShelfRenderer',
];

void _collectShelfRenderers(Object? node, List<Map<String, dynamic>> shelves) {
  if (node is Map) {
    final map = _asMap(node);
    if (map == null) return;

    for (final key in _shelfRendererKeys) {
      final shelf = _asMap(map[key]);
      if (shelf != null) shelves.add(shelf);
    }

    for (final entry in map.entries) {
      if (_shelfRendererKeys.contains(entry.key)) continue;
      _collectShelfRenderers(entry.value, shelves);
    }
  } else if (node is List) {
    for (final child in node) {
      _collectShelfRenderers(child, shelves);
    }
  }
}

String _shelfTitle(Map<String, dynamic> shelf) {
  final direct = _parseTitle(shelf['title']).trim();
  if (direct.isNotEmpty) return direct;

  final header = _asMap(shelf['header']);
  if (header == null) return '';

  final carouselHeader = _asMap(
    header['musicCarouselShelfBasicHeaderRenderer'],
  );
  final carouselTitle = _parseTitle(carouselHeader?['title']).trim();
  if (carouselTitle.isNotEmpty) return carouselTitle;

  return _parseTitle(header).trim();
}

Song? _parseBrowseSong(Map<String, dynamic> renderer) {
  final videoId = _browseVideoId(renderer);
  if (videoId == null || videoId.isEmpty) return null;

  final duration = _browseDuration(renderer);
  if (duration == null || duration <= Duration.zero) return null;
  if (duration > maxBrowseSongDuration) return null;

  final title = _responsiveTitle(renderer);
  final artist = _responsiveArtist(renderer);
  final thumbnail = _parseMusicThumbnail(renderer['thumbnail']);

  return Song(
    id: videoId,
    title: title.isEmpty ? 'Unknown' : title,
    artist: artist,
    thumbnailUrl: thumbnail,
    duration: duration,
  );
}

Song? _parseTwoRowSong(Map<String, dynamic> renderer) {
  final watch = _asMap(
    _asMap(renderer['navigationEndpoint'])?['watchEndpoint'],
  );
  final videoId = _string(watch?['videoId']);
  if (videoId == null || videoId.isEmpty) return null;

  final duration = _parseDuration(renderer['lengthText']);
  if (duration == null || duration <= Duration.zero) return null;
  if (duration > maxBrowseSongDuration) return null;

  final title = _parseTitle(renderer['title']);
  final subtitle = _parseTitle(renderer['subtitle']);
  final artist = _parseArtistText(<String, dynamic>{
    'simpleText': subtitle.contains('•') ? subtitle.split('•').first : subtitle,
  });
  final thumbnail = _parseMusicThumbnail(renderer['thumbnailRenderer']);

  return Song(
    id: videoId,
    title: title.isEmpty ? 'Unknown' : title,
    artist: artist,
    thumbnailUrl: thumbnail,
    duration: duration,
  );
}

YtMusicCollection? _parseCollection(Map<String, dynamic> renderer) {
  final navigation = _asMap(renderer['navigationEndpoint']);
  var browseId = _string(_asMap(navigation?['browseEndpoint'])?['browseId']);

  if (browseId == null || browseId.isEmpty) {
    final titleRuns = _asMap(renderer['title'])?['runs'];
    if (titleRuns is List) {
      for (final run in titleRuns) {
        final runBrowseId = _string(
          _asMap(
            _asMap(_asMap(run)?['navigationEndpoint'])?['browseEndpoint'],
          )?['browseId'],
        );
        if (runBrowseId != null && runBrowseId.isNotEmpty) {
          browseId = runBrowseId;
          break;
        }
      }
    }
  }

  if (browseId == null || browseId.isEmpty) return null;

  final title = _parseTitle(renderer['title']).trim();
  if (title.isEmpty) return null;

  return YtMusicCollection(
    title: title,
    browseId: browseId,
    subtitle: _parseTitle(renderer['subtitle']).trim(),
    thumbnailUrl: _parseMusicThumbnail(renderer['thumbnailRenderer']),
  );
}

String? _browseVideoId(Map<String, dynamic> renderer) {
  final playlistItem = _asMap(renderer['playlistItemData']);
  final fromPlaylist = _string(playlistItem?['videoId']);
  if (fromPlaylist != null && fromPlaylist.isNotEmpty) return fromPlaylist;

  final navigationWatch = _asMap(
    _asMap(renderer['navigationEndpoint'])?['watchEndpoint'],
  );
  final fromNavigation = _string(navigationWatch?['videoId']);
  if (fromNavigation != null && fromNavigation.isNotEmpty) {
    return fromNavigation;
  }

  final columns = renderer['flexColumns'];
  if (columns is List) {
    for (final column in columns) {
      final flex = _asMap(
        _asMap(column)?['musicResponsiveListItemFlexColumnRenderer'],
      );
      final runs = _asMap(flex?['text'])?['runs'];
      if (runs is! List) continue;
      for (final run in runs) {
        final watch = _asMap(
          _asMap(_asMap(run)?['navigationEndpoint'])?['watchEndpoint'],
        );
        final videoId = _string(watch?['videoId']);
        if (videoId != null && videoId.isNotEmpty) return videoId;
      }
    }
  }

  return null;
}

Duration? _browseDuration(Map<String, dynamic> renderer) {
  final fixedColumns = renderer['fixedColumns'];
  if (fixedColumns is List) {
    for (final column in fixedColumns) {
      final fixed = _asMap(
        _asMap(column)?['musicResponsiveListItemFixedColumnRenderer'],
      );
      final duration = _parseDuration(fixed?['text']);
      if (duration != null) return duration;
    }
  }

  final length = _parseDuration(renderer['lengthText']);
  if (length != null) return length;

  return _parseDuration(renderer['durationText']);
}

String _responsiveTitle(Map<String, dynamic> renderer) {
  final columns = renderer['flexColumns'];
  if (columns is List && columns.isNotEmpty) {
    final flex = _asMap(
      _asMap(columns.first)?['musicResponsiveListItemFlexColumnRenderer'],
    );
    final title = _parseTitle(flex?['text']).trim();
    if (title.isNotEmpty) return title;
  }
  return _parseTitle(renderer['title']).trim();
}

String _responsiveArtist(Map<String, dynamic> renderer) {
  final columns = renderer['flexColumns'];
  if (columns is List && columns.length > 1) {
    final flex = _asMap(
      _asMap(columns[1])?['musicResponsiveListItemFlexColumnRenderer'],
    );
    final text = _asMap(flex?['text']);
    if (text != null) {
      final artist = _parseArtistText(text);
      if (artist.isNotEmpty) return artist;
    }
  }
  return _parseArtist(renderer);
}

String _parseMusicThumbnail(Object? value) {
  final map = _asMap(value);
  if (map == null) return '';

  final music = _asMap(map['musicThumbnailRenderer']);
  final inner = _asMap(music?['thumbnail']) ?? _asMap(map['thumbnail']) ?? map;
  return _parseThumbnail(inner);
}

/// Parses `3:45` or `1:03:45` into a duration.
Duration? parseRadioDuration(String? text) {
  final trimmed = text?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;

  final parts = trimmed.split(':');
  if (parts.isEmpty || parts.length > 3) return null;

  var seconds = 0;
  for (final part in parts) {
    final value = int.tryParse(part);
    if (value == null || value < 0) return null;
    seconds = seconds * 60 + value;
  }

  if (seconds <= 0) return null;
  return Duration(seconds: seconds);
}

Map<String, dynamic>? _findPlaylistPanel(Map<String, dynamic> root) {
  final direct = _asMap(
    _dig(root, const [
      'contents',
      'singleColumnMusicWatchNextResultsRenderer',
      'tabbedRenderer',
      'watchNextTabbedResultsRenderer',
      'tabs',
      0,
      'tabRenderer',
      'content',
      'musicQueueRenderer',
      'content',
      'playlistPanelRenderer',
    ]),
  );
  if (direct != null) return direct;

  // Some responses wrap the tabs differently. Search for the panel instead of
  // failing the whole batch.
  return _findFirstMapWithKey(root, 'playlistPanelRenderer');
}

Map<String, dynamic>? _videoRenderer(Object? item) {
  final itemMap = _asMap(item);
  if (itemMap == null) return null;

  final direct = _asMap(itemMap['playlistPanelVideoRenderer']);
  if (direct != null) return direct;

  final automix = _asMap(itemMap['automixPreviewVideoRenderer']);
  if (automix != null) {
    final content = _asMap(automix['content']);
    final renderer = _asMap(content?['automixPlaylistVideoRenderer']);
    if (renderer != null) return renderer;
  }

  return null;
}

Song? _parseSong(Map<String, dynamic> renderer) {
  final videoId =
      _string(renderer['videoId']) ??
      _string(
        _dig(renderer, const [
          'navigationEndpoint',
          'watchEndpoint',
          'videoId',
        ]),
      );
  if (videoId == null || videoId.isEmpty) {
    debugLog('YTMusic radio parse: missing videoId');
    return null;
  }

  final duration = _parseDuration(renderer['lengthText']);
  if (duration == null) {
    debugLog('YTMusic radio parse: missing lengthText for $videoId');
    return null;
  }

  final title = _parseTitle(renderer['title']);
  final artist = _parseArtist(renderer);
  final thumbnail = _parseThumbnail(renderer['thumbnail']);

  return Song(
    id: videoId,
    title: title.isEmpty ? 'Unknown' : title,
    artist: artist,
    thumbnailUrl: thumbnail,
    duration: duration,
  );
}

String _parseTitle(Object? value) {
  final map = _asMap(value);
  if (map == null) return '';

  final runs = map['runs'];
  if (runs is List) {
    final buffer = StringBuffer();
    for (final run in runs) {
      final text = _string(_asMap(run)?['text']);
      if (text != null) buffer.write(text);
    }
    final joined = buffer.toString().trim();
    if (joined.isNotEmpty) return joined;
  }

  return _string(map['simpleText'])?.trim() ?? '';
}

String _parseArtist(Map<String, dynamic> renderer) {
  final byline =
      _asMap(renderer['longBylineText']) ?? _asMap(renderer['shortBylineText']);
  if (byline == null) return '';
  return _parseArtistText(byline);
}

/// Reads an artist from a runs/simpleText map, stopping before album/year or
/// view-count suffixes.
String _parseArtistText(Map<String, dynamic> byline) {
  final runs = byline['runs'];
  if (runs is List) {
    final buffer = StringBuffer();
    for (final run in runs) {
      final text = _string(_asMap(run)?['text']);
      final trimmed = text?.trim();
      if (trimmed == null || trimmed.isEmpty) continue;

      // The album and year come after a separator run.
      if (RegExp(r'^[•·|]').hasMatch(trimmed)) break;
      if (RegExp(r'^\d{4}$').hasMatch(trimmed)) break;

      // Some bylines are a single run like "Artist • Album • 2024".
      if (trimmed.contains(RegExp(r'[•·|]'))) {
        final before = trimmed.split(RegExp(r'[•·|]')).first.trim();
        if (before.isNotEmpty) buffer.write(before);
        break;
      }

      buffer.write(text);
    }

    final joined = buffer
        .toString()
        .trim()
        .replaceAll(RegExp(r'[\s,&]+$'), '')
        .trim();
    if (joined.isNotEmpty) return _stripTopic(joined);
  }

  final simple = _string(byline['simpleText'])?.trim();
  if (simple != null && simple.isNotEmpty) {
    final first = simple.split(RegExp(r'[•·|]')).first.trim();
    if (first.isNotEmpty) return _stripTopic(first);
  }

  return '';
}

String _stripTopic(String artist) {
  const suffix = ' - Topic';
  if (artist.toLowerCase().endsWith(suffix.toLowerCase())) {
    return artist.substring(0, artist.length - suffix.length).trim();
  }
  return artist;
}

String _parseThumbnail(Object? value) {
  final map = _asMap(value);
  final thumbnails = map?['thumbnails'];
  if (thumbnails is! List) return '';

  Map<String, dynamic>? best;
  var bestArea = -1;

  for (final thumbnail in thumbnails) {
    final item = _asMap(thumbnail);
    if (item == null) continue;
    final url = _string(item['url']);
    if (url == null || url.isEmpty) continue;

    final width = _int(item['width']) ?? 0;
    final height = _int(item['height']) ?? 0;
    final area = width * height;
    if (area >= bestArea) {
      bestArea = area;
      best = item;
    }
  }

  final bestUrl = _string(best?['url']);
  if (bestUrl != null && bestUrl.isNotEmpty) return bestUrl;

  for (var i = thumbnails.length - 1; i >= 0; i--) {
    final url = _string(_asMap(thumbnails[i])?['url']);
    if (url != null && url.isNotEmpty) return url;
  }

  return '';
}

Duration? _parseDuration(Object? value) {
  final map = _asMap(value);
  if (map == null) return null;

  String? text;
  final runs = map['runs'];
  if (runs is List) {
    for (final run in runs) {
      final candidate = _string(_asMap(run)?['text'])?.trim();
      if (candidate != null && candidate.isNotEmpty) {
        text = candidate;
        break;
      }
    }
  }

  text ??= _string(map['simpleText']);
  return parseRadioDuration(text);
}

String? _parseContinuation(Map<String, dynamic> panel) {
  final continuations = panel['continuations'];
  if (continuations is List) {
    for (final continuation in continuations) {
      final map = _asMap(continuation);
      if (map == null) continue;

      final data =
          _asMap(map['nextRadioContinuationData']) ??
          _asMap(map['nextContinuationData']);
      final token = _string(data?['continuation']);
      if (token != null && token.isNotEmpty) return token;

      final endpoint = _asMap(map['continuationEndpoint']);
      final command = _asMap(endpoint?['continuationCommand']);
      final commandToken = _string(command?['token']);
      if (commandToken != null && commandToken.isNotEmpty) {
        return commandToken;
      }
    }
  }

  final direct = _string(panel['continuation']);
  if (direct != null && direct.isNotEmpty) return direct;
  return null;
}

Object? _dig(Object? root, List<Object> path) {
  Object? current = root;
  for (final key in path) {
    if (key is int) {
      if (current is! List || key < 0 || key >= current.length) return null;
      current = current[key];
    } else {
      final map = _asMap(current);
      if (map == null) return null;
      current = map[key];
    }
  }
  return current;
}

Map<String, dynamic>? _findFirstMapWithKey(Object? node, String key) {
  if (node is Map) {
    final map = _asMap(node);
    if (map == null) return null;

    final value = map[key];
    if (value is Map) return _asMap(value);

    for (final child in map.values) {
      final found = _findFirstMapWithKey(child, key);
      if (found != null) return found;
    }
  } else if (node is List) {
    for (final child in node) {
      final found = _findFirstMapWithKey(child, key);
      if (found != null) return found;
    }
  }
  return null;
}

Map<String, dynamic>? _asMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

String? _string(Object? value) {
  if (value is String) return value;
  if (value is num) return value.toString();
  return null;
}

int? _int(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}
