import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt;

import '../../core/utils/debug_log.dart';
import '../../domain/models/song.dart';
import '../../domain/models/video_metadata.dart';
import 'media_http.dart';
import 'radio_service.dart';
import 'song_filters.dart';
import 'visionos_client.dart';
import 'youtube_exceptions.dart';

/// One playlist returned by [YoutubeService.searchPlaylists].
class YoutubePlaylistResult {
  const YoutubePlaylistResult({
    required this.id,
    required this.title,
    this.videoCount = 0,
    this.thumbnailUrl = '',
  });

  final String id;
  final String title;
  final int videoCount;
  final String thumbnailUrl;
}

/// A byte range opened from a resolved YouTube stream.
class OpenedAudioStream {
  const OpenedAudioStream({
    required this.stream,
    required this.statusCode,
    required this.contentLength,
    required this.offset,
    required this.totalBytes,
    required this.contentType,
    this.usedRangeParam = true,
    this.headerMode,
  });

  /// The bytes returned by the request.
  final Stream<List<int>> stream;

  /// HTTP status returned by YouTube (200 or 206).
  final int statusCode;

  /// Number of bytes in [stream].
  final int contentLength;

  /// Byte position in the full media where [stream] starts.
  final int offset;

  /// Total size of the full media in bytes.
  final int totalBytes;

  /// MIME type of the stream, such as `video/mp4`.
  final String contentType;

  /// Whether the range was requested with the `range` URL parameter instead of
  /// an HTTP `Range` header.
  final bool usedRangeParam;

  /// Header/range strategy that produced this response (for example
  /// `param-min`, `header-min`, `param-full`, `header-full`).
  final String? headerMode;
}

/// Fetches the raw stream manifest for [videoId] using exactly one player
/// client.
///
/// The default implementation talks to YouTube. Tests inject a fake so the
/// client fallback chain can be exercised without any network access.
typedef YoutubeManifestResolver =
    Future<yt.StreamManifest> Function(
      String videoId,
      yt.YoutubeApiClient client,
    );

/// An audio stream together with the video id and player client it was
/// resolved from.
///
/// When an alternate upload is used, [videoId] differs from the original
/// [Song.id] while the UI keeps showing the original song's metadata.
class ResolvedAudioStream {
  ResolvedAudioStream({
    required this.videoId,
    required this.streamInfo,
    this.clientLabel = 'unknown',
    String? userAgent,
    this.headers = const {},
    this.visitorData,
    DateTime? resolvedAt,
  }) : userAgent =
           userAgent ?? yt.YoutubeHttpClient.defaultHeaders['user-agent'] ?? '',
       resolvedAt = resolvedAt ?? DateTime.now();

  final String videoId;
  final yt.StreamInfo streamInfo;

  /// Label of the player client that produced [streamInfo].
  final String clientLabel;

  /// User-Agent the player client used for its own player request.
  ///
  /// Media requests replay the same User-Agent so googlevideo sees a request
  /// that matches the client that issued the URL.
  final String userAgent;

  /// Headers that must accompany every googlevideo request for this result.
  ///
  /// Captured when the URL is produced so a cached/prefetched stream is always
  /// fetched with the client identity that signed it, never with whatever the
  /// resolver happens to be using later.
  final Map<String, String> headers;

  /// The visitor id that produced this result, if the client sent one.
  final String? visitorData;

  /// Audio itag selected for this result.
  int get itag => streamInfo.tag;

  /// Total byte length of the selected stream.
  int get contentLength => streamInfo.size.totalBytes;

  /// When [streamInfo]'s URL was resolved. Used for expiry diagnostics.
  final DateTime resolvedAt;
}

/// The slice of [YoutubeService] used by the local playback source.
///
/// Extracted so stream-range behaviour can be tested with fakes and without
/// contacting YouTube.
abstract interface class AudioStreamProvider {
  Future<ResolvedAudioStream> resolvePlaybackAudio(
    String videoId, {
    bool forceRefresh = false,
    String? preferredClient,

    /// Client that must be tried after every other client. Recovery uses this
    /// to prefer a different client when the current one starts rejecting
    /// ranges.
    String? avoidClient,
  });

  Future<OpenedAudioStream> openAudioStream(
    yt.StreamInfo streamInfo, {
    required int start,
    int? end,
    String? clientLabel,
    DateTime? resolvedAt,
    String? userAgent,
    Map<String, String>? headers,
    String? visitorData,
  });

  /// Records a failed range request. [afterFirstChunk] is true when the request
  /// did not start at byte zero, which is the signature of a throttled or
  /// expired URL rather than an unusable video.
  void noteRangeFailure(String clientLabel, {required bool afterFirstChunk});

  /// Records a successful range request, clearing earlier late-range failures.
  void noteRangeSuccess(String clientLabel, {required bool afterFirstChunk});

  /// Fetches a fresh in-memory visitor id before a re-resolve after a 403.
  Future<void> refreshVisitorData();

  /// Last-resort download through the YouTube package's own stream client.
  ///
  /// Returns `null` when no package downloader is available.
  Stream<List<int>>? openPackageDownloadStream(ResolvedAudioStream resolved);
}

/// On-device gateway to YouTube search, metadata and audio stream resolution.
///
/// Resolved stream URLs are cached in RAM for 10 minutes so replaying or
/// resuming a song does not contact YouTube again. They are never persisted and
/// never stored on [Song].
class YoutubeService implements RadioSource, AudioStreamProvider {
  YoutubeService._(
    this._client,
    this._httpClient,
    this._ownsClient,
    this._ownsHttpClient,
    this._manifestResolver,
    this._visionOsClient,
    this._debugProbes,
    this._mediaHttp,
  ) {
    final visionOsEntries = <_StreamClientEntry>[];
    final visionOs = _visionOsClient;
    if (visionOs != null) {
      for (final variant in VisionOsClient.variants) {
        visionOsEntries.add(
          _StreamClientEntry.custom(
            label: variant.label,
            resolver: (videoId) => visionOs.getManifest(videoId, variant),
            userAgent: variant.userAgent,
            mediaHeaders: {
              'X-YouTube-Client-Name': VisionOsClient.clientId,
              'X-YouTube-Client-Version': variant.clientVersion,
            },
          ),
        );
      }
    }
    if (visionOsEntries.isEmpty) {
      _streamClients = [..._baseStreamClients];
    } else {
      // Recovery order requested for 403s: visionos -> visionos-1.04 -> ios ->
      // the remaining clients. The Safari-UA VISIONOS variant stays available
      // later in the chain.
      final primaryVariants = visionOsEntries
          .where((entry) => entry.label != 'visionos-safari')
          .toList(growable: false);
      final safariVariants = visionOsEntries
          .where((entry) => entry.label == 'visionos-safari')
          .toList(growable: false);
      final orderedBase = [..._baseStreamClients];
      final iosEntry = orderedBase.firstWhere((entry) => entry.label == 'ios');
      orderedBase
        ..remove(iosEntry)
        ..insert(0, iosEntry);
      _streamClients = [
        ...primaryVariants,
        ...orderedBase,
        ...safariVariants,
        _webRemixEntry,
      ];
    }
  }

  factory YoutubeService({
    yt.YoutubeExplode? client,
    yt.YoutubeHttpClient? httpClient,
    YoutubeManifestResolver? manifestResolver,
    VisionOsClient? visionOsClient,
  }) {
    // One pinned dart:io HttpClient backs the VISIONOS player requests, the
    // package's YoutubeExplode client and every googlevideo request.
    final mediaHttp = (httpClient == null && client == null) ? MediaHttp() : null;
    final yt.YoutubeHttpClient sharedHttp;
    if (httpClient != null) {
      sharedHttp = httpClient;
    } else if (mediaHttp != null) {
      sharedHttp = _ManifestProbeTolerantHttpClient(mediaHttp.client);
    } else {
      sharedHttp = yt.YoutubeHttpClient();
    }
    final visionOs = _buildVisionOsClient(
      injected: visionOsClient,
      manifestResolver: manifestResolver,
      httpClient: mediaHttp?.client ?? sharedHttp,
    );

    if (client != null) {
      return YoutubeService._(
        client,
        sharedHttp,
        false,
        httpClient == null,
        manifestResolver ??
            (videoId, apiClient) => client.videos.streamsClient.getManifest(
              videoId,
              ytClients: [apiClient],
              requireWatchPage: false,
            ),
        visionOs,
        // Probe downloads compete with playback bandwidth; keep them off by
        // default even in debug builds.
        false,
        mediaHttp,
      );
    }

    final youtube = yt.YoutubeExplode(httpClient: sharedHttp);
    return YoutubeService._(
      youtube,
      sharedHttp,
      true,
      false,
      manifestResolver ??
          (videoId, apiClient) => youtube.videos.streamsClient.getManifest(
            videoId,
            ytClients: [apiClient],
            requireWatchPage: false,
          ),
      visionOs,
      false,
      mediaHttp,
    );
  }

  /// Builds the VISIONOS client unless the caller injected a full manifest
  /// resolver for tests. A test that wants VISIONOS passes its own client.
  static VisionOsClient? _buildVisionOsClient({
    required VisionOsClient? injected,
    required YoutubeManifestResolver? manifestResolver,
    required http.Client httpClient,
  }) {
    if (injected != null) return injected;
    if (manifestResolver != null) return null;
    return VisionOsClient(httpClient: httpClient);
  }

  final yt.YoutubeExplode _client;
  final yt.YoutubeHttpClient _httpClient;
  final bool _ownsClient;
  final bool _ownsHttpClient;
  final YoutubeManifestResolver _manifestResolver;
  final VisionOsClient? _visionOsClient;

  /// Shared IP-pinned HTTP layer owned by this service (null when the caller
  /// injected its own HTTP client or package client).
  final MediaHttp? _mediaHttp;

  /// Runs the debug-only plain-download comparison. Disabled when tests inject
  /// a manifest resolver so they never touch the network.
  final bool _debugProbes;

  /// VISIONOS variants first, then the fastest mobile clients, then the rest.
  late final List<_StreamClientEntry> _streamClients;

  /// Resolved streams live in RAM only and expire after 10 minutes.
  static const Duration _streamCacheTtl = Duration(minutes: 10);
  static const int _maxCachedStreams = 32;
  static const Duration _rateLimitCooldown = Duration(seconds: 60);

  /// Network calls never run unbounded. A timeout is mapped to
  /// [NoNetworkException] so screens can offer Retry instead of hanging.
  static const Duration _metadataTimeout = Duration(seconds: 15);
  static const Duration _streamTimeout = Duration(seconds: 20);

  /// One manifest resolve (whole client chain plus its single retry) never
  /// runs longer than this, so a stuck resolve cannot block playback for a
  /// minute.
  static const Duration _resolveTimeout = Duration(seconds: 15);

  /// Each player client gets this long before the next one is tried.
  static const Duration _perClientTimeout = Duration(seconds: 6);

  /// Pause before retrying the whole client chain once.
  static const Duration _chainRetryDelay = Duration(seconds: 1);

  /// Player clients tried one at a time, in the order that works best for
  /// audio on mobile devices. VISIONOS is prepended when it is available: it is
  /// not asked for a proof-of-origin token yet, unlike the mobile clients.
  static final List<_StreamClientEntry> _baseStreamClients = [
    _StreamClientEntry('androidVr', yt.YoutubeApiClient.androidVr),
    _StreamClientEntry('ios', yt.YoutubeApiClient.ios),
    _StreamClientEntry('safari', yt.YoutubeApiClient.safari),
    _StreamClientEntry('androidMusic', yt.YoutubeApiClient.androidMusic),
    _StreamClientEntry('mweb', yt.YoutubeApiClient.mweb),
    _StreamClientEntry('tv', yt.YoutubeApiClient.tv),
    _StreamClientEntry('android', yt.YoutubeApiClient.android),
  ];

  /// YouTube Music web client, tried after the whole VISIONOS/iOS chain when
  /// VISIONOS is enabled.
  static const _StreamClientEntry _webRemixEntry = _StreamClientEntry(
    'webRemix',
    _webRemixClient,
  );

  static const yt.YoutubeApiClient _webRemixClient = yt.YoutubeApiClient({
    'context': {
      'client': {
        'clientName': 'WEB_REMIX',
        'clientVersion': '1.20250310.01.00',
        'hl': 'en',
        'gl': 'IN',
        'userAgent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
            'AppleWebKit/537.36 (KHTML, like Gecko) '
            'Chrome/124.0.0.0 Safari/537.36',
      },
    },
  }, 'https://music.youtube.com/youtubei/v1/player?prettyPrint=false');

  final Map<String, ResolvedAudioStream> _streamCache = {};

  /// One in-flight resolve per video id. Player, history, prefetch and radio
  /// all funnel through here so a single song never triggers parallel manifest
  /// requests.
  final Map<String, Future<ResolvedAudioStream>> _inflightResolves = {};

  /// The client that most recently produced a playable stream. Tried first on
  /// the next resolve so the common case needs only one request.
  _StreamClientEntry? _lastWorkingClient;

  /// Per-client range failure counts, kept only for the debug report.
  ///
  /// Clients are never reordered because of these counts: a throttled client
  /// is often the only client that resolves at all, so demoting it would make
  /// the song unplayable.
  final Map<String, int> _clientRangeFailures = {};

  /// Header/range mode that last worked for each client variant, remembered in
  /// memory only so the next request for that variant starts with what works.
  final Map<String, String> _preferredHeaderModes = {};

  /// Rolling success counters per (client variant, header mode, IP family).
  final MediaStats _mediaStats = MediaStats(window: 10);

  @visibleForTesting
  Map<String, String> get debugPreferredHeaderModes =>
      Map.unmodifiable(_preferredHeaderModes);

  @visibleForTesting
  String get debugLastMediaStatsSummary => _mediaStats.lastSummary;

  /// Video ids already probed with the package's own downloader.
  final Set<String> _packageDownloadProbes = {};

  /// `videoId:client` pairs already probed with a plain download.
  final Set<String> _plainDownloadProbes = {};

  DateTime? _rateLimitedUntil;

  /// Curated queries behind [getTrending].
  ///
  /// YoutubeExplode has no charts or trending feed, so these are ordinary
  /// search queries. Unknown categories fall back to `trending`.
  static const Map<String, String> _trendingQueries = {
    'trending': 'trending songs India',
    'newReleases': 'new bollywood songs',
    'top': 'top hindi songs',
  };

  /// Maximum number of songs returned by [getTrending].
  static const int _maxTrendingResults = 20;

  /// Searches YouTube and returns playable songs only.
  @override
  Future<List<Song>> search(String query) async {
    final trimmedQuery = query.trim();
    if (trimmedQuery.isEmpty) return const [];

    try {
      final results = await _client.search
          .search(trimmedQuery)
          .timeout(_metadataTimeout);
      return _mapVideos(results);
    } catch (error, stackTrace) {
      _rethrowMapped(
        error,
        operation: _YoutubeOperation.metadata,
        stackTrace: stackTrace,
      );
    }
  }

  /// Returns songs for a Home section using curated search queries.
  ///
  /// Supported [category] values are `trending`, `newReleases`, and `top`.
  /// Results are filtered to song-length videos, dropping obvious mixes,
  /// compilations, and full albums. Stream URLs are never stored.
  @override
  Future<List<Song>> getTrending({String category = 'trending'}) async {
    final query = _trendingQueries[category] ?? _trendingQueries['trending']!;
    final results = await search(query);

    return results
        .where(isPlayableSong)
        .take(_maxTrendingResults)
        .toList(growable: false);
  }

  /// Searches YouTube playlists and returns lightweight metadata.
  ///
  /// Used by Home for optional `<language> top 50`/`hits` cover cards. Stream
  /// URLs are never part of the result.
  Future<List<YoutubePlaylistResult>> searchPlaylists(String query) async {
    final trimmedQuery = query.trim();
    if (trimmedQuery.isEmpty) return const [];

    try {
      final results = await _client.search
          .searchContent(trimmedQuery, filter: yt.TypeFilters.playlist)
          .timeout(_metadataTimeout);

      final playlists = <YoutubePlaylistResult>[];
      final seen = <String>{};
      for (final result in results) {
        if (result is! yt.SearchPlaylist) continue;
        final id = result.id.value;
        if (!seen.add(id)) continue;
        playlists.add(
          YoutubePlaylistResult(
            id: id,
            title: result.title,
            videoCount: result.videoCount,
            thumbnailUrl: result.thumbnails.isEmpty
                ? ''
                : result.thumbnails.last.url.toString(),
          ),
        );
      }
      return playlists;
    } catch (error, stackTrace) {
      _rethrowMapped(
        error,
        operation: _YoutubeOperation.metadata,
        stackTrace: stackTrace,
      );
    }
  }

  /// Loads up to [limit] playable songs from a YouTube playlist.
  ///
  /// Home uses this for cover cards whose songs are only fetched when the list
  /// is opened.
  Future<List<Song>> getPlaylistSongs(
    String playlistId, {
    int limit = 50,
  }) async {
    try {
      final videos = await _collectPlaylistVideos(
        playlistId,
        limit,
      ).timeout(_metadataTimeout);
      return _mapVideos(videos);
    } catch (error, stackTrace) {
      _rethrowMapped(
        error,
        operation: _YoutubeOperation.metadata,
        stackTrace: stackTrace,
      );
    }
  }

  Future<List<yt.Video>> _collectPlaylistVideos(
    String playlistId,
    int limit,
  ) async {
    final videos = <yt.Video>[];
    await for (final video in _client.playlists.getVideos(playlistId)) {
      videos.add(video);
      if (videos.length >= limit) break;
    }
    return videos;
  }

  /// Resolves a playable audio stream for [videoId].
  ///
  /// A resolved stream is cached in memory for [_streamCacheTtl]. Concurrent
  /// callers for the same id share a single in-flight resolution so the player,
  /// history, prefetch and radio never trigger parallel manifest requests.
  /// Use [forceRefresh] to bypass the cache after a stream expires; a playback
  /// source then passes [preferredClient] so the client that served the song is
  /// tried before the rest of the chain, or [avoidClient] so recovery tries a
  /// genuinely different client first.
  ///
  /// Each player client is tried in turn and only the first playable audio
  /// stream is kept. If every client fails, the whole chain is retried once.
  @override
  Future<ResolvedAudioStream> resolvePlaybackAudio(
    String videoId, {
    bool forceRefresh = false,
    String? preferredClient,
    String? avoidClient,
  }) {
    final cached = _streamCache[videoId];
    if (!forceRefresh &&
        cached != null &&
        DateTime.now().difference(cached.resolvedAt) < _streamCacheTtl) {
      return Future.value(cached);
    }

    final inflight = _inflightResolves[videoId];
    if (inflight != null) return inflight;

    final future = _resolveWithRetry(
      videoId,
      preferredClient: preferredClient,
      avoidClient: avoidClient,
    ).timeout(
      _resolveTimeout,
      onTimeout: () {
        debugPrint(
          '[UrlInfo] phase=resolve-timeout video=$videoId '
          'timeout=${_resolveTimeout.inSeconds}s',
        );
        throw TimeoutException(
          'Resolving the audio stream took longer than '
          '${_resolveTimeout.inSeconds}s.',
          _resolveTimeout,
        );
      },
    );
    _inflightResolves[videoId] = future;
    future.whenComplete(() {
      if (identical(_inflightResolves[videoId], future)) {
        _inflightResolves.remove(videoId);
      }
    }).ignore();
    return future;
  }

  /// Age of a still-valid cached stream, or `null` when the next resolve would
  /// contact YouTube. Debug diagnostics only; it never changes resolution.
  Duration? cachedStreamAge(String videoId) {
    final cached = _streamCache[videoId];
    if (cached == null) return null;
    final age = DateTime.now().difference(cached.resolvedAt);
    return age < _streamCacheTtl ? age : null;
  }

  /// Resolves only the raw stream info for [videoId].
  ///
  /// Kept for callers that do not need client or expiry metadata.
  Future<yt.StreamInfo> resolvePlaybackStream(
    String videoId, {
    bool forceRefresh = false,
  }) async {
    final resolved = await resolvePlaybackAudio(
      videoId,
      forceRefresh: forceRefresh,
    );
    return resolved.streamInfo;
  }

  /// Resolves [song], falling back to another upload of the same title and
  /// artist when the original video cannot be played.
  ///
  /// The original [Song] metadata is never changed; only the audio source that
  /// backs playback changes. Returns `null` when no alternate upload is
  /// playable.
  Future<ResolvedAudioStream?> resolveAlternateStream(
    Song song, {
    Set<String> excludeVideoIds = const {},
  }) async {
    final candidates = await _findAlternateUploads(song, excludeVideoIds);
    for (final candidate in candidates) {
      try {
        final resolved = await resolvePlaybackAudio(candidate.id);
        debugLog('[StreamResolve] alternate for ${song.id} -> ${candidate.id}');
        return resolved;
      } catch (error) {
        debugLog(
          '[StreamResolve] alternate ${candidate.id} failed: '
          '${_classifyStreamError(error)}',
        );
      }
    }
    return null;
  }

  /// Downloads the full audio through the YouTube package's own stream client
  /// in debug builds and logs whether it completes.
  ///
  /// This is a diagnostic for throttled URLs that reject our direct range
  /// request: the package already handles chunking, headers and manifest
  /// refresh, so a completed probe means playback should reuse that engine.
  /// Only the first failure per video triggers a probe.
  Future<bool> debugProbePackageDownload(ResolvedAudioStream resolved) async {
    if (!kDebugMode) return false;
    if (!_packageDownloadProbes.add(resolved.videoId)) return false;

    final total = resolved.streamInfo.size.totalBytes;
    final stopwatch = Stopwatch()..start();
    var bytes = 0;
    try {
      await for (final chunk
          in _client.videos.streamsClient
              .get(resolved.streamInfo)
              .timeout(const Duration(seconds: 90))) {
        bytes += chunk.length;
        if (bytes >= total) break;
      }
      final completed = bytes >= total;
      debugLog(
        '[StreamProbe] ${resolved.videoId} client=${resolved.clientLabel} '
        'package-download bytes=$bytes/$total completed=$completed '
        'elapsed=${stopwatch.elapsedMilliseconds}ms',
      );
      return completed;
    } catch (error) {
      debugLog(
        '[StreamProbe] ${resolved.videoId} client=${resolved.clientLabel} '
        'package-download bytes=$bytes/$total completed=false '
        'elapsed=${stopwatch.elapsedMilliseconds}ms '
        'error=${error.runtimeType}: $error',
      );
      return false;
    }
  }

  Future<List<Song>> _findAlternateUploads(
    Song song,
    Set<String> excludeVideoIds,
  ) async {
    final title = song.title.trim();
    final artist = song.artist.trim();
    if (title.isEmpty) return const [];
    final query = artist.isEmpty ? title : '$title $artist';

    try {
      final results = await search(query);
      final seen = <String>{song.id, ...excludeVideoIds};
      final matches = <Song>[];
      for (final candidate in results) {
        if (!seen.add(candidate.id)) continue;
        if (!_looksLikeSameSong(song, candidate)) continue;
        matches.add(candidate);
        if (matches.length >= 2) break;
      }
      return matches;
    } catch (error) {
      debugLog(
        '[StreamResolve] alternate search failed: '
        '${_classifyStreamError(error)}',
      );
      return const [];
    }
  }

  bool _looksLikeSameSong(Song original, Song candidate) {
    final originalTitle = normalizeSongTitle(original.title);
    final candidateTitle = normalizeSongTitle(candidate.title);
    if (originalTitle.isEmpty || candidateTitle.isEmpty) return false;

    final titleMatches =
        originalTitle == candidateTitle ||
        originalTitle.contains(candidateTitle) ||
        candidateTitle.contains(originalTitle);

    final originalArtist = original.artist.toLowerCase().trim();
    final candidateArtist = candidate.artist.toLowerCase().trim();
    final artistMatches =
        originalArtist.isEmpty ||
        candidateArtist.isEmpty ||
        originalArtist.contains(candidateArtist) ||
        candidateArtist.contains(originalArtist);

    return titleMatches && artistMatches;
  }

  /// Runs the client chain, retrying it once after a short pause.
  Future<ResolvedAudioStream> _resolveWithRetry(
    String videoId, {
    String? preferredClient,
    String? avoidClient,
  }) async {
    final limitedUntil = _rateLimitedUntil;
    if (limitedUntil != null && DateTime.now().isBefore(limitedUntil)) {
      throw const RateLimitedException();
    }

    Object? lastError;
    StackTrace? lastStackTrace;
    final clock = Stopwatch()..start();
    try {
      return await _resolveStreamFromChain(
        videoId,
        preferredClient: preferredClient,
        avoidClient: avoidClient,
        clock: clock,
      );
    } catch (error, stackTrace) {
      lastError = error;
      lastStackTrace = stackTrace;
      debugLog(
        '[StreamResolve] $videoId full chain failed '
        '(${_classifyStreamError(error)}); retrying once',
      );
    }

    if (clock.elapsed + _chainRetryDelay >= _resolveTimeout) {
      _rethrowMapped(
        lastError,
        operation: _YoutubeOperation.stream,
        stackTrace: lastStackTrace,
      );
    }

    await Future<void>.delayed(_chainRetryDelay);
    try {
      return await _resolveStreamFromChain(
        videoId,
        preferredClient: preferredClient,
        avoidClient: avoidClient,
        clock: clock,
      );
    } catch (error, stackTrace) {
      lastError = error;
      lastStackTrace = stackTrace;
    }

    _rethrowMapped(
      lastError,
      operation: _YoutubeOperation.stream,
      stackTrace: lastStackTrace,
    );
  }

  /// Tries each client once and stops at the first playable audio stream.
  Future<ResolvedAudioStream> _resolveStreamFromChain(
    String videoId, {
    String? preferredClient,
    String? avoidClient,
    required Stopwatch clock,
  }) async {
    Object? lastError;
    StackTrace? lastStackTrace;

    for (final entry in _clientOrder(
      preferredClient: preferredClient,
      avoidClient: avoidClient,
    )) {
      if (clock.elapsed >= _resolveTimeout) {
        debugPrint(
          '[UrlInfo] phase=resolve-deadline video=$videoId '
          'after=${clock.elapsedMilliseconds}ms',
        );
        break;
      }
      final stopwatch = Stopwatch()..start();
      try {
        final manifest = await _resolveManifest(
          entry,
          videoId,
        ).timeout(_perClientTimeout);
        stopwatch.stop();

        final selected = _selectAudioStream(manifest);
        if (selected == null) {
          throw const StreamResolveException(
            'No playable audio stream in the manifest.',
          );
        }

        final visitor = VisitorDataStore.current;
        final resolved = ResolvedAudioStream(
          videoId: videoId,
          streamInfo: selected,
          clientLabel: entry.label,
          userAgent: _userAgentFor(entry),
          headers: _mediaHeadersFor(entry, visitor),
          visitorData: visitor,
          resolvedAt: DateTime.now(),
        );
        _lastWorkingClient = entry;
        debugLog(
          '[StreamResolve] $videoId client=${entry.label} result=ok '
          'elapsed=${stopwatch.elapsedMilliseconds}ms tag=${selected.tag} '
          'codec=${selected.codec.mimeType} '
          'container=${selected.container} '
          'throttled=${selected.isThrottled} '
          'size=${selected.size.totalBytes} '
          'headers=${resolved.headers.keys.join(',')} '
          'visitor=${visitor == null ? 'none' : 'present(${visitor.length})'}',
        );
        debugPrint(
          describeMediaUrl(
            selected,
            client: entry.label,
            phase: 'resolve',
            note: 'itag=${selected.tag} elapsed=${stopwatch.elapsedMilliseconds}ms',
          ),
        );
        _cacheStream(videoId, resolved);
        if (kDebugMode) unawaited(_debugProbePlainDownload(resolved));
        return resolved;
      } catch (error, stackTrace) {
        stopwatch.stop();
        lastError = error;
        lastStackTrace = stackTrace;
        debugLog(
          '[StreamResolve] $videoId client=${entry.label} '
          'result=${_classifyStreamError(error)} '
          'elapsed=${stopwatch.elapsedMilliseconds}ms '
          'error=${error.runtimeType}: $error',
        );
      }
    }

    if (lastError != null) {
      Error.throwWithStackTrace(
        lastError,
        lastStackTrace ?? StackTrace.current,
      );
    }
    throw const StreamResolveException(
      'This video has no playable audio stream available.',
    );
  }

  Future<yt.StreamManifest> _resolveManifest(
    _StreamClientEntry entry,
    String videoId,
  ) {
    final resolver = entry.resolver;
    if (resolver != null) return resolver(videoId);
    final client = entry.client;
    if (client == null) {
      throw StateError('Player client ${entry.label} has no resolver.');
    }
    return _manifestResolver(videoId, client);
  }

  /// Downloads the full audio and exercises a middle/end seek with the same
  /// plain HTTP path the player uses, then logs the result.
  ///
  /// This is debug-only and runs once per video and client. It is the direct
  /// comparison between VISIONOS and iOS: status codes, byte counts, User-Agent
  /// and whether the range parameter or header was used.
  Future<void> _debugProbePlainDownload(ResolvedAudioStream resolved) async {
    if (!kDebugMode || !_debugProbes) return;
    final key = '${resolved.videoId}:${resolved.clientLabel}';
    if (!_plainDownloadProbes.add(key)) return;

    final total = resolved.streamInfo.size.totalBytes;
    if (total <= 0) return;

    final stopwatch = Stopwatch()..start();
    var bytes = 0;
    int? status;
    var mode = '?';
    try {
      final opened = await openAudioStream(
        resolved.streamInfo,
        start: 0,
        end: total,
        clientLabel: resolved.clientLabel,
        resolvedAt: resolved.resolvedAt,
        userAgent: resolved.userAgent,
        headers: resolved.headers,
        visitorData: resolved.visitorData,
      );
      status = opened.statusCode;
      mode = opened.usedRangeParam ? 'param' : 'header';
      await for (final chunk in opened.stream) {
        bytes += chunk.length;
      }
      debugLog(
        '[StreamProbe] ${resolved.videoId} client=${resolved.clientLabel} '
        'plain-download range=0-${total - 1} status=$status bytes=$bytes/$total '
        'mode=$mode ua=${resolved.userAgent} completed=${bytes >= total} '
        'elapsed=${stopwatch.elapsedMilliseconds}ms',
      );
    } catch (error) {
      debugLog(
        '[StreamProbe] ${resolved.videoId} client=${resolved.clientLabel} '
        'plain-download range=0-${total - 1} status=${status ?? 'error'} '
        'bytes=$bytes/$total mode=$mode ua=${resolved.userAgent} '
        'completed=false elapsed=${stopwatch.elapsedMilliseconds}ms '
        'error=${error.runtimeType}: $error',
      );
    }

    final middleStart = total ~/ 2;
    await _debugProbeSeek(
      resolved,
      label: 'middle',
      start: middleStart,
      end: math.min(middleStart + 128 * 1024, total),
    );
    await _debugProbeSeek(
      resolved,
      label: 'end',
      start: math.max(0, total - 128 * 1024),
      end: total,
    );
  }

  Future<void> _debugProbeSeek(
    ResolvedAudioStream resolved, {
    required String label,
    required int start,
    required int end,
  }) async {
    if (end <= start) return;
    final stopwatch = Stopwatch()..start();
    var bytes = 0;
    int? status;
    var mode = '?';
    try {
      final opened = await openAudioStream(
        resolved.streamInfo,
        start: start,
        end: end,
        clientLabel: resolved.clientLabel,
        resolvedAt: resolved.resolvedAt,
        userAgent: resolved.userAgent,
        headers: resolved.headers,
        visitorData: resolved.visitorData,
      );
      status = opened.statusCode;
      mode = opened.usedRangeParam ? 'param' : 'header';
      await for (final chunk in opened.stream) {
        bytes += chunk.length;
      }
      debugLog(
        '[StreamProbe] ${resolved.videoId} client=${resolved.clientLabel} '
        'plain-seek=$label range=$start-${end - 1} status=$status '
        'bytes=$bytes/${end - start} mode=$mode '
        'elapsed=${stopwatch.elapsedMilliseconds}ms',
      );
    } catch (error) {
      debugLog(
        '[StreamProbe] ${resolved.videoId} client=${resolved.clientLabel} '
        'plain-seek=$label range=$start-${end - 1} status=${status ?? 'error'} '
        'bytes=$bytes/${end - start} mode=$mode '
        'elapsed=${stopwatch.elapsedMilliseconds}ms '
        'error=${error.runtimeType}: $error',
      );
    }
  }

  /// Builds the client order for one resolve.
  ///
  /// The preferred client (the one that served this song) and the last working
  /// client are tried first. When [avoidClient] is set, every other client is
  /// tried before it, so a 403 recovery can obtain a URL from a different
  /// player client. Late-range failures never demote a client: a throttled
  /// client is frequently the only client that resolves at all.
  List<_StreamClientEntry> _clientOrder({
    String? preferredClient,
    String? avoidClient,
  }) {
    final ordered = <_StreamClientEntry>[];

    void add(_StreamClientEntry? entry) {
      if (entry == null) return;
      if (ordered.contains(entry)) return;
      ordered.add(entry);
    }

    if (preferredClient != null && preferredClient != avoidClient) {
      add(_entryForLabel(preferredClient));
    }
    if (avoidClient == null) add(_lastWorkingClient);

    // Recovery after a rejection starts with the client *after* the one that
    // failed (visionos -> visionos-1.04 -> ios -> the rest), while still
    // keeping the failed client as the very last resort.
    final rotated = <_StreamClientEntry>[];
    final avoidIndex = avoidClient == null
        ? -1
        : _streamClients.indexWhere((entry) => entry.label == avoidClient);
    if (avoidIndex >= 0) {
      rotated.addAll(_streamClients.skip(avoidIndex + 1));
      rotated.addAll(_streamClients.take(avoidIndex));
    } else {
      rotated.addAll(_streamClients);
    }
    for (final entry in rotated) {
      add(entry);
    }
    if (avoidClient != null) add(_entryForLabel(avoidClient));
    return ordered;
  }

  /// User-Agent the player client uses for its own YouTube requests.
  String _userAgentFor(_StreamClientEntry entry) {
    final configured = entry.userAgent;
    if (configured != null && configured.isNotEmpty) return configured;
    final value = entry.client?.payload['context']?['client']?['userAgent'];
    if (value is String && value.trim().isNotEmpty) return value;
    return yt.YoutubeHttpClient.defaultHeaders['user-agent'] ?? '';
  }

  /// Headers that must be replayed on googlevideo requests for [entry].
  ///
  /// Captured together with the resolved URL so a cached or prefetched result
  /// keeps the exact client identity and visitor id that signed it.
  Map<String, String> _mediaHeadersFor(
    _StreamClientEntry? entry,
    String? visitorData,
  ) {
    final headers = <String, String>{};
    if (entry != null) {
      headers.addAll(entry.mediaHeaders);
      final client = entry.client;
      if (client != null) {
        final clientContext = client.payload['context']?['client'];
        final clientName = clientContext?['clientName'];
        final clientVersion = clientContext?['clientVersion'];
        if (clientName is String) {
          headers['X-Youtube-Client-Name'] = clientName;
        }
        if (clientVersion is String) {
          headers['X-Youtube-Client-Version'] = clientVersion;
        }
      }
    }
    if (visitorData != null && visitorData.isNotEmpty) {
      headers['X-Goog-Visitor-Id'] = visitorData;
    }
    return headers;
  }

  _StreamClientEntry? _entryForLabel(String label) {
    for (final entry in _streamClients) {
      if (entry.label == label) return entry;
    }
    return null;
  }

  @override
  void noteRangeFailure(String clientLabel, {required bool afterFirstChunk}) {
    if (clientLabel == 'unknown') return;
    final count = (_clientRangeFailures[clientLabel] ?? 0) + 1;
    _clientRangeFailures[clientLabel] = count;
    debugLog(
      '[StreamClient] $clientLabel range failures=$count '
      'afterFirstChunk=$afterFirstChunk keptInChain=true',
    );
  }

  @override
  void noteRangeSuccess(String clientLabel, {required bool afterFirstChunk}) {
    if (clientLabel == 'unknown') return;
    if (_clientRangeFailures.remove(clientLabel) != null) {
      debugLog('[StreamClient] $clientLabel range failures cleared');
    }
  }

  /// Fetches a fresh visitor id (in memory only) before re-resolving after a
  /// googlevideo rejection.
  @override
  Future<void> refreshVisitorData() async {
    final visionOs = _visionOsClient;
    try {
      if (visionOs != null) {
        await visionOs.refreshVisitorData().timeout(_perClientTimeout);
      } else {
        VisitorDataStore.invalidate();
      }
    } catch (error) {
      VisitorDataStore.invalidate();
      debugPrint(
        '[AudioRecovery] visitor refresh failed '
        'error=${mediaErrorSummary(error)}',
      );
    }
    debugPrint(
      '[AudioRecovery] visitor refresh '
      'result=${VisitorDataStore.current == null ? 'none' : 'present'}',
    );
  }

  /// Last-resort download through the package's own stream client.
  ///
  /// Uses the same resolved audio stream info and the shared pinned HTTP
  /// client. The package handles its own chunking, retries and manifest
  /// refresh. Returns `null` when the package client cannot open a stream.
  @override
  Stream<List<int>>? openPackageDownloadStream(ResolvedAudioStream resolved) {
    try {
      debugPrint(
        '[StreamProbe] ${resolved.videoId} package-downloader=open '
        'client=${resolved.clientLabel} itag=${resolved.itag}',
      );
      return _client.videos.streamsClient.get(resolved.streamInfo);
    } catch (error) {
      debugPrint(
        '[StreamProbe] ${resolved.videoId} use-package-downloader=false '
        'error=${mediaErrorSummary(error)}',
      );
      return null;
    }
  }

  /// Picks the best audio stream from a manifest.
  ///
  /// m4a/AAC audio is preferred, then any MP4 audio, then muxed MP4, and only
  /// then other containers. Unthrottled streams win over throttled ones so the
  /// local proxy can serve large byte ranges without hitting YouTube's limit.
  yt.StreamInfo? _selectAudioStream(yt.StreamManifest manifest) {
    final audio = manifest.audioOnly.toList();
    final muxed = manifest.muxed.toList();

    bool isMp4(yt.StreamInfo stream) =>
        stream.container == yt.StreamContainer.mp4;

    bool isAac(yt.StreamInfo stream) =>
        stream is yt.AudioOnlyStreamInfo &&
        stream.audioCodec.toLowerCase().contains('mp4');

    yt.StreamInfo? highest(Iterable<yt.StreamInfo> streams) {
      if (streams.isEmpty) return null;
      return (streams.toList()..sort((a, b) => b.bitrate.compareTo(a.bitrate)))
          .first;
    }

    final candidates = <yt.StreamInfo?>[
      // itag 140 is the standard 128 kbps AAC audio format: the most
      // compatible choice for just_audio and the one VISIONOS serves.
      highest(
        audio.where((stream) => stream.tag == 140 && !stream.isThrottled),
      ),
      highest(audio.where((stream) => stream.tag == 140)),
      highest(audio.where((stream) => isAac(stream) && !stream.isThrottled)),
      highest(audio.where((stream) => isMp4(stream) && !stream.isThrottled)),
      highest(muxed.where((stream) => isMp4(stream) && !stream.isThrottled)),
      highest(audio.where(isAac)),
      highest(audio.where(isMp4)),
      highest(muxed.where(isMp4)),
      highest(audio),
      highest(muxed),
    ];

    for (final candidate in candidates) {
      if (candidate != null) return candidate;
    }
    return null;
  }

  String _classifyStreamError(Object error) {
    if (error is TimeoutException) return 'timeout';
    final message = error.toString().toLowerCase();
    if (message.contains('sign in to confirm') ||
        message.contains('not a bot') ||
        message.contains('bot-check')) {
      return 'bot-check';
    }
    if (message.contains('403') || message.contains('forbidden')) {
      return '403';
    }
    if (error is yt.VideoRequiresPurchaseException) return 'purchase';
    if (error is yt.VideoUnplayableException) return 'unplayable';
    if (error is yt.VideoUnavailableException) return 'unavailable';
    if (error is yt.RequestLimitExceededException) return 'rate-limited';
    return error.runtimeType.toString();
  }

  void _cacheStream(String videoId, ResolvedAudioStream resolved) {
    final now = DateTime.now();
    _streamCache.removeWhere(
      (_, cached) => now.difference(cached.resolvedAt) >= _streamCacheTtl,
    );
    _streamCache[videoId] = resolved;

    if (_streamCache.length <= _maxCachedStreams) return;
    final oldest = _streamCache.entries.reduce(
      (a, b) => a.value.resolvedAt.isBefore(b.value.resolvedAt) ? a : b,
    );
    _streamCache.remove(oldest.key);
  }

  /// Opens one upstream byte range of a resolved playback stream.
  ///
  /// Header/range strategies are tried in a fixed order and the first that
  /// answers 200/206 is remembered per client variant for later requests:
  ///
  /// 1. `param-min`  - UA matching the URL's `c=` client, standard headers
  ///                  only, range as `&range=` query parameter.
  /// 2. `header-min` - same minimal headers, range as HTTP `Range` header.
  /// 3. `param-full` - full visitor/client header set, `&range=` parameter.
  /// 4. `header-full`- full visitor/client header set, HTTP `Range` header.
  ///
  /// [userAgent], [headers] and [visitorData] must be exactly the values
  /// carried by the [ResolvedAudioStream] that produced [streamInfo]'s URL.
  /// Passing them explicitly keeps a cached/prefetched stream independent of
  /// the resolver's current "last working" client.
  @override
  Future<OpenedAudioStream> openAudioStream(
    yt.StreamInfo streamInfo, {
    required int start,
    int? end,
    String? clientLabel,
    DateTime? resolvedAt,
    String? userAgent,
    Map<String, String>? headers,
    String? visitorData,
  }) async {
    final total = streamInfo.size.totalBytes;
    final requestedEnd = (end == null || end > total) ? total : end;
    if (requestedEnd <= start) {
      return OpenedAudioStream(
        stream: const Stream<List<int>>.empty(),
        statusCode: HttpStatus.ok,
        contentLength: 0,
        offset: start,
        totalBytes: total,
        contentType: streamInfo.codec.mimeType,
      );
    }

    final lastByte = requestedEnd - 1;
    final label = clientLabel ?? 'unknown';
    final age = resolvedAt == null
        ? null
        : DateTime.now().difference(resolvedAt).inSeconds;
    final requestUserAgent =
        userAgent ??
        yt.YoutubeHttpClient.defaultHeaders['user-agent'] ??
        'Mozilla/5.0';
    final mediaHeaders =
        headers ?? _mediaHeadersFor(_entryForLabel(label), visitorData);
    final cachedUrl = cachedStreamAge(streamInfo.videoId.value) != null;

    // Start with the mode remembered for this client variant, then the
    // canonical experiment order, skipping the remembered one.
    final remembered = mediaHeaderAttemptFor(_preferredHeaderModes[label]);
    final attempts = <MediaHeaderAttempt>[
      if (remembered != null) remembered,
      ...mediaHeaderAttempts.where((attempt) => attempt.key != remembered?.key),
    ];

    Object? lastError;
    StackTrace? lastStack;
    for (final attempt in attempts) {
      final minimalUa = mediaUserAgentForUrl(streamInfo.url, requestUserAgent);
      final attemptUa = attempt.minimalHeaders ? minimalUa : requestUserAgent;
      final attemptHeaders = attempt.minimalHeaders
          ? <String, String>{
              'user-agent': minimalUa,
              ...mediaMinimalStandardHeaders,
            }
          : mediaHeaders;
      final uri = attempt.rangeViaParam
          ? streamInfo.url.replace(
              queryParameters: <String, String>{
                ...streamInfo.url.queryParameters,
                'range': '$start-$lastByte',
              },
            )
          : (streamInfo.url.queryParameters.containsKey('range')
                ? streamInfo.url.replace(
                    queryParameters: <String, String>{
                      ...streamInfo.url.queryParameters,
                    }..remove('range'),
                  )
                : streamInfo.url);
      try {
        final opened = await _sendRangeRequest(
          uri: uri,
          streamInfo: streamInfo,
          start: start,
          endExclusive: requestedEnd,
          attempt: attempt,
          rangeHeaderValue: attempt.rangeViaParam
              ? null
              : 'bytes=$start-$lastByte',
          clientLabel: label,
          urlAgeSeconds: age,
          userAgent: attemptUa,
          headers: attemptHeaders,
          cachedUrl: cachedUrl,
        );
        final previous = _preferredHeaderModes[label];
        _preferredHeaderModes[label] = attempt.key;
        debugPrint(
          '[AudioRange] ${streamInfo.videoId.value} client=$label '
          'range=$start-$lastByte mode=${attempt.key} status=${opened.statusCode} '
          'working-mode=${attempt.key} remembered=${previous ?? 'none'} '
          'family=${MediaHttp.familyKeyForHost(uri.host)}',
        );
        return opened;
      } on AudioStreamRequestException catch (error, stackTrace) {
        lastError = error;
        lastStack = stackTrace;
        debugPrint(
          '[AudioRange] ${streamInfo.videoId.value} client=$label '
          'range=$start-$lastByte mode=${attempt.key} status=${error.statusCode} '
          '-> next-header-mode',
        );
        if (!_isRejectionStatus(error.statusCode)) rethrow;
      }
    }

    Error.throwWithStackTrace(lastError!, lastStack ?? StackTrace.current);
  }

  static bool _isRejectionStatus(int status) {
    return status == HttpStatus.unauthorized ||
        status == HttpStatus.forbidden ||
        status == HttpStatus.gone;
  }

  Future<OpenedAudioStream> _sendRangeRequest({
    required Uri uri,
    required yt.StreamInfo streamInfo,
    required int start,
    required int endExclusive,
    required MediaHeaderAttempt attempt,
    required String? rangeHeaderValue,
    required String clientLabel,
    required int? urlAgeSeconds,
    required String? userAgent,
    required Map<String, String> headers,
    required bool cachedUrl,
  }) async {
    final videoId = streamInfo.videoId.value;
    final mode = attempt.key;
    final rangeLabel = '$start-${endExclusive - 1}';
    final ageLabel = urlAgeSeconds?.toString() ?? '?';
    final uaLabel = userAgent ?? 'default';
    final hostFamily = MediaHttp.familyKeyForHost(uri.host);
    final stopwatch = Stopwatch()..start();
    final effectiveHeaders = headers;

    if (mediaUrlIpMismatch(uri)) {
      debugPrint(
        '[UrlInfo] MISMATCH video=$videoId client=$clientLabel '
        'host=${uri.host} urlIp=${mediaUrlIpFamily(uri)} '
        'connectionFamily=${MediaHttp.upperFamilyLabel(hostFamily)} '
        'policy=${mediaIpPolicyLabel()} using=forced-family',
      );
    }

    String concurrent = 'none';
    void logUrlInfo({int? status, required String note}) {
      debugPrint(
        describeMediaUrl(
          streamInfo,
          client: clientLabel,
          phase: start == 0 ? 'first-chunk' : 'late-range',
          status: status,
          mode: mode,
          ageSeconds: urlAgeSeconds,
          rangeStart: start,
          rangeEnd: endExclusive - 1,
          concurrent: concurrent,
          note: '$note headers=${_headerSummary(effectiveHeaders)} '
              'cachedUrl=$cachedUrl',
        ),
      );
    }

    try {
      final request = http.Request('GET', uri);
      if (rangeHeaderValue != null) {
        request.headers[HttpHeaders.rangeHeader] = rangeHeaderValue;
      }
      if (userAgent != null && userAgent.isNotEmpty) {
        request.headers[HttpHeaders.userAgentHeader] = userAgent;
      }
      if (effectiveHeaders.isNotEmpty) {
        for (final entry in effectiveHeaders.entries) {
          // The explicit User-Agent argument wins over a replayed header with
          // different casing; both carry the same value in full mode.
          if (entry.key.toLowerCase() == 'user-agent' &&
              userAgent != null &&
              userAgent.isNotEmpty) {
            continue;
          }
          request.headers[entry.key] = entry.value;
        }
      }

      MediaActivity.begin('download');
      http.StreamedResponse response;
      try {
        response = await _httpClient.send(request).timeout(_streamTimeout);
        concurrent = MediaActivity.snapshot(minus: 'download');
      } catch (_) {
        concurrent = MediaActivity.snapshot(minus: 'download');
        rethrow;
      } finally {
        MediaActivity.end('download');
      }
      final status = response.statusCode;
      final succeeded =
          status == HttpStatus.ok || status == HttpStatus.partialContent;

      if (!succeeded) {
        _mediaStats.record(
          client: clientLabel,
          mode: mode,
          family: hostFamily,
          success: false,
        );
        await response.stream.drain<void>().catchError((_) {});
        debugPrint(
          '[AudioRange] $videoId client=$clientLabel range=$rangeLabel '
          'mode=$mode age=${ageLabel}s ua=$uaLabel status=$status '
          'headers=${_headerSummary(effectiveHeaders)} '
          'elapsed=${stopwatch.elapsedMilliseconds}ms',
        );
        logUrlInfo(
          status: status,
          note: 'ua=$uaLabel elapsed=${stopwatch.elapsedMilliseconds}ms',
        );
        throw AudioStreamRequestException(status);
      }

      final expected = endExclusive - start;
      var length = expected;
      Stream<List<int>> stream = response.stream;

      if (status == HttpStatus.ok) {
        // YouTube answers 200 for a `range` query parameter but sends only the
        // requested bytes. When it ignores the range it answers 200 with the
        // whole file from byte zero. Detect the second case before skipping,
        // otherwise the requested window itself would be discarded.
        final firstBodyByte = _contentRangeStart(response.headers);
        final responseLength = response.contentLength;
        final total = streamInfo.size.totalBytes;
        final bytesToSkip = switch (firstBodyByte) {
          // No Content-Range: a whole-file 200 is recognisable by its length.
          // Without a length only the query-parameter mode is known to start
          // at `start`; a 200 answer to a Range header means it was ignored.
          null =>
            responseLength != null
                ? (responseLength == total && start > 0 ? start : 0)
                : (attempt.rangeViaParam && start > 0 ? start : 0),
          final first when first == start => 0,
          final first when first == 0 => start,
          final first when first < start => start - first,
          _ => null,
        };

        if (bytesToSkip == null) {
          throw StreamResolveException(
            'Upstream answers from byte $firstBodyByte but '
            '$start was requested.',
          );
        }
        if (bytesToSkip > 0) {
          stream = _skipAndTake(stream, bytesToSkip, expected);
        }
      } else {
        final responseLength = response.contentLength;
        if (responseLength != null && responseLength > 0) {
          length = responseLength.clamp(0, expected);
        }
      }

      debugPrint(
        '[AudioRange] $videoId client=$clientLabel range=$rangeLabel '
        'mode=$mode age=${ageLabel}s ua=$uaLabel status=$status '
        'family=$hostFamily headers=${_headerSummary(effectiveHeaders)} '
        'bytes=$length responseLength=${response.contentLength} '
        'contentRange=${response.headers['content-range'] ?? 'none'} '
        'encoding=${response.headers['content-encoding'] ?? 'none'} '
        'elapsed=${stopwatch.elapsedMilliseconds}ms',
      );
      logUrlInfo(
        status: status,
        note: 'ua=$uaLabel bytes=$length elapsed=${stopwatch.elapsedMilliseconds}ms',
      );
      _mediaStats.record(
        client: clientLabel,
        mode: mode,
        family: hostFamily,
        success: true,
      );

      return OpenedAudioStream(
        stream: stream,
        statusCode: status,
        contentLength: length,
        offset: start,
        totalBytes: streamInfo.size.totalBytes,
        contentType: streamInfo.codec.mimeType,
        usedRangeParam: attempt.rangeViaParam,
        headerMode: mode,
      );
    } on AudioStreamRequestException {
      rethrow;
    } catch (error, stackTrace) {
      _mediaStats.record(
        client: clientLabel,
        mode: mode,
        family: hostFamily,
        success: false,
      );
      debugPrint(
        '[AudioRange] $videoId client=$clientLabel range=$rangeLabel '
        'mode=$mode age=${ageLabel}s ua=$uaLabel status=error '
        'family=$hostFamily elapsed=${stopwatch.elapsedMilliseconds}ms '
        'error=${mediaErrorSummary(error)}',
      );
      logUrlInfo(
        note: 'ua=$uaLabel elapsed=${stopwatch.elapsedMilliseconds}ms '
            'error=${mediaErrorSummary(error)}',
      );
      if (error is YoutubeServiceException) rethrow;
      _rethrowMapped(
        error,
        operation: _YoutubeOperation.stream,
        stackTrace: stackTrace,
      );
    }
  }

  /// Short, non-sensitive summary of the media headers sent upstream.
  String _headerSummary(Map<String, String> headers) {
    if (headers.isEmpty) return 'none';
    return headers.entries
        .map((entry) {
          final key = entry.key;
          if (key.toLowerCase().contains('visitor')) {
            return '$key(len=${entry.value.length})';
          }
          return key;
        })
        .join(',');
  }

  /// First byte reported by `Content-Range`, or null when absent/unreadable.
  ///
  /// Used to tell a throttled 200 response that already starts at the requested
  /// offset apart from a 200 response that ignored the range and starts at 0.
  int? _contentRangeStart(Map<String, String> headers) {
    final value = headers['content-range'];
    if (value == null) return null;
    final match = RegExp(r'bytes\s+(\d+)-').firstMatch(value);
    if (match == null) return null;
    return int.tryParse(match.group(1)!);
  }

  /// Skips the first [skip] bytes and emits at most [take] bytes.
  Stream<List<int>> _skipAndTake(
    Stream<List<int>> source,
    int skip,
    int take,
  ) async* {
    var remainingSkip = skip;
    var remainingTake = take;

    await for (final chunk in source) {
      var data = chunk;
      if (remainingSkip > 0) {
        if (data.length <= remainingSkip) {
          remainingSkip -= data.length;
          continue;
        }
        data = data.sublist(remainingSkip);
        remainingSkip = 0;
      }

      if (remainingTake <= 0) return;
      if (data.length > remainingTake) {
        data = data.sublist(0, remainingTake);
      }
      remainingTake -= data.length;
      yield data;
      if (remainingTake <= 0) return;
    }
  }

  /// Fetches public description and keyword tags for [videoId].
  ///
  /// Used only by the radio language guard's optional light verification.
  /// Stream URLs are never resolved or returned here.
  Future<VideoMetadata> fetchVideoMetadata(String videoId) async {
    final video = await _client.videos.get(videoId).timeout(_metadataTimeout);
    return VideoMetadata(
      description: video.description,
      tags: List<String>.unmodifiable(video.keywords),
    );
  }

  /// Returns videos related to [videoId], excluding the seed video.
  @override
  Future<List<Song>> getRelated(String videoId) async {
    try {
      final video = await _client.videos.get(videoId).timeout(_metadataTimeout);
      final related = await _client.videos
          .getRelatedVideos(video)
          .timeout(_metadataTimeout);
      if (related == null) return const [];

      return _mapVideos(related, excludeId: video.id.value);
    } catch (error, stackTrace) {
      _rethrowMapped(
        error,
        operation: _YoutubeOperation.metadata,
        stackTrace: stackTrace,
      );
    }
  }

  /// Returns YouTube's own Mix/radio playlist for [videoId].
  ///
  /// Mix playlists use the `RD<videoId>` id. They are best-effort: if YouTube
  /// does not expose the mix through the playlist endpoint, this returns an
  /// empty list so radio can fall back to related videos and searches.
  @override
  Future<List<Song>> getRadioMix(String videoId, {int limit = 30}) async {
    try {
      final playlist = await _client.playlists
          .get('RD$videoId')
          .timeout(_metadataTimeout);
      final videos = await _collectPlaylistVideos(
        playlist.id.value,
        limit,
      ).timeout(_metadataTimeout);

      return _mapVideos(videos, excludeId: videoId);
    } catch (_) {
      // Mix playlists are best-effort. YouTube does not always expose them via
      // the playlist endpoint, so fall back silently to related videos and
      // searches.
      return const [];
    }
  }

  /// Closes the underlying HTTP clients.
  ///
  /// Only closes clients created by this service; injected clients stay owned by
  /// the caller.
  void dispose() {
    _streamCache.clear();
    _inflightResolves.clear();
    _clientRangeFailures.clear();
    _packageDownloadProbes.clear();
    _plainDownloadProbes.clear();
    _preferredHeaderModes.clear();
    _lastWorkingClient = null;
    _rateLimitedUntil = null;
    if (_mediaHttp != null) {
      _mediaHttp.close();
    } else if (_ownsClient) {
      _client.close();
    } else if (_ownsHttpClient) {
      _httpClient.close();
    }
  }

  List<Song> _mapVideos(Iterable<yt.Video> videos, {String? excludeId}) {
    final songs = <Song>[];
    final seenIds = <String>{};
    final seenTitles = <String>{};

    for (final video in videos) {
      final duration = video.duration;
      if (video.isLive || duration == null || duration <= Duration.zero) {
        continue;
      }
      if (video.id.value == excludeId) continue;
      if (!seenIds.add(video.id.value)) continue;

      final normalized = normalizeSongTitle(video.title);
      if (normalized.isNotEmpty && !seenTitles.add(normalized)) continue;

      songs.add(
        Song(
          id: video.id.value,
          title: video.title,
          artist: _stripTopicSuffix(video.author),
          thumbnailUrl: video.thumbnails.maxResUrl,
          duration: duration,
        ),
      );
    }

    return songs;
  }

  String _stripTopicSuffix(String author) {
    const suffix = ' - Topic';
    if (author.toLowerCase().endsWith(suffix.toLowerCase())) {
      return author.substring(0, author.length - suffix.length).trim();
    }
    return author;
  }

  Never _rethrowMapped(
    Object error, {
    required _YoutubeOperation operation,
    StackTrace? stackTrace,
  }) {
    debugLog(
      'YouTube $operation error: ${error.runtimeType}: $error\n'
      '${stackTrace ?? StackTrace.current}',
    );

    if (error is YoutubeServiceException) throw error;

    if (error is SocketException ||
        error is HttpException ||
        error is TlsException ||
        error is TimeoutException) {
      throw const NoNetworkException();
    }

    if (error is http.ClientException) {
      if (_looksLikeNetworkError(error.message)) {
        throw const NoNetworkException();
      }
      if (operation == _YoutubeOperation.stream) {
        throw StreamResolveException(
          'Audio stream request failed '
          '(${error.runtimeType}: ${error.message}).',
        );
      }
    }

    if (error is yt.VideoUnplayableException) {
      if (_looksAgeRestricted(error.message)) {
        throw const AgeRestrictedException();
      }
      if (error is yt.VideoRequiresPurchaseException) {
        throw const VideoUnavailableException(
          'This video requires a purchase and cannot be played.',
        );
      }
      if (error is yt.VideoUnavailableException) {
        throw const VideoUnavailableException(
          'This video is unavailable. It may be private, deleted, '
          'age-restricted, or blocked in your region.',
        );
      }
      throw const VideoUnavailableException(
        'This video has playback restrictions and cannot be played.',
      );
    }

    if (error is yt.RequestLimitExceededException) {
      _rateLimitedUntil = DateTime.now().add(_rateLimitCooldown);
      throw const RateLimitedException();
    }

    if (error is yt.HttpClientClosedException) {
      throw const YoutubeServiceException(
        'The YouTube client was closed. Restart the app and try again.',
      );
    }

    if (error is yt.TransientFailureException ||
        error is yt.FatalFailureException ||
        error is yt.SearchItemSectionException ||
        error is yt.YoutubeExplodeException) {
      final message = error is yt.YoutubeExplodeException ? error.message : '';
      if (_looksLikeNetworkError(message)) {
        throw const NoNetworkException();
      }
      if (operation == _YoutubeOperation.stream) {
        throw const StreamResolveException(
          'Could not resolve an audio stream. Please try again.',
        );
      }
      throw const YoutubeServiceException(
        'YouTube request failed. Please try again.',
      );
    }

    if (error is ArgumentError) {
      throw const VideoUnavailableException('Invalid YouTube video ID.');
    }

    if (operation == _YoutubeOperation.stream) {
      throw StreamResolveException(
        'Could not resolve an audio stream '
        '(${error.runtimeType}: $error).',
      );
    }
    throw const YoutubeServiceException(
      'Something went wrong while contacting YouTube. Please try again.',
    );
  }

  bool _looksAgeRestricted(String message) {
    final lower = message.toLowerCase();
    return lower.contains('age') &&
        (lower.contains('restrict') ||
            lower.contains('confirm') ||
            lower.contains('verification'));
  }

  bool _looksLikeNetworkError(String message) {
    final lower = message.toLowerCase();
    return lower.contains('socketexception') ||
        lower.contains('failed host lookup') ||
        lower.contains('network is unreachable') ||
        lower.contains('connection refused') ||
        lower.contains('connection reset') ||
        lower.contains('connection closed') ||
        lower.contains('timed out') ||
        lower.contains('no internet');
  }
}

enum _YoutubeOperation { metadata, stream }

/// A player client with a stable label for diagnostics.
class _StreamClientEntry {
  const _StreamClientEntry(this.label, this.client)
    : resolver = null,
      userAgent = null,
      mediaHeaders = const {};

  /// A client implemented outside the YouTube package, such as VISIONOS.
  const _StreamClientEntry.custom({
    required this.label,
    required this.resolver,
    required this.userAgent,
    this.mediaHeaders = const {},
  }) : client = null;

  final String label;
  final yt.YoutubeApiClient? client;

  /// Resolves a manifest without the YouTube package.
  final Future<yt.StreamManifest> Function(String videoId)? resolver;

  /// User-Agent used for player and media requests.
  final String? userAgent;

  /// Extra headers required by custom clients on googlevideo requests.
  final Map<String, String> mediaHeaders;
}

/// Tolerates (and skips) the manifest HEAD probe against googlevideo.
///
/// YoutubeExplode's manifest parser probes `streams.first` with a HEAD request
/// and discards the entire client if that single stream answers 403. The first
/// stream is usually video-only (for example itag 137), which many clients
/// reject even though the same manifest exposes perfectly good audio streams.
/// That extra request also competes with the first range request and can
/// itself draw a 403.
///
/// Googlevideo HEAD probes are therefore answered locally with a synthetic 200
/// and the `clen=` length when present, so no network request is made. Actual
/// playback requests are unaffected because they use GET, not HEAD.
class _ManifestProbeTolerantHttpClient extends yt.YoutubeHttpClient {
  _ManifestProbeTolerantHttpClient([super.httpClient]);

  @override
  Future<http.Response> head(Uri url, {Map<String, String>? headers}) async {
    if (_isMediaHost(url)) {
      final clen = url.queryParameters['clen'];
      debugPrint(
        '[UrlInfo] phase=head-probe host=${url.host} '
        'c=${url.queryParameters['c'] ?? 'none'} '
        'synthetic=200 clen=${clen ?? 'none'} network=skipped',
      );
      return http.Response(
        '',
        HttpStatus.ok,
        headers: {if (clen != null) HttpHeaders.contentLengthHeader: clen},
      );
    }
    return super.head(url, headers: headers);
  }

  static bool _isMediaHost(Uri url) => url.host.endsWith('googlevideo.com');
}
