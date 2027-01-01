import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:nictune/data/youtube/visionos_client.dart';

String? _header(http.BaseRequest request, String name) {
  for (final entry in request.headers.entries) {
    if (entry.key.toLowerCase() == name.toLowerCase()) return entry.value;
  }
  return null;
}

String _swBody(String visitor) {
  final data = [
    [
      null,
      null,
      [
        [
          [
            null,
            null,
            null,
            null,
            null,
            null,
            null,
            null,
            null,
            null,
            null,
            null,
            null,
            visitor,
          ],
        ],
      ],
    ],
  ];
  return ")]}'\n${jsonEncode(data)}";
}

String _playerBody({
  required String visitor,
  required String status,
  String? reason,
}) {
  return jsonEncode({
    'playabilityStatus': {
      'status': status,
      if (reason != null) 'reason': reason,
    },
    'responseContext': {'visitorData': visitor},
    'streamingData': {
      'adaptiveFormats': [
        {
          'itag': 140,
          'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
          'bitrate': 129000,
          'contentLength': '4013848',
          'url':
              'https://rr1.googlevideo.com/videoplayback'
              '?ratebypass=yes&clen=4013848',
        },
      ],
    },
  });
}

void main() {
  setUp(VisitorDataStore.invalidate);

  test('sends visitorData in the player body and header', () async {
    final requests = <http.Request>[];
    final httpClient = MockClient((request) async {
      requests.add(request);
      if (request.url.path == '/sw.js_data') {
        return http.Response(_swBody('VISITOR-123'), 200);
      }
      if (request.url.path.endsWith('/player')) {
        return http.Response(
          _playerBody(visitor: 'VISITOR-123', status: 'OK'),
          200,
        );
      }
      return http.Response('', 404);
    });

    final visionOs = VisionOsClient(httpClient: httpClient);
    final manifest = await visionOs.getManifest(
      'abcdefghijk',
      VisionOsClient.variants.first,
    );

    expect(manifest.audioOnly.single.tag, 140);
    expect(manifest.audioOnly.single.size.totalBytes, 4013848);
    expect(manifest.audioOnly.single.isThrottled, isFalse);

    final player = requests.lastWhere(
      (request) => request.url.path.endsWith('/player'),
    );
    final body = jsonDecode(player.body) as Map<String, dynamic>;
    expect(body['context']['client']['visitorData'], 'VISITOR-123');
    expect(_header(player, 'X-Goog-Visitor-Id'), 'VISITOR-123');
    expect(_header(player, 'X-YouTube-Client-Name'), '101');
    expect(_header(player, 'X-YouTube-Client-Version'), '1.02');
    expect(
      _header(player, 'User-Agent'),
      VisionOsClient.variants.first.userAgent,
    );
    expect(body['context']['client']['clientName'], 'VISIONOS');
  });

  test(
    'refreshes visitorData once when YouTube answers with bot-check',
    () async {
      var swCalls = 0;
      var playerCalls = 0;
      final playerVisitors = <String?>[];

      final httpClient = MockClient((request) async {
        if (request.url.path == '/sw.js_data') {
          swCalls++;
          return http.Response(
            _swBody(swCalls == 1 ? 'OLD-VISITOR' : 'NEW-VISITOR'),
            200,
          );
        }
        if (request.url.path.endsWith('/player')) {
          playerCalls++;
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          playerVisitors.add(
            body['context']['client']['visitorData'] as String?,
          );
          if (playerCalls == 1) {
            return http.Response(
              _playerBody(
                visitor: 'OLD-VISITOR',
                status: 'LOGIN_REQUIRED',
                reason: 'Sign in to confirm you are not a bot',
              ),
              200,
            );
          }
          return http.Response(
            _playerBody(visitor: 'NEW-VISITOR', status: 'OK'),
            200,
          );
        }
        return http.Response('', 404);
      });

      final visionOs = VisionOsClient(httpClient: httpClient);
      final manifest = await visionOs.getManifest(
        'abcdefghijk',
        VisionOsClient.variants.first,
      );

      expect(manifest.audioOnly, hasLength(1));
      expect(playerCalls, 2);
      expect(playerVisitors, ['OLD-VISITOR', 'NEW-VISITOR']);
    },
  );
}
