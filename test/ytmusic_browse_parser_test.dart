import 'package:flutter_test/flutter_test.dart';

import 'package:nictune/data/youtube/ytmusic_radio_client.dart';

Map<String, dynamic> _flex(String text) {
  return {
    'musicResponsiveListItemFlexColumnRenderer': {
      'text': {
        'runs': [
          {'text': text},
        ],
      },
    },
  };
}

Map<String, dynamic> _fixed(String text) {
  return {
    'musicResponsiveListItemFixedColumnRenderer': {
      'text': {
        'runs': [
          {'text': text},
        ],
      },
    },
  };
}

Map<String, dynamic> _songItem({
  required String videoId,
  required String title,
  required String artist,
  String? duration,
}) {
  return {
    'musicResponsiveListItemRenderer': {
      'playlistItemData': {'videoId': videoId},
      'thumbnail': {
        'musicThumbnailRenderer': {
          'thumbnail': {
            'thumbnails': [
              {
                'url': 'https://img.example/$videoId.jpg',
                'width': 120,
                'height': 120,
              },
            ],
          },
        },
      },
      'flexColumns': [
        _flex(title),
        {
          'musicResponsiveListItemFlexColumnRenderer': {
            'text': {
              'runs': [
                {'text': artist},
                {'text': ' • '},
                {'text': '2M views'},
              ],
            },
          },
        },
      ],
      'fixedColumns': duration == null ? <dynamic>[] : [_fixed(duration)],
    },
  };
}

Map<String, dynamic> _collectionItem({
  required String title,
  required String browseId,
  String subtitle = 'Playlist',
}) {
  return {
    'musicTwoRowItemRenderer': {
      'title': {
        'runs': [
          {'text': title},
        ],
      },
      'subtitle': {
        'runs': [
          {'text': subtitle},
        ],
      },
      'navigationEndpoint': {
        'browseEndpoint': {'browseId': browseId},
      },
      'thumbnailRenderer': {
        'musicThumbnailRenderer': {
          'thumbnail': {
            'thumbnails': [
              {
                'url': 'https://img.example/$browseId.jpg',
                'width': 200,
                'height': 200,
              },
            ],
          },
        },
      },
    },
  };
}

Map<String, dynamic> _carousel(String title, List<Map<String, dynamic>> items) {
  return {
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
      'contents': items,
    },
  };
}

void main() {
  test('parses nested carousel songs and collection cards', () {
    final root = <String, dynamic>{
      'contents': {
        'singleColumnBrowseResultsRenderer': {
          'tabs': [
            {
              'tabRenderer': {
                'content': {
                  'sectionListRenderer': {
                    'contents': [
                      _carousel('Trending', [
                        _songItem(
                          videoId: 'song1',
                          title: 'Song One',
                          artist: 'Artist One',
                          duration: '3:30',
                        ),
                        _songItem(
                          videoId: 'tooLong',
                          title: 'Long Mix',
                          artist: 'DJ',
                          duration: '12:30',
                        ),
                        _songItem(
                          videoId: 'noDuration',
                          title: 'No Duration',
                          artist: 'Artist',
                        ),
                        _songItem(
                          videoId: 'song1',
                          title: 'Song One Copy',
                          artist: 'Artist One',
                          duration: '3:30',
                        ),
                      ]),
                      _carousel('New albums & singles', [
                        _collectionItem(title: 'Album A', browseId: 'MPREb_a'),
                        _collectionItem(title: 'Album B', browseId: 'MPREb_b'),
                      ]),
                    ],
                  },
                },
              },
            },
          ],
        },
      },
    };

    final sections = parseYtMusicSections(root);

    expect(sections, hasLength(2));

    final trending = sections.first;
    expect(trending.title, 'Trending');
    expect(trending.songs, hasLength(1));
    expect(trending.songs.first.id, 'song1');
    expect(trending.songs.first.title, 'Song One');
    expect(trending.songs.first.artist, 'Artist One');
    expect(
      trending.songs.first.duration,
      const Duration(minutes: 3, seconds: 30),
    );
    expect(trending.songs.first.thumbnailUrl, 'https://img.example/song1.jpg');

    final albums = sections.last;
    expect(albums.songs, isEmpty);
    expect(albums.collections.map((collection) => collection.browseId), [
      'MPREb_a',
      'MPREb_b',
    ]);
    expect(albums.collections.first.title, 'Album A');
  });

  test('reads a direct musicShelfRenderer title and two-row songs', () {
    final root = <String, dynamic>{
      'musicShelfRenderer': {
        'title': {
          'runs': [
            {'text': 'Top songs'},
          ],
        },
        'contents': [
          {
            'musicTwoRowItemRenderer': {
              'navigationEndpoint': {
                'watchEndpoint': {'videoId': 'videoSong'},
              },
              'lengthText': {
                'runs': [
                  {'text': '4:05'},
                ],
              },
              'title': {
                'runs': [
                  {'text': 'Two Row Song'},
                ],
              },
              'subtitle': {
                'runs': [
                  {'text': 'Two Row Artist • Album'},
                ],
              },
              'thumbnailRenderer': {
                'musicThumbnailRenderer': {
                  'thumbnail': {
                    'thumbnails': [
                      {
                        'url': 'https://img.example/two.jpg',
                        'width': 90,
                        'height': 90,
                      },
                    ],
                  },
                },
              },
            },
          },
        ],
      },
    };

    final sections = parseYtMusicSections(root);

    expect(sections, hasLength(1));
    expect(sections.first.title, 'Top songs');
    expect(sections.first.songs.single.id, 'videoSong');
    expect(sections.first.songs.single.artist, 'Two Row Artist');
    expect(
      sections.first.songs.single.duration,
      const Duration(minutes: 4, seconds: 5),
    );
  });

  test('returns an empty list for responses without shelves', () {
    expect(parseYtMusicSections(const {'contents': {}}), isEmpty);
  });
}
