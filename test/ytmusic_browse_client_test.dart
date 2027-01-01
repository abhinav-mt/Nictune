import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:nictune/data/youtube/ytmusic_radio_client.dart';

Map<String, dynamic> _browseResponse({
  required String title,
  required String videoId,
  required String duration,
}) {
  return {
    'contents': {
      'singleColumnBrowseResultsRenderer': {
        'tabs': [
          {
            'tabRenderer': {
              'content': {
                'sectionListRenderer': {
                  'contents': [
                    {
                      'musicCarouselShelfRenderer': {
                        'header': {
                          'musicCarouselShelfBasicHeaderRenderer': {
                            'title': {
                              'runs': [
                                {'text': title},
                              ],
                            },
                          },
                        },
                        'contents': [
                          {
                            'musicResponsiveListItemRenderer': {
                              'playlistItemData': {'videoId': videoId},
                              'flexColumns': [
                                {
                                  'musicResponsiveListItemFlexColumnRenderer': {
                                    'text': {
                                      'runs': [
                                        {'text': 'Browse Song'},
                                      ],
                                    },
                                  },
                                },
                                {
                                  'musicResponsiveListItemFlexColumnRenderer': {
                                    'text': {
                                      'runs': [
                                        {'text': 'Browse Artist'},
                                      ],
                                    },
                                  },
                                },
                              ],
                              'fixedColumns': [
                                {
                                  'musicResponsiveListItemFixedColumnRenderer':
                                      {
                                        'text': {
                                          'runs': [
                                            {'text': duration},
                                          ],
                                        },
                                      },
                                },
                              ],
                            },
                          },
                        ],
                      },
                    },
                  ],
                },
              },
            },
          },
        ],
      },
    },
  };
}

void main() {
  test('getCharts sends the selected country and parses shelves', () async {
    late Uri requestUri;
    late Map<String, dynamic> requestBody;
    late Map<String, String> requestHeaders;

    final client = YtMusicRadioClient(
      httpClient: MockClient((request) async {
        requestUri = request.url;
        requestHeaders = request.headers;
        requestBody = Map<String, dynamic>.from(
          jsonDecode(request.body) as Map,
        );
        return http.Response(
          jsonEncode(
            _browseResponse(
              title: 'Top songs',
              videoId: 'chartVideo',
              duration: '3:12',
            ),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );

    final sections = await client.getCharts(country: 'US');

    expect(
      requestUri.toString(),
      'https://music.youtube.com/youtubei/v1/browse?prettyPrint=false',
    );
    expect(requestHeaders['Origin'], 'https://music.youtube.com');
    expect(requestBody['browseId'], 'FEmusic_charts');

    final formData = requestBody['formData'] as Map<String, dynamic>;
    expect(formData['selectedValues'], ['US']);

    final context = requestBody['context'] as Map<String, dynamic>;
    final inner = context['client'] as Map<String, dynamic>;
    expect(inner['clientName'], 'WEB_REMIX');
    expect(inner['hl'], 'en');
    expect(inner['gl'], 'IN');

    expect(sections, hasLength(1));
    expect(sections.single.title, 'Top songs');
    expect(sections.single.songs.single.id, 'chartVideo');
    expect(
      sections.single.songs.single.duration,
      const Duration(minutes: 3, seconds: 12),
    );
  });

  test('getCharts defaults to India', () async {
    late Map<String, dynamic> requestBody;

    final client = YtMusicRadioClient(
      httpClient: MockClient((request) async {
        requestBody = Map<String, dynamic>.from(
          jsonDecode(request.body) as Map,
        );
        return http.Response(jsonEncode(<String, dynamic>{}), 200);
      }),
    );

    await client.getCharts();

    final formData = requestBody['formData'] as Map<String, dynamic>;
    expect(formData['selectedValues'], ['IN']);
  });

  test('getExplore uses the explore browse id without form data', () async {
    late Map<String, dynamic> requestBody;

    final client = YtMusicRadioClient(
      httpClient: MockClient((request) async {
        requestBody = Map<String, dynamic>.from(
          jsonDecode(request.body) as Map,
        );
        return http.Response(jsonEncode(<String, dynamic>{}), 200);
      }),
    );

    await client.getExplore();

    expect(requestBody['browseId'], 'FEmusic_explore');
    expect(requestBody.containsKey('formData'), isFalse);
  });

  test('getCollectionSongs collects unique songs across shelves', () async {
    final client = YtMusicRadioClient(
      httpClient: MockClient((request) async {
        return http.Response(
          jsonEncode(
            _browseResponse(
              title: 'Album',
              videoId: 'albumVideo',
              duration: '4:00',
            ),
          ),
          200,
        );
      }),
    );

    final songs = await client.getCollectionSongs('MPREb_album');

    expect(songs.map((song) => song.id), ['albumVideo']);
  });

  test('browse maps an HTTP failure to an exception', () async {
    final client = YtMusicRadioClient(
      httpClient: MockClient((request) async => http.Response('nope', 500)),
    );

    expect(() => client.browse('FEmusic_charts'), throwsA(isA<Exception>()));
  });
}
