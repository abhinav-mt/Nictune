import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/io_client.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt;

import 'visionos_client.dart';

/// Connection IP family for every YouTube request made by the app (player
/// requests, package requests and googlevideo range requests all share one
/// underlying [HttpClient]).
///
/// Switch to [MediaIpFamily.ipv6] or [MediaIpFamily.auto] to compare
/// behaviour. `auto` still prefers IPv4 addresses first.
const MediaIpFamily kMediaIpFamily = MediaIpFamily.ipv4;

enum MediaIpFamily { ipv4, ipv6, auto }

String mediaIpPolicyLabel() {
  return switch (kMediaIpFamily) {
    MediaIpFamily.ipv4 => 'ipv4',
    MediaIpFamily.ipv6 => 'ipv6',
    MediaIpFamily.auto => 'auto',
  };
}

/// One shared, IP-family-pinned HTTP client configuration.
///
/// The same `dart:io` [HttpClient] backs the player/player-page requests
/// (`VisionOsClient`), the bundled `youtube_explode_dart` client and every
/// googlevideo range request. All sockets are created through
/// [HttpClient.connectionFactory] so DNS resolution and TCP connect always use
/// the same address family and TLS still gets the real host for SNI.
class MediaHttp {
  MediaHttp({MediaIpFamily? family})
    : family = family ?? kMediaIpFamily,
      _io = HttpClient() {
    _io
      ..autoUncompress = true
      ..connectionTimeout = const Duration(seconds: 8)
      ..idleTimeout = const Duration(seconds: 45)
      ..maxConnectionsPerHost = 4
      ..connectionFactory = _connectionFactory;
    client = IOClient(_io);
  }

  final MediaIpFamily family;
  final HttpClient _io;
  late final IOClient client;

  /// Last connection family observed per host (`ipv4` / `ipv6`).
  static final Map<String, String> _observedHostFamily = {};

  /// Policy family for logs when no connection has been observed yet (for
  /// example fake clients in tests).
  static String policyFamilyKey() => mediaIpPolicyLabel();

  /// Connection family actually used (or expected under the policy).
  static String familyKeyForHost(String host) {
    return _observedHostFamily[host] ?? policyFamilyKey();
  }

  static String upperFamilyLabel(String key) {
    return switch (key) {
      'ipv4' => 'IPv4',
      'ipv6' => 'IPv6',
      _ => 'auto',
    };
  }

  Future<ConnectionTask<Socket>> _connectionFactory(
    Uri uri,
    String? proxyHost,
    int? proxyPort,
  ) async {
    final host = proxyHost ?? uri.host;
    final port =
        proxyPort ??
        (uri.hasPort
            ? uri.port
            : uri.scheme == 'https'
            ? 443
            : 80);
    final addresses = await _resolve(host);
    if (addresses.isEmpty) {
      throw SocketException('No $family address for $host');
    }
    final target = addresses.first;
    final taskFamily = _familyKeyOfAddress(target);
    final task = await Socket.startConnect(target, port);
    final isDirectHttps = uri.scheme == 'https' && proxyHost == null;
    final socketFuture = task.socket.then((socket) async {
      _observedHostFamily[uri.host] = taskFamily;
      final remoteFamily = _familyKeyOfAddress(socket.address);
      final localFamily = taskFamily;
      // HttpClient does not wrap sockets returned by connectionFactory in TLS,
      // so a direct HTTPS socket must be secured here with the real host name
      // for SNI and certificate verification. Proxy tunnels are secured by
      // HttpClient itself after the CONNECT handshake.
      if (isDirectHttps) {
        final secured = await SecureSocket.secure(socket, host: uri.host);
        debugPrint(
          '[MediaConn] host=${uri.host} port=$port '
          'remote=${upperFamilyLabel(remoteFamily)} '
          'local=${upperFamilyLabel(localFamily)} '
          'policy=${mediaIpPolicyLabel()} sni=${uri.host} tls=ok',
        );
        return secured as Socket;
      }
      debugPrint(
        '[MediaConn] host=${uri.host} port=$port '
        'remote=${upperFamilyLabel(remoteFamily)} '
        'local=${upperFamilyLabel(localFamily)} '
        'policy=${mediaIpPolicyLabel()} '
        'sni=${isDirectHttps ? uri.host : 'proxy'}',
      );
      return socket;
    });
    return ConnectionTask.fromSocket(socketFuture, task.cancel);
  }

  Future<List<InternetAddress>> _resolve(String host) {
    switch (family) {
      case MediaIpFamily.ipv4:
        return InternetAddress.lookup(host, type: InternetAddressType.IPv4);
      case MediaIpFamily.ipv6:
        return InternetAddress.lookup(host, type: InternetAddressType.IPv6);
      case MediaIpFamily.auto:
        return InternetAddress.lookup(host).then((addresses) {
          final v4 = addresses.where(
            (address) => address.type == InternetAddressType.IPv4,
          );
          final v6 = addresses.where(
            (address) => address.type == InternetAddressType.IPv6,
          );
          return <InternetAddress>[...v4, ...v6];
        });
    }
  }

  static String _familyKeyOfAddress(InternetAddress address) {
    return address.type == InternetAddressType.IPv6 ? 'ipv6' : 'ipv4';
  }

  void close() {
    client.close();
  }
}

/// Family of the `ip=` query parameter embedded in a googlevideo URL.
///
/// Only the family is returned; the address itself is never logged.
String? mediaUrlIpFamily(Uri url) {
  final raw = url.queryParameters['ip'];
  if (raw == null || raw.isEmpty) return null;
  if (raw.contains(':')) return 'ipv6';
  if (RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(raw)) return 'ipv4';
  return null;
}

/// True when the URL was signed for a different IP family than the shared
/// client connects with.
bool mediaUrlIpMismatch(Uri url, {MediaIpFamily? policy}) {
  final effective = policy ?? kMediaIpFamily;
  final family = mediaUrlIpFamily(url);
  if (family == null) return false;
  return switch (effective) {
    MediaIpFamily.ipv4 => family != 'ipv4',
    MediaIpFamily.ipv6 => family != 'ipv6',
    MediaIpFamily.auto => false,
  };
}

/// One safe `[UrlInfo]` line describing a resolved stream or a googlevideo
/// attempt. Never includes the URL, visitorData, tokens or signature values.
String describeMediaUrl(
  yt.StreamInfo streamInfo, {
  required String client,
  required String phase,
  int? status,
  String? mode,
  int? ageSeconds,
  int? rangeStart,
  int? rangeEnd,
  String? concurrent,
  String? note,
}) {
  final url = streamInfo.url;
  final query = url.queryParameters;
  final ipFamily = mediaUrlIpFamily(url) ?? 'none';
  final expire = int.tryParse(query['expire'] ?? '');
  final nowSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final expireDelta = expire == null ? '?' : '${expire - nowSeconds}';
  final sparams = (query['sparams'] ?? '')
      .split(',')
      .map((name) => name.trim())
      .where((name) => name.isNotEmpty)
      .join('|');
  final family = MediaHttp.familyKeyForHost(url.host);
  final familyLabel = MediaHttp.upperFamilyLabel(family);

  final fields = <String>[
    'phase=$phase',
    'video=${streamInfo.videoId.value}',
    'client=$client',
    'host=${url.host}',
    'c=${query['c'] ?? 'none'}',
    'ip=$ipFamily',
    'expireDelta=${expireDelta}s',
    'pot=${query.containsKey('pot') ? 'yes' : 'no'}',
    'n=${query.containsKey('n') ? 'yes' : 'no'}',
    'sparams=${sparams.isEmpty ? 'none' : sparams}',
    'mime=${streamInfo.codec.mimeType}',
    'clen=${streamInfo.size.totalBytes}',
    'ratebypass=${query['ratebypass'] ?? 'none'}',
    'source=${query['source'] ?? 'none'}',
    if (status != null) 'status=$status',
    if (mode != null) 'mode=$mode',
    if (ageSeconds != null) 'urlAge=${ageSeconds}s',
    if (rangeStart != null && rangeEnd != null)
      'range=$rangeStart-$rangeEnd',
    if (status != null) 'connRemote=$familyLabel/connLocal=$familyLabel',
    if (concurrent != null) 'concurrent=$concurrent',
    if (note != null) 'note=$note',
  ];
  return '[UrlInfo] ${fields.join(' ')}';
}

/// Short, non-sensitive description of an error for recovery logs.
String mediaErrorSummary(Object error) {
  final message = error.toString();
  final scrubbed = message.replaceAll(RegExp(r'https?://\S+'), '<url>');
  final shortened = scrubbed.length > 160
      ? '${scrubbed.substring(0, 160)}...'
      : scrubbed;
  return '${error.runtimeType}: $shortened';
}

/// Tracks which media operations are running so a failing request can report
/// whether it overlapped with a prefetch, HEAD probe, other resolve or another
/// range request.
abstract final class MediaActivity {
  static final Map<String, int> _active = {};

  static void begin(String kind) {
    _active[kind] = (_active[kind] ?? 0) + 1;
  }

  static void end(String kind) {
    final remaining = (_active[kind] ?? 0) - 1;
    if (remaining <= 0) {
      _active.remove(kind);
    } else {
      _active[kind] = remaining;
    }
  }

  /// Summary of everything running right now.
  ///
  /// When [minus] is set, one running instance of that kind is ignored: used
  /// by a request to describe what *else* overlapped it.
  static String snapshot({String? minus}) {
    final parts = <String>[];
    var skippedSelf = false;
    _active.forEach((kind, count) {
      var effective = count;
      if (!skippedSelf && kind == minus) {
        skippedSelf = true;
        effective = count - 1;
      }
      if (effective <= 0) return;
      parts.add(effective > 1 ? '$kind x$effective' : kind);
    });
    if (parts.isEmpty) return 'none';
    parts.sort();
    return parts.join(',');
  }
}

/// Rolling success counter per (client variant, header mode, IP family).
///
/// Prints a `[MediaStats]` summary through unconditional [debugPrint] every
/// [window] attempts so release logcat shows which combination works.
class MediaStats {
  MediaStats({this.window = 10});

  final int window;
  int _attempts = 0;
  final Map<String, int> _ok = {};
  final Map<String, int> _total = {};
  String _lastSummary = '';

  int get attempts => _attempts;

  String get lastSummary => _lastSummary;

  void record({
    required String client,
    required String mode,
    required String family,
    required bool success,
  }) {
    final key = '$client|$mode|$family';
    _attempts++;
    _total[key] = (_total[key] ?? 0) + 1;
    if (success) {
      _ok[key] = (_ok[key] ?? 0) + 1;
    }
    if (_attempts % window != 0) return;

    final keys = _total.keys.toList()..sort();
    final summary = keys
        .map((key) => '$key=${_ok[key] ?? 0}/${_total[key]}')
        .join(' ; ');
    _lastSummary = summary;
    debugPrint(
      '[MediaStats] attempts=$_attempts window=$window summary=$summary',
    );
    // Rolling window: keep the running total in `_attempts`, reset the window
    // counters so the next summary describes the next batch of attempts.
    _ok.clear();
    _total.clear();
  }
}

/// One header/range strategy tried for a googlevideo request, in order:
///
/// (a) `param-min` - UA matching the URL `c=` client, standard headers only,
///     range as `&range=` parameter.
/// (b) `header-min` - same minimal headers, range as HTTP `Range` header.
/// (c) `param-full` / `header-full` - the full visitor/client header set,
///     range parameter first then Range header.
class MediaHeaderAttempt {
  const MediaHeaderAttempt(
    this.key, {
    required this.minimalHeaders,
    required this.rangeViaParam,
  });

  final String key;
  final bool minimalHeaders;
  final bool rangeViaParam;
}

const List<MediaHeaderAttempt> mediaHeaderAttempts = [
  MediaHeaderAttempt(
    'param-min',
    minimalHeaders: true,
    rangeViaParam: true,
  ),
  MediaHeaderAttempt(
    'header-min',
    minimalHeaders: true,
    rangeViaParam: false,
  ),
  MediaHeaderAttempt(
    'param-full',
    minimalHeaders: false,
    rangeViaParam: true,
  ),
  MediaHeaderAttempt(
    'header-full',
    minimalHeaders: false,
    rangeViaParam: false,
  ),
];

MediaHeaderAttempt? mediaHeaderAttemptFor(String? key) {
  if (key == null) return null;
  for (final attempt in mediaHeaderAttempts) {
    if (attempt.key == key) return attempt;
  }
  return null;
}

/// Standard headers only for the minimal modes: no visitor id, no
/// `X-YouTube-Client-*` headers.
const Map<String, String> mediaMinimalStandardHeaders = {
  'accept': '*/*',
  'accept-language': 'en-US,en;q=0.5',
};

/// User-Agent matching the client named by the URL's `c=` query parameter.
///
/// Falls back to [fallback] when the URL has no `c=` or names an unknown client.
String mediaUserAgentForUrl(Uri url, String fallback) {
  final c = url.queryParameters['c']?.toUpperCase();
  switch (c) {
    case 'IOS':
      return _apiClientUserAgent(yt.YoutubeApiClient.ios) ?? fallback;
    case 'VISIONOS':
      return VisionOsClient.primaryUserAgent;
    case 'ANDROID_VR':
      return _apiClientUserAgent(yt.YoutubeApiClient.androidVr) ?? fallback;
    case 'ANDROID':
      return _apiClientUserAgent(yt.YoutubeApiClient.android) ?? fallback;
    case 'WEB':
    case 'WEB_REMIX':
      return _apiClientUserAgent(yt.YoutubeApiClient.safari) ?? fallback;
    default:
      return fallback;
  }
}

String? _apiClientUserAgent(yt.YoutubeApiClient client) {
  final value = client.payload['context']?['client']?['userAgent'];
  if (value is String && value.trim().isNotEmpty) return value;
  return null;
}
