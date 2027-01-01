import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:nictune/data/youtube/ytmusic_radio_client.dart';
import 'package:nictune/domain/models/song.dart';

Map<String, dynamic> _fixture() {
  final raw = File('test/fixtures/ytmusic_next.json').readAsStringSync();
  return Map<String, dynamic>.from(jsonDecode(raw) as Map);
}

const _seed = Song(
  id: 'seedVideo',
  title: 'Veera',
  artist: 'Anirudh Ravichander',
  thumbnailUrl: '',
  duration: Duration(minutes: 3, seconds: 45),
);

void main() {
  group('parseRadioPage', () {
    test('parses songs from the music queue', () {
      final page = parseRadioPage(_fixture());

      expect(page.songs, hasLength(3));
      expect(page.songs.map((song) => song.id), [
        'seedVideo',
        'ragaVideo',
        'automixVideo',
      ]);
    });

    test('maps title, artist, thumbnail and duration', () {
      final page = parseRadioPage(_fixture());
      final raga = page.songs[1];

      expect(raga.title, 'Raga of Revenge');
      expect(raga.artist, 'Anirudh Ravichander');
      expect(raga.thumbnailUrl, 'https://img.example/raga.jpg');
      expect(raga.duration, const Duration(minutes: 4, seconds: 12));
    });

    test('strips the "- Topic" suffix from bylines', () {
      final page = parseRadioPage(_fixture());
      expect(page.songs[1].artist, isNot(contains('Topic')));
    });

    test('reads the automix renderer wrapper', () {
      final page = parseRadioPage(_fixture());
      final automix = page.songs[2];

      expect(automix.id, 'automixVideo');
      expect(automix.title, 'Automix Track');
      expect(
        automix.duration,
        const Duration(hours: 1, minutes: 3, seconds: 45),
      );
    });

    test('skips items with no duration or no video id', () {
      final page = parseRadioPage(_fixture());
      expect(page.songs.map((song) => song.id), isNot(contains('noDuration')));
      expect(page.songs.map((song) => song.id), isNot(contains('missingId')));
    });

    test('drops exact duplicate video ids', () {
      final page = parseRadioPage(_fixture());
      expect(page.songs.where((song) => song.id == 'ragaVideo'), hasLength(1));
    });

    test('extracts the continuation token', () {
      final page = parseRadioPage(_fixture());
      expect(page.continuation, 'CONTINUATION_TOKEN_123');
    });

    test('accepts nextContinuationData as well', () {
      final page = parseRadioPage({
        'contents': {
          'singleColumnMusicWatchNextResultsRenderer': {
            'tabbedRenderer': {
              'watchNextTabbedResultsRenderer': {
                'tabs': [
                  {
                    'tabRenderer': {
                      'content': {
                        'musicQueueRenderer': {
                          'content': {
                            'playlistPanelRenderer': {
                              'contents': <dynamic>[],
                              'continuations': [
                                {
                                  'nextContinuationData': {
                                    'continuation': 'LEGACY_TOKEN',
                                  },
                                },
                              ],
                            },
                          },
                        },
                      },
                    },
                  },
                ],
              },
            },
          },
        },
      });

      expect(page.continuation, 'LEGACY_TOKEN');
    });

    test('finds a nested playlistPanelRenderer as a fallback', () {
      final page = parseRadioPage({
        'someWrapper': {
          'playlistPanelRenderer': {
            'contents': [
              {
                'playlistPanelVideoRenderer': {
                  'videoId': 'nested',
                  'title': {
                    'runs': [
                      {'text': 'Nested Song'},
                    ],
                  },
                  'lengthText': {
                    'runs': [
                      {'text': '2:00'},
                    ],
                  },
                },
              },
            ],
          },
        },
      });

      expect(page.songs, hasLength(1));
      expect(page.songs.first.id, 'nested');
    });

    test('missing keys return an empty page instead of throwing', () {
      expect(parseRadioPage({}).songs, isEmpty);
      expect(parseRadioPage({'contents': null}).songs, isEmpty);
      expect(
        parseRadioPage({
          'contents': {
            'singleColumnMusicWatchNextResultsRenderer': {
              'tabbedRenderer': {
                'watchNextTabbedResultsRenderer': {'tabs': <dynamic>[]},
              },
            },
          },
        }).songs,
        isEmpty,
      );
    });

    test('skips malformed contents and malformed items', () {
      final page = parseRadioPage({
        'someWrapper': {
          'playlistPanelRenderer': {
            'contents': [
              null,
              42,
              {'playlistPanelVideoRenderer': 'not a map'},
              {
                'playlistPanelVideoRenderer': {
                  'videoId': 'ok',
                  'title': {
                    'runs': [
                      {'text': 'Good '},
                      {'text': 'Song'},
                    ],
                  },
                  'lengthText': {'simpleText': '3:00'},
                },
              },
            ],
          },
        },
      });

      expect(page.songs, hasLength(1));
      expect(page.songs.first.title, 'Good Song');
    });
  });

  group('parseRadioDuration', () {
    test('parses mm:ss', () {
      expect(
        parseRadioDuration('3:45'),
        const Duration(minutes: 3, seconds: 45),
      );
    });

    test('parses hh:mm:ss', () {
      expect(
        parseRadioDuration('1:03:45'),
        const Duration(hours: 1, minutes: 3, seconds: 45),
      );
    });

    test('rejects missing or malformed values', () {
      expect(parseRadioDuration(null), isNull);
      expect(parseRadioDuration(''), isNull);
      expect(parseRadioDuration('abc'), isNull);
      expect(parseRadioDuration('1:2:3:4'), isNull);
      expect(parseRadioDuration('0:00'), isNull);
    });
  });

  group('YtMusicRadioClient', () {
    test('sends the radio request and parses the response', () async {
      late Map<String, dynamic> requestBody;
      late Uri requestUri;
      late Map<String, String> requestHeaders;

      final client = YtMusicRadioClient(
        httpClient: MockClient((request) async {
          requestUri = request.url;
          requestHeaders = request.headers;
          requestBody = Map<String, dynamic>.from(
            jsonDecode(request.body) as Map,
          );
          final body = File(
            'test/fixtures/ytmusic_next.json',
          ).readAsStringSync();
          return http.Response.bytes(
            utf8.encode(body),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );

      final page = await client.fetchPage(_seed);

      expect(
        requestUri.toString(),
        'https://music.youtube.com/youtubei/v1/next?prettyPrint=false',
      );
      expect(requestHeaders['Origin'], 'https://music.youtube.com');
      expect(requestHeaders['Content-Type'], contains('application/json'));

      final context = requestBody['context'] as Map<String, dynamic>;
      final inner = context['client'] as Map<String, dynamic>;
      expect(inner['clientName'], 'WEB_REMIX');
      expect(inner['hl'], 'en');
      expect(inner['gl'], 'IN');
      expect(requestBody['videoId'], 'seedVideo');
      expect(requestBody['playlistId'], 'RDAMVMseedVideo');
      expect(requestBody['params'], 'wAEB');
      expect(requestBody.containsKey('continuation'), isFalse);

      expect(page.songs, hasLength(3));
      expect(page.continuation, 'CONTINUATION_TOKEN_123');
    });

    test('sends only the continuation for refills', () async {
      late Map<String, dynamic> requestBody;

      final client = YtMusicRadioClient(
        httpClient: MockClient((request) async {
          requestBody = Map<String, dynamic>.from(
            jsonDecode(request.body) as Map,
          );
          return http.Response(
            jsonEncode({
              'someWrapper': {
                'playlistPanelRenderer': {
                  'contents': <dynamic>[],
                  'continuations': [
                    {
                      'nextRadioContinuationData': {
                        'continuation': 'NEXT_TOKEN',
                      },
                    },
                  ],
                },
              },
            }),
            200,
          );
        }),
      );

      final page = await client.fetchPage(_seed, continuation: 'TOKEN');

      expect(requestBody['continuation'], 'TOKEN');
      expect(requestBody.containsKey('videoId'), isFalse);
      expect(requestBody.containsKey('playlistId'), isFalse);
      expect(page.continuation, 'NEXT_TOKEN');
    });

    test('throws a YouTube error for non-200 responses', () async {
      final client = YtMusicRadioClient(
        httpClient: MockClient((request) async => http.Response('nope', 500)),
      );

      expect(() => client.fetchPage(_seed), throwsA(isA<Exception>()));
    });

    test('throws a YouTube error for invalid JSON', () async {
      final client = YtMusicRadioClient(
        httpClient: MockClient(
          (request) async => http.Response('not json', 200),
        ),
      );

      expect(() => client.fetchPage(_seed), throwsA(isA<Exception>()));
    });
  });
}
