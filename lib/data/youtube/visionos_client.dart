import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart' show MediaType;
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt;

import '../../core/utils/debug_log.dart';
import 'youtube_exceptions.dart';

/// One VISIONOS player request identity.
///
/// YouTube asks the iOS and Android VR clients for a proof-of-origin token but
/// has not started doing so for VISIONOS yet. The fallback variants keep the
/// same client name and only change the version/User-Agent, so they can be
/// tried in order without any other configuration.
class VisionOsVariant {
  const VisionOsVariant({
    required this.label,
    required this.clientVersion,
    required this.userAgent,
  });

  /// Stable label used in `[StreamResolve]` logs and client ordering.
  final String label;

  /// `context.client.clientVersion` for the player request.
  final String clientVersion;

  /// User-Agent used for both the player and media requests.
  final String userAgent;
}

/// In-memory visitor id shared by the player and googlevideo requests.
///
/// Never persisted and never printed in full. It is refreshed whenever YouTube
/// answers with a bot check.
class VisitorDataStore {
  VisitorDataStore._();

  static String? _value;

  static String? get current => _value;

  static void record(Object? value) {
    if (value is! String) return;
    final trimmed = value.trim();
    if (trimmed.isNotEmpty) _value = trimmed;
  }

  static void invalidate() => _value = null;
}

/// Resolves the stream manifest with YouTube's VISIONOS player client.
///
/// This is deliberately isolated from the rest of the resolver so it can be
/// removed without touching playback. It talks to the player endpoint directly
/// because the YouTube package does not know this client and must send the
/// numeric `X-YouTube-Client-Name` header (101) and the VISIONOS User-Agent.
class VisionOsClient {
  VisionOsClient({
    http.Client? httpClient,
    Future<yt.StreamManifest> Function(String videoId, VisionOsVariant variant)?
    resolver,
  }) : _http = httpClient ?? http.Client(),
       _ownsHttpClient = httpClient == null,
       _resolverOverride = resolver;

  /// Optional test hook. When set, no network request is made.
  final Future<yt.StreamManifest> Function(
    String videoId,
    VisionOsVariant variant,
  )?
  _resolverOverride;

  final http.Client _http;
  final bool _ownsHttpClient;

  static const String playerEndpoint =
      'https://www.youtube.com/youtubei/v1/player?prettyPrint=false';

  // Every VISIONOS-specific value lives here.
  static const String clientName = 'VISIONOS';
  static const String clientId = '101';
  static const String osName = 'visionOS';
  static const String osVersion = '2.3.21O5565d';
  static const String deviceMake = 'Apple';
  static const String deviceModel = 'RealityDevice17,1';
  static const String hl = 'en';
  static const String gl = 'IN';

  /// Primary VISIONOS User-Agent. Also used for media requests whose URL
  /// names `c=VISIONOS`.
  static const String primaryUserAgent =
      'com.google.ios.youtube/1.02 (RealityDevice17,1; U; visionOS 2_3)';
  static const String _safariUserAgent =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) '
      'Version/17.4 Safari/605.1.15';

  /// Tried in order: the primary VISIONOS identity, a newer version, then a
  /// Safari User-Agent variant.
  static const List<VisionOsVariant> variants = [
    VisionOsVariant(
      label: 'visionos',
      clientVersion: '1.02',
      userAgent: primaryUserAgent,
    ),
    VisionOsVariant(
      label: 'visionos-1.04',
      clientVersion: '1.04',
      userAgent:
          'com.google.ios.youtube/1.04 '
          '(RealityDevice17,1; U; visionOS 2_3)',
    ),
    VisionOsVariant(
      label: 'visionos-safari',
      clientVersion: '1.02',
      userAgent: _safariUserAgent,
    ),
  ];

  /// Same `visitorData` the player request used, for googlevideo headers.
  String? get visitorData => VisitorDataStore.current;

  static const Duration _timeout = Duration(seconds: 12);

  /// Fetches a fresh in-memory visitor id after a googlevideo rejection.
  ///
  /// Does not touch the network when a test resolver override is installed.
  Future<String?> refreshVisitorData() async {
    if (_resolverOverride != null) {
      VisitorDataStore.invalidate();
      return VisitorDataStore.current;
    }
    return _ensureVisitorData(force: true);
  }

  Future<yt.StreamManifest> getManifest(
    String videoId,
    VisionOsVariant variant,
  ) async {
    final override = _resolverOverride;
    if (override != null) return override(videoId, variant);

    var refreshed = false;
    while (true) {
      final visitor = await _ensureVisitorData(force: refreshed);
      final response = await _postPlayer(videoId, variant, visitor);
      VisitorDataStore.record(response['responseContext']?['visitorData']);

      final playability = response['playabilityStatus'];
      final status = playability is Map ? playability['status'] : null;
      final reason = playability is Map
          ? (playability['reason']?.toString() ?? '')
          : '';
      final lowerReason = reason.toLowerCase();
      final botCheck =
          lowerReason.contains('bot') ||
          lowerReason.contains('sign in') ||
          lowerReason.contains('not a robot');

      if (botCheck && !refreshed) {
        refreshed = true;
        VisitorDataStore.invalidate();
        debugLog(
          '[StreamResolve] $videoId client=${variant.label} '
          'result=bot-check refreshing visitorData',
        );
        continue;
      }

      if (status != null && status.toString().toLowerCase() != 'ok') {
        throw StreamResolveException(
          'VISIONOS ${variant.label} rejected the video '
          '($status${reason.isEmpty ? '' : ': $reason'}).',
        );
      }

      return _parseManifest(response, videoId, variant);
    }
  }

  Future<Map<String, dynamic>> _postPlayer(
    String videoId,
    VisionOsVariant variant,
    String? visitor,
  ) async {
    final body = <String, dynamic>{
      'context': <String, dynamic>{
        'client': <String, dynamic>{
          'clientName': clientName,
          'clientVersion': variant.clientVersion,
          'osName': osName,
          'osVersion': osVersion,
          'deviceMake': deviceMake,
          'deviceModel': deviceModel,
          'userAgent': variant.userAgent,
          'hl': hl,
          'gl': gl,
          if (visitor != null) 'visitorData': visitor,
        },
      },
      'videoId': videoId,
      'contentCheckOk': true,
      'racyCheckOk': true,
    };

    final headers = <String, String>{
      'Content-Type': 'application/json',
      'User-Agent': variant.userAgent,
      'X-YouTube-Client-Name': clientId,
      'X-YouTube-Client-Version': variant.clientVersion,
      'Origin': 'https://www.youtube.com',
      if (visitor != null) 'X-Goog-Visitor-Id': visitor,
    };

    debugLog(
      '[StreamResolve] $videoId client=${variant.label} '
      'request=player ua=${variant.userAgent} '
      'visitor=${visitor == null ? 'none' : 'present(${visitor.length})'}',
    );

    final response = await _http
        .post(
          Uri.parse(playerEndpoint),
          headers: headers,
          body: jsonEncode(body),
        )
        .timeout(_timeout);

    if (response.statusCode != 200) {
      throw StreamResolveException(
        'VISIONOS ${variant.label} player request failed '
        '(HTTP ${response.statusCode}).',
      );
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw StreamResolveException(
        'VISIONOS ${variant.label} returned an invalid player response.',
      );
    }
    return Map<String, dynamic>.from(decoded);
  }

  yt.StreamManifest _parseManifest(
    Map<String, dynamic> response,
    String videoId,
    VisionOsVariant variant,
  ) {
    final streaming = response['streamingData'];
    final rawFormats = streaming is Map ? streaming['adaptiveFormats'] : null;
    if (rawFormats is! List || rawFormats.isEmpty) {
      throw StreamResolveException(
        'VISIONOS ${variant.label} returned no adaptive formats.',
      );
    }

    final streams = <yt.StreamInfo>[];
    var sawCipheredUrl = false;
    var sawNParam = false;

    for (final raw in rawFormats) {
      if (raw is! Map) continue;
      final format = Map<String, dynamic>.from(raw);
      final mime = format['mimeType']?.toString() ?? '';
      if (!mime.toLowerCase().startsWith('audio/')) continue;

      final mediaUrl = _mediaUrl(format);
      if (mediaUrl == null) {
        if (format['signatureCipher'] != null || format['cipher'] != null) {
          sawCipheredUrl = true;
        }
        continue;
      }

      if (mediaUrl.queryParameters.containsKey('n')) sawNParam = true;

      final total = _contentLength(format, mediaUrl);
      if (total <= 0) continue;

      final codec = MediaType.parse(mime);
      final container = codec.subtype.toLowerCase() == 'webm'
          ? yt.StreamContainer.webM
          : yt.StreamContainer.mp4;

      streams.add(
        yt.AudioOnlyStreamInfo(
          yt.VideoId(videoId),
          _int(format['itag']),
          mediaUrl,
          container,
          yt.FileSize(total),
          yt.Bitrate(_int(format['bitrate'])),
          codec.parameters['codecs'] ?? '',
          format['qualityLabel']?.toString() ?? 'audio',
          const [],
          codec,
          null,
        ),
      );
    }

    if (streams.isEmpty) {
      if (sawCipheredUrl) {
        throw const StreamResolveException(
          'VISIONOS returned only ciphered media URLs. '
          'youtube_explode_dart 3.1.0 does not export its '
          'BaseJSChallengeSolver, so the signature cannot be deciphered here.',
        );
      }
      throw StreamResolveException(
        'VISIONOS ${variant.label} returned no playable audio format.',
      );
    }

    if (sawNParam) {
      debugLog(
        '[StreamResolve] $videoId client=${variant.label} '
        'n-param present; youtube_explode_dart 3.1.0 does not export the '
        'JS challenge solver needed to transform it',
      );
    }

    return yt.StreamManifest(streams);
  }

  Uri? _mediaUrl(Map<String, dynamic> format) {
    final direct = format['url'];
    if (direct is String && direct.isNotEmpty) {
      return Uri.tryParse(direct);
    }

    final cipher = format['signatureCipher'] ?? format['cipher'];
    if (cipher is! String || cipher.isEmpty) return null;

    // The URL is available, but its `s` signature needs the JS challenge
    // solver. Report the format as ciphered instead of returning a URL that
    // would 403.
    return null;
  }

  int _contentLength(Map<String, dynamic> format, Uri url) {
    final raw = format['contentLength'];
    final parsed = raw == null ? null : int.tryParse(raw.toString());
    if (parsed != null && parsed > 0) return parsed;
    final clen = int.tryParse(url.queryParameters['clen'] ?? '');
    return clen ?? 0;
  }

  int _int(Object? value) {
    if (value is int) return value;
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  Future<String?> _ensureVisitorData({bool force = false}) async {
    if (!force) {
      final cached = VisitorDataStore.current;
      if (cached != null) return cached;
    }

    final fetched = await _fetchVisitorDataFromSw();
    if (fetched != null) {
      VisitorDataStore.record(fetched);
      return fetched;
    }

    final fromPage = await _fetchVisitorDataFromPage();
    if (fromPage != null) {
      VisitorDataStore.record(fromPage);
      return fromPage;
    }

    return VisitorDataStore.current;
  }

  Future<String?> _fetchVisitorDataFromSw() async {
    try {
      final response = await _http
          .get(
            Uri.parse('https://www.youtube.com/sw.js_data'),
            headers: {
              'User-Agent': primaryUserAgent,
              'Content-Type': 'application/json',
            },
          )
          .timeout(_timeout);
      if (response.statusCode != 200) return null;

      var body = response.body;
      if (body.startsWith(")]}'")) body = body.substring(4);
      final decoded = jsonDecode(body);

      // The visitor id is at a fixed position in this response, but tolerate
      // shape changes by also looking for a named field.
      try {
        final positional = decoded[0][2][0][0][13];
        if (positional is String && positional.trim().isNotEmpty) {
          return positional.trim();
        }
      } catch (_) {
        // Fall through to the named-field search.
      }
      return _findVisitorValue(decoded);
    } catch (error) {
      debugLog(
        '[StreamResolve] visitorData sw.js_data failed: '
        '${error.runtimeType}',
      );
      return null;
    }
  }

  Future<String?> _fetchVisitorDataFromPage() async {
    try {
      final response = await _http
          .get(
            Uri.parse('https://www.youtube.com/'),
            headers: {'User-Agent': primaryUserAgent},
          )
          .timeout(_timeout);
      if (response.statusCode != 200) return null;
      final match = RegExp(
        r'"(?:VISITOR_DATA|visitorData)"\s*:\s*"([^"]+)"',
      ).firstMatch(response.body);
      return match?.group(1);
    } catch (error) {
      debugLog('[StreamResolve] visitorData page failed: ${error.runtimeType}');
      return null;
    }
  }

  String? _findVisitorValue(Object? node, [int depth = 0]) {
    if (depth > 10) return null;
    if (node is Map) {
      for (final entry in node.entries) {
        final key = entry.key.toString();
        if ((key == 'visitorData' || key == 'VISITOR_DATA') &&
            entry.value is String &&
            (entry.value as String).trim().isNotEmpty) {
          return (entry.value as String).trim();
        }
        final found = _findVisitorValue(entry.value, depth + 1);
        if (found != null) return found;
      }
    } else if (node is List) {
      for (final item in node) {
        final found = _findVisitorValue(item, depth + 1);
        if (found != null) return found;
      }
    }
    return null;
  }

  void dispose() {
    if (_ownsHttpClient) _http.close();
  }
}
