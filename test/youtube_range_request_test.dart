import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:http_parser/http_parser.dart' show MediaType;
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt;

import 'package:nictune/data/youtube/media_http.dart';
import 'package:nictune/data/youtube/visionos_client.dart';
import 'package:nictune/data/youtube/youtube_audio_source.dart';
import 'package:nictune/data/youtube/youtube_service.dart';

import 'support/mp4_fixture.dart';

final Uint8List _media = mp4Fixture(8 * 1024);

yt.AudioOnlyStreamInfo _streamInfo({
  int? totalBytes,
  String? url,
  String videoId = 'abcdefghijk',
}) {
  return yt.AudioOnlyStreamInfo(
    yt.VideoId(videoId),
    140,
    Uri.parse(
      url ?? 'https://rr1.googlevideo.com/videoplayback?expire=1&v=$videoId',
    ),
    yt.StreamContainer.parse('mp4'),
    yt.FileSize(totalBytes ?? _media.length),
    yt.Bitrate(128000),
    'mp4a.40.2',
    'medium',
    const [],
    MediaType.parse('audio/mp4'),
    null,
  );
}

Future<Uint8List> _read(Stream<List<int>> stream) async {
  final builder = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    builder.add(chunk);
  }
  return builder.takeBytes();
}

String? _rangeHeader(http.Request request) {
  return request.headers['range'] ?? request.headers['Range'];
}

String? _header(http.Request request, String name) {
  for (final entry in request.headers.entries) {
    if (entry.key.toLowerCase() == name.toLowerCase()) return entry.value;
  }
  return null;
}

http.Response _serve(http.Request request, [Uint8List? source]) {
  final media = source ?? _media;
  final rangeParam = request.url.queryParameters['range'];
  final range = rangeParam ?? _rangeHeader(request);
  if (range == null) return http.Response('missing range', 400);

  final parts = range.replaceFirst('bytes=', '').split('-');
  final start = int.parse(parts[0]);
  final end = int.parse(parts[1]);
  final bytes = media.sublist(start, end + 1);

  return http.Response.bytes(
    bytes,
    206,
    headers: {
      'content-type': 'audio/mp4',
      'content-range': 'bytes $start-$end/${media.length}',
      'accept-ranges': 'bytes',
    },
    request: request,
  );
}

void main() {
  setUp(VisitorDataStore.invalidate);

  test(
    'replays the resolved result client headers instead of the last working client',
    () async {
      VisitorDataStore.record('VISITOR-X');
      final requests = <http.Request>[];
      final service = YoutubeService(
        httpClient: yt.YoutubeHttpClient(
          MockClient((request) async {
            requests.add(request);
            // Minimal header modes carry no visitor id, so they are rejected
            // here and the service falls through to the full header set.
            if (_header(request, 'x-goog-visitor-id') == null) {
              return http.Response('forbidden', 403, request: request);
            }
            return _serve(request);
          }),
        ),
        manifestResolver: (videoId, client) async {
          if (videoId == 'firstvideo1' &&
              identical(client, yt.YoutubeApiClient.ios)) {
            return yt.StreamManifest([_streamInfo(videoId: videoId)]);
          }
          if (videoId == 'secondvideo' &&
              identical(client, yt.YoutubeApiClient.androidVr)) {
            return yt.StreamManifest([_streamInfo(videoId: videoId)]);
          }
          throw Exception('HTTP 403 forbidden');
        },
      );
      addTearDown(service.dispose);
      addTearDown(VisitorDataStore.invalidate);

      final first = await service.resolvePlaybackAudio('firstvideo1');
      expect(first.clientLabel, 'ios');
      expect(first.visitorData, 'VISITOR-X');
      expect(first.headers['X-Goog-Visitor-Id'], 'VISITOR-X');
      expect(first.headers['X-Youtube-Client-Name'], isNotEmpty);
      expect(first.headers['X-Youtube-Client-Version'], isNotEmpty);

      final second = await service.resolvePlaybackAudio('secondvideo');
      expect(second.clientLabel, 'androidVr');

      // The resolver's current last-working client is now androidVr. A
      // stream resolved earlier must still be fetched with the exact identity
      // captured when its URL was produced: minimal modes are tried first,
      // then the full header set.
      requests.clear();
      final opened = await service.openAudioStream(
        first.streamInfo,
        start: 0,
        end: 1024,
        clientLabel: first.clientLabel,
        resolvedAt: first.resolvedAt,
        userAgent: first.userAgent,
        headers: first.headers,
        visitorData: first.visitorData,
      );
      expect(await _read(opened.stream), _media.sublist(0, 1024));
      expect(opened.headerMode, 'param-full');
      expect(requests, hasLength(3));
      expect(requests.take(2).every((r) => _header(r, 'x-goog-visitor-id') == null), isTrue);
      // Mode (a) used the URL parameter and minimal headers only.
      expect(requests[0].url.queryParameters['range'], '0-1023');
      expect(_rangeHeader(requests[0]), isNull);
      expect(_header(requests[0], 'x-youtube-client-name'), isNull);
      expect(_header(requests[0], 'user-agent'), first.userAgent);
      // Mode (b) switched to the Range header, still minimal headers.
      expect(requests[1].url.queryParameters.containsKey('range'), isFalse);
      expect(_rangeHeader(requests[1]), 'bytes=0-1023');
      expect(_header(requests[1], 'x-youtube-client-name'), isNull);
      // Mode (c) replayed the identity captured with the resolved result.
      final request = requests.last;
      expect(request.url.queryParameters['range'], '0-1023');
      expect(_header(request, 'x-goog-visitor-id'), 'VISITOR-X');
      expect(
        _header(request, 'x-youtube-client-name'),
        first.headers['X-Youtube-Client-Name'],
      );
      expect(
        _header(request, 'x-youtube-client-version'),
        first.headers['X-Youtube-Client-Version'],
      );
      expect(_header(request, 'user-agent'), first.userAgent);
      expect(service.debugPreferredHeaderModes['ios'], 'param-full');

      // The working mode is remembered: the next request for this client
      // starts directly with it.
      requests.clear();
      final again = await service.openAudioStream(
        first.streamInfo,
        start: 2048,
        end: 3072,
        clientLabel: first.clientLabel,
        resolvedAt: first.resolvedAt,
        userAgent: first.userAgent,
        headers: first.headers,
        visitorData: first.visitorData,
      );
      expect(await _read(again.stream), _media.sublist(2048, 3072));
      expect(again.headerMode, 'param-full');
      expect(requests, hasLength(1));
      expect(_header(requests.single, 'x-goog-visitor-id'), 'VISITOR-X');
    },
  );

  test(
    'requests the range with the URL parameter and not the header',
    () async {
      final requests = <http.Request>[];
      final service = YoutubeService(
        httpClient: yt.YoutubeHttpClient(
          MockClient((request) async {
            requests.add(request);
            return _serve(request);
          }),
        ),
      );
      addTearDown(service.dispose);

      final opened = await service.openAudioStream(
        _streamInfo(),
        start: 0,
        end: 1024,
        userAgent: 'test-ios-ua',
      );

      expect(opened.usedRangeParam, isTrue);
      expect(opened.headerMode, 'param-min');
      expect(await _read(opened.stream), _media.sublist(0, 1024));
      expect(requests, hasLength(1));
      expect(requests.single.url.queryParameters['range'], '0-1023');
      expect(_rangeHeader(requests.single), isNull);
      expect(
        requests.single.headers['user-agent'] ??
            requests.single.headers['User-Agent'],
        'test-ios-ua',
      );
      // Minimal mode carries no visitor/client identity headers.
      expect(_header(requests.single, 'x-goog-visitor-id'), isNull);
      expect(_header(requests.single, 'x-youtube-client-name'), isNull);
    },
  );

  test(
    'tries header modes in order, remembers the working one per client variant',
    () async {
      final requests = <http.Request>[];
      final service = YoutubeService(
        httpClient: yt.YoutubeHttpClient(
          MockClient((request) async {
            requests.add(request);
            final minimal = _header(request, 'x-goog-visitor-id') == null;
            final hasRangeParam = request.url.queryParameters.containsKey(
              'range',
            );
            // Reject the first experiment (minimal + range parameter) so the
            // second (minimal + Range header) is the one that succeeds.
            if (minimal && hasRangeParam) {
              return http.Response('forbidden', 403, request: request);
            }
            return _serve(request);
          }),
        ),
      );
      addTearDown(service.dispose);

      final iosInfo = _streamInfo(
        url:
            'https://rr1.googlevideo.com/videoplayback'
            '?expire=1&c=IOS&v=abcdefghijk',
      );
      final iosHeaders = {
        'X-Youtube-Client-Name': '5',
        'X-Youtube-Client-Version': '20.10.4',
        'X-Goog-Visitor-Id': 'VISITOR-IOS',
      };
      final iosUa = mediaUserAgentForUrl(
        iosInfo.url,
        'fallback-ua',
      );
      expect(iosUa, contains('iPhone'));

      final opened = await service.openAudioStream(
        iosInfo,
        start: 0,
        end: 1024,
        clientLabel: 'ios',
        userAgent: 'fallback-ua',
        headers: iosHeaders,
        visitorData: 'VISITOR-IOS',
      );
      expect(await _read(opened.stream), _media.sublist(0, 1024));
      expect(opened.headerMode, 'header-min');
      expect(opened.usedRangeParam, isFalse);
      expect(requests, hasLength(2));

      // Attempt (a): minimal headers, UA matching c=IOS, range as parameter.
      final first = requests[0];
      expect(first.url.queryParameters['range'], '0-1023');
      expect(_rangeHeader(first), isNull);
      expect(_header(first, 'user-agent'), iosUa);
      expect(_header(first, 'x-goog-visitor-id'), isNull);
      expect(_header(first, 'x-youtube-client-name'), isNull);
      expect(_header(first, 'x-youtube-client-version'), isNull);

      // Attempt (b): same minimal headers, range as HTTP Range header.
      final second = requests[1];
      expect(second.url.queryParameters.containsKey('range'), isFalse);
      expect(_rangeHeader(second), 'bytes=0-1023');
      expect(_header(second, 'user-agent'), iosUa);
      expect(_header(second, 'x-goog-visitor-id'), isNull);
      expect(_header(second, 'x-youtube-client-name'), isNull);
      expect(service.debugPreferredHeaderModes['ios'], 'header-min');

      // The next request for the same client variant starts with the
      // remembered mode and needs only one request.
      requests.clear();
      final remembered = await service.openAudioStream(
        iosInfo,
        start: 2048,
        end: 3072,
        clientLabel: 'ios',
        userAgent: 'fallback-ua',
        headers: iosHeaders,
        visitorData: 'VISITOR-IOS',
      );
      expect(await _read(remembered.stream), _media.sublist(2048, 3072));
      expect(remembered.headerMode, 'header-min');
      expect(requests, hasLength(1));
      expect(_rangeHeader(requests.single), 'bytes=2048-3071');

      // A different client variant starts its own experiment at mode (a),
      // with the User-Agent matching its own URL (`c=VISIONOS`).
      requests.clear();
      final visionOsInfo = _streamInfo(
        url:
            'https://rr1.googlevideo.com/videoplayback'
            '?expire=1&c=VISIONOS&v=abcdefghijk',
      );
      final visionOsOpened = await service.openAudioStream(
        visionOsInfo,
        start: 0,
        end: 1024,
        clientLabel: 'visionos',
        userAgent: 'fallback-ua',
        headers: iosHeaders,
        visitorData: 'VISITOR-IOS',
      );
      expect(await _read(visionOsOpened.stream), _media.sublist(0, 1024));
      expect(visionOsOpened.headerMode, 'header-min');
      expect(requests, hasLength(2));
      expect(
        _header(requests.first, 'user-agent'),
        VisionOsClient.primaryUserAgent,
      );
      expect(requests.first.url.queryParameters['range'], '0-1023');
      expect(requests.first.url.queryParameters['c'], 'VISIONOS');
      expect(service.debugPreferredHeaderModes['visionos'], 'header-min');
    },
  );

  test(
    'falls back to the HTTP Range header when the parameter is rejected',
    () async {
      final requests = <http.Request>[];
      final service = YoutubeService(
        httpClient: yt.YoutubeHttpClient(
          MockClient((request) async {
            requests.add(request);
            if (request.url.queryParameters.containsKey('range')) {
              return http.Response('', 403, request: request);
            }
            return _serve(request);
          }),
        ),
      );
      addTearDown(service.dispose);

      final opened = await service.openAudioStream(
        _streamInfo(),
        start: 1024,
        end: 2048,
      );

      expect(opened.usedRangeParam, isFalse);
      expect(opened.headerMode, 'header-min');
      expect(await _read(opened.stream), _media.sublist(1024, 2048));
      expect(requests, hasLength(2));
      expect(requests.first.url.queryParameters['range'], '1024-2047');
      expect(requests.last.url.queryParameters.containsKey('range'), isFalse);
      expect(_rangeHeader(requests.last), 'bytes=1024-2047');
    },
  );

  test('plays start, middle and end of a song with one resolved URL', () async {
    final songBytes = mp4Fixture(4013848);
    final requests = <http.Request>[];
    final service = YoutubeService(
      httpClient: yt.YoutubeHttpClient(
        MockClient((request) async {
          requests.add(request);
          return _serve(request, songBytes);
        }),
      ),
    );
    addTearDown(service.dispose);

    final resolved = ResolvedAudioStream(
      videoId: 'abcdefghijk',
      streamInfo: _streamInfo(
        totalBytes: songBytes.length,
        url: 'https://rr1.googlevideo.com/videoplayback?expire=1',
      ),
      clientLabel: 'ios',
      userAgent:
          'com.google.ios.youtube/20.10.4 '
          '(iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)',
      resolvedAt: DateTime.now().subtract(const Duration(seconds: 12)),
    );
    final source = YoutubeAudioSource(provider: service, resolved: resolved);

    // The whole song is one large upstream request; the player then reads the
    // start, seeks to the middle and finally reads the last bytes from RAM.
    final ranges = <(int, int)>[
      (0, 1048576),
      (1048576, 2097152),
      (1500000, 1600000),
      (songBytes.length - 100000, songBytes.length),
    ];
    for (final (start, end) in ranges) {
      final response = await source.request(start, end);
      expect(await _read(response.stream), songBytes.sublist(start, end));
    }

    source.reportSession('test end');

    expect(requests, hasLength(1));
    expect(
      requests.single.url.queryParameters['range'],
      '0-${songBytes.length - 1}',
    );
    expect(
      requests.every((request) => request.url.queryParameters['range'] != null),
      isTrue,
    );
  });
}
