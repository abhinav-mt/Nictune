import 'package:flutter_test/flutter_test.dart';

import 'package:nictune/data/storage/channel_language_learner.dart';
import 'package:nictune/data/youtube/home_feed_service.dart';
import 'package:nictune/data/youtube/youtube_exceptions.dart';
import 'package:nictune/data/youtube/youtube_service.dart';
import 'package:nictune/data/youtube/ytmusic_radio_client.dart';
import 'package:nictune/domain/models/content_language.dart';
import 'package:nictune/domain/models/song.dart';

const _malayalamSong = Song(
  id: 'malayalam',
  title: 'Kaanum',
  artist: 'Muzik247',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);

const _malayalamSong2 = Song(
  id: 'malayalam2',
  title: 'Viral Hit',
  artist: 'Saregama Malayalam',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);

const _hindiSong = Song(
  id: 'hindi',
  title: 'Hindi Bollywood Song',
  artist: 'T-Series',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);

const _longSong = Song(
  id: 'long',
  title: 'Long One',
  artist: 'Muzik247',
  thumbnailUrl: '',
  duration: Duration(minutes: 13),
);

const _mixSong = Song(
  id: 'mix',
  title: 'Malayalam Non Stop Mix',
  artist: 'Muzik247',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);

const _nearDuplicate = Song(
  id: 'near',
  title: 'Kaanum (Official Video)',
  artist: 'Muzik247',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);

class _FakeYoutube implements YoutubeService {
  _FakeYoutube({
    this.searches = const {},
    this.playlistResults = const {},
    this.playlistSongs = const {},
    this.failingQueries = const {},
  });

  final Map<String, List<Song>> searches;
  final Map<String, List<YoutubePlaylistResult>> playlistResults;
  final Map<String, List<Song>> playlistSongs;
  final Set<String> failingQueries;

  final List<String> requestedSearches = [];
  final List<String> requestedPlaylistSearches = [];
  final List<String> requestedPlaylistIds = [];

  @override
  Future<List<Song>> search(String query) async {
    requestedSearches.add(query);
    if (failingQueries.contains(query)) throw const NoNetworkException();
    return searches[query] ?? const [];
  }

  @override
  Future<List<YoutubePlaylistResult>> searchPlaylists(String query) async {
    requestedPlaylistSearches.add(query);
    return playlistResults[query] ?? const [];
  }

  @override
  Future<List<Song>> getPlaylistSongs(
    String playlistId, {
    int limit = 50,
  }) async {
    requestedPlaylistIds.add(playlistId);
    return playlistSongs[playlistId] ?? const [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeYtMusic implements YtMusicRadioClient {
  _FakeYtMusic({this.charts = const [], this.collectionSongs = const {}});

  final List<YtMusicSection> charts;
  final Map<String, List<Song>> collectionSongs;
  final List<String> requestedCollections = [];
  int chartRequests = 0;

  @override
  Future<List<YtMusicSection>> getCharts({String country = 'IN'}) async {
    chartRequests += 1;
    return charts;
  }

  @override
  Future<List<Song>> getCollectionSongs(String browseId) async {
    requestedCollections.add(browseId);
    return collectionSongs[browseId] ?? const [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

HomeFeedService _service(
  _FakeYoutube youtube, [
  _FakeYtMusic? ytMusic,
  ChannelLanguageLearner? learner,
]) {
  return HomeFeedService(
    youtube: youtube,
    ytMusic: ytMusic ?? _FakeYtMusic(),
    channelLearner: learner,
  );
}

void main() {
  test('builds Malayalam shelves from targeted searches', () async {
    final youtube = _FakeYoutube(
      searches: const {
        'malayalam trending songs': [
          _malayalamSong,
          _hindiSong,
          _longSong,
          _mixSong,
          _nearDuplicate,
        ],
        'malayalam viral songs': [_malayalamSong2],
      },
    );

    final shelves = await _service(
      youtube,
    ).load(ContentLanguage.malayalam).toList();

    expect(shelves.map((shelf) => shelf.key), ['trending']);
    final trending = shelves.single;
    expect(trending.songs.map((song) => song.id), ['malayalam', 'malayalam2']);

    expect(
      youtube.requestedSearches,
      containsAll(<String>[
        'malayalam trending songs',
        'malayalam viral songs',
        'new malayalam songs',
        'malayalam new releases',
        'malayalam top songs',
        'malayalam hit songs',
        'malayalam melody songs',
        'malayalam romantic songs',
        'malayalam sad songs',
        'malayalam 90s hits',
        'malayalam old evergreen songs',
        'malayalam mass songs',
        'malayalam party songs',
      ]),
    );
  });

  test('learned channels filter other-language and allow same-language songs',
      () async {
    final learner = ChannelLanguageLearner.inMemory();
    for (var i = 0; i < 3; i++) {
      learner.observe(
        const Song(
          id: 'seed-ta',
          title: 'தமிழ் பாடல்',
          artist: 'Mixed Label',
          thumbnailUrl: '',
          duration: Duration(minutes: 3),
        ),
      );
      learner.observe(
        const Song(
          id: 'seed-ml',
          title: 'Malayalam Song',
          artist: 'Friendly Label',
          thumbnailUrl: '',
          duration: Duration(minutes: 3),
        ),
      );
    }

    const tamilLabelEnglishTitle = Song(
      id: 'ta-en',
      title: 'Aaromale',
      artist: 'Mixed Label',
      thumbnailUrl: '',
      duration: Duration(minutes: 3),
    );
    const malayalamLearnedEnglishTitle = Song(
      id: 'ml-en',
      title: 'Aaromale',
      artist: 'Friendly Label',
      thumbnailUrl: '',
      duration: Duration(minutes: 3),
    );
    final youtube = _FakeYoutube(
      searches: const {
        'malayalam trending songs': [
          tamilLabelEnglishTitle,
          malayalamLearnedEnglishTitle,
        ],
      },
    );

    final shelves = await _service(
      youtube,
      null,
      learner,
    ).load(ContentLanguage.malayalam).toList();

    expect(shelves.single.songs.map((song) => song.id), ['ml-en']);
  });

  test('keeps other shelves when one shelf fails', () async {
    final youtube = _FakeYoutube(
      searches: const {
        'malayalam trending songs': [_malayalamSong],
        'new malayalam songs': [_malayalamSong2],
      },
      failingQueries: const {'malayalam top songs', 'malayalam hit songs'},
    );

    final shelves = await _service(
      youtube,
    ).load(ContentLanguage.malayalam).toList();

    expect(shelves.map((shelf) => shelf.key), ['trending', 'newReleases']);
    expect(shelves.firstWhere((shelf) => shelf.key == 'trending').songs, [
      _malayalamSong,
    ]);
  });

  test('playlist search creates a lazily loaded cover card', () async {
    final youtube = _FakeYoutube(
      playlistResults: const {
        'malayalam top 50 songs': [
          YoutubePlaylistResult(
            id: 'PL1',
            title: 'Malayalam Top 50',
            videoCount: 50,
          ),
        ],
      },
      playlistSongs: const {
        'PL1': [_malayalamSong],
      },
    );
    final service = _service(youtube);

    final shelves = await service.load(ContentLanguage.malayalam).toList();
    final playlists = shelves.firstWhere((shelf) => shelf.key == 'playlists');
    final card = playlists.cards.firstWhere(
      (card) => card.key == 'playlist:PL1',
    );

    expect(card.songs, isEmpty);
    expect(card.sourceId, 'PL1');
    expect(card.isLazy, isTrue);
    expect(
      youtube.requestedPlaylistSearches,
      contains('malayalam top 50 songs'),
    );

    final songs = await service.loadCollection(
      'PL1',
      HomeSourceType.playlist,
      ContentLanguage.malayalam,
    );
    expect(songs, [_malayalamSong]);
    expect(youtube.requestedPlaylistIds, ['PL1']);
  });

  test('adds the India charts shelf only for Hindi and English', () async {
    final charts = [
      const YtMusicSection(
        title: 'Top songs',
        collections: [
          YtMusicCollection(title: 'Top 100 India', browseId: 'VL1'),
        ],
      ),
    ];

    final malayalamYt = _FakeYtMusic(charts: charts);
    final malayalam = await _service(
      _FakeYoutube(),
      malayalamYt,
    ).load(ContentLanguage.malayalam).toList();
    expect(malayalam.map((shelf) => shelf.key), isNot(contains('indiaCharts')));
    expect(malayalamYt.chartRequests, 0);

    final hindiYt = _FakeYtMusic(charts: charts);
    final hindi = await _service(
      _FakeYoutube(),
      hindiYt,
    ).load(ContentLanguage.hindi).toList();
    expect(hindi.map((shelf) => shelf.key), contains('indiaCharts'));
    expect(hindiYt.chartRequests, 1);

    final chartShelf = hindi.firstWhere((shelf) => shelf.key == 'indiaCharts');
    expect(chartShelf.title, 'India charts');
    expect(chartShelf.cards.single.sourceId, 'VL1');
    expect(chartShelf.cards.single.isLazy, isTrue);
  });

  test('loads a chart collection from browse when opened', () async {
    final ytMusic = _FakeYtMusic(
      collectionSongs: const {
        'VL1': [_malayalamSong],
      },
    );
    final service = _service(_FakeYoutube(), ytMusic);

    final songs = await service.loadCollection(
      'VL1',
      HomeSourceType.browse,
      ContentLanguage.malayalam,
    );

    expect(songs, [_malayalamSong]);
    expect(ytMusic.requestedCollections, ['VL1']);
  });

  test('language config keeps Malayalam queries in one place', () {
    expect(ContentLanguage.malayalam.trendingQueries, [
      'malayalam trending songs',
      'malayalam viral songs',
    ]);
    expect(ContentLanguage.malayalam.newReleaseQueries, [
      'new malayalam songs',
      'malayalam new releases',
    ]);
    expect(ContentLanguage.malayalam.topQueries, [
      'malayalam top songs',
      'malayalam hit songs',
    ]);
    expect(ContentLanguage.malayalam.collectionQueries.map((q) => q.query), [
      'malayalam melody songs',
      'malayalam romantic songs',
      'malayalam sad songs',
      'malayalam 90s hits',
      'malayalam old evergreen songs',
      'malayalam mass songs',
      'malayalam party songs',
    ]);
    expect(ContentLanguage.tamil.trendingQueries, [
      'tamil trending songs',
      'tamil viral songs',
    ]);
  });

  test('language check drops other scripts and keeps Malayalam', () {
    const scriptSong = Song(
      id: 'script',
      title: 'കാണും',
      artist: 'Unknown',
      thumbnailUrl: '',
      duration: Duration(minutes: 3),
    );
    const devanagariSong = Song(
      id: 'devanagari',
      title: 'गाना',
      artist: 'Unknown',
      thumbnailUrl: '',
      duration: Duration(minutes: 3),
    );
    const tamilSong = Song(
      id: 'tamil',
      title: 'பாடல்',
      artist: 'Unknown',
      thumbnailUrl: '',
      duration: Duration(minutes: 3),
    );

    expect(matchesLanguage(scriptSong, ContentLanguage.malayalam), isTrue);
    expect(matchesLanguage(devanagariSong, ContentLanguage.malayalam), isFalse);
    expect(matchesLanguage(tamilSong, ContentLanguage.malayalam), isFalse);
    expect(matchesLanguage(_malayalamSong, ContentLanguage.malayalam), isTrue);
    expect(matchesLanguage(_hindiSong, ContentLanguage.malayalam), isFalse);
  });

  test('Malayalam requires a positive language signal', () {
    Song song(String id, String title, String artist) => Song(
      id: id,
      title: title,
      artist: artist,
      thumbnailUrl: '',
      duration: const Duration(minutes: 3),
    );

    // Malayalam script in the title or channel.
    expect(
      matchesLanguage(song('a', 'കാണും', 'Unknown'), ContentLanguage.malayalam),
      isTrue,
    );
    expect(
      matchesLanguage(
        song('b', 'Kaanum', 'മലയാളം ഗാനങ്ങൾ'),
        ContentLanguage.malayalam,
      ),
      isTrue,
    );

    // The words "malayalam" / "mollywood" anywhere in the metadata.
    expect(
      matchesLanguage(
        song('c', 'Viral Hit', 'Malayalam Songs'),
        ContentLanguage.malayalam,
      ),
      isTrue,
    );
    expect(
      matchesLanguage(
        song('d', 'Best Of', 'Mollywood Playback'),
        ContentLanguage.malayalam,
      ),
      isTrue,
    );

    // Allowlisted Malayalam labels.
    for (final channel in [
      'Satyam Audios',
      'Manorama Music',
      'Millennium Audios',
      'Muzik247',
      'Think Music',
      'Sony Music South',
      'Saregama Malayalam',
      'Mathrubhumi',
      'Goodwill Entertainments',
    ]) {
      expect(
        matchesLanguage(
          song('label-$channel', 'Some Song', channel),
          ContentLanguage.malayalam,
        ),
        isTrue,
        reason: channel,
      );
    }

    // No language signal at all is dropped.
    expect(
      matchesLanguage(
        song('e', 'Summer Song', 'Unknown Artist'),
        ContentLanguage.malayalam,
      ),
      isFalse,
    );
    expect(
      matchesLanguage(
        song('f', 'Track 01', 'Records'),
        ContentLanguage.malayalam,
      ),
      isFalse,
    );

    // Explicitly another language stays out.
    expect(
      matchesLanguage(
        song('g', 'Bollywood Hit', 'T-Series'),
        ContentLanguage.malayalam,
      ),
      isFalse,
    );
    expect(
      matchesLanguage(song('h', 'பாடல்', 'Unknown'), ContentLanguage.malayalam),
      isFalse,
    );
  });
}
