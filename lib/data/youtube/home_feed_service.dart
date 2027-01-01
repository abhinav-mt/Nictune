import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/utils/debug_log.dart';
import '../../domain/models/content_language.dart';
import '../../domain/models/song.dart';
import '../storage/channel_language_learner.dart';
import 'song_filters.dart';
import 'ytmusic_radio_client.dart';
import 'youtube_exceptions.dart';
import 'youtube_service.dart';

/// The categories Home exposes through its filter chips.
enum HomeFeedCategory {
  trending('trending'),
  newReleases('newReleases'),
  top('top');

  const HomeFeedCategory(this.key);

  final String key;
}

/// How a shelf is rendered on Home.
enum HomeShelfKind { featured, playlists, songs, charts }

/// Where a lazily loaded card gets its songs from.
enum HomeSourceType { playlist, browse }

/// One cover card on a Home shelf.
@immutable
class HomeCard {
  const HomeCard({
    required this.key,
    required this.title,
    required this.subtitle,
    required this.typeLabel,
    required this.songs,
    this.coverUrl = '',
    this.sourceId,
    this.sourceType,
    this.singleSong = false,
  });

  /// Stable key also used by the read-only list route.
  final String key;
  final String title;
  final String subtitle;
  final String typeLabel;
  final List<Song> songs;
  final String coverUrl;

  /// Set when [songs] are loaded only after the card is opened.
  final String? sourceId;
  final HomeSourceType? sourceType;

  /// A single-song card plays with radio instead of opening a list.
  final bool singleSong;

  bool get isLazy => sourceId != null && songs.isEmpty;

  Map<String, dynamic> toJson() {
    return {
      'key': key,
      'title': title,
      'subtitle': subtitle,
      'typeLabel': typeLabel,
      'songs': songs.map((song) => song.toJson()).toList(growable: false),
      'coverUrl': coverUrl,
      'sourceId': sourceId,
      'sourceType': sourceType?.name,
      'singleSong': singleSong,
    };
  }

  factory HomeCard.fromJson(Map<String, dynamic> json) {
    return HomeCard(
      key: json['key'] as String,
      title: json['title'] as String,
      subtitle: json['subtitle'] as String? ?? '',
      typeLabel: json['typeLabel'] as String? ?? 'Playlist',
      songs: ((json['songs'] as List?) ?? const [])
          .whereType<Map>()
          .map((raw) => Song.fromJson(Map<String, dynamic>.from(raw)))
          .toList(growable: false),
      coverUrl: json['coverUrl'] as String? ?? '',
      sourceId: json['sourceId'] as String?,
      sourceType: _sourceTypeFromName(json['sourceType'] as String?),
      singleSong: json['singleSong'] as bool? ?? false,
    );
  }

  static HomeSourceType? _sourceTypeFromName(String? name) {
    if (name == null) return null;
    for (final value in HomeSourceType.values) {
      if (value.name == name) return value;
    }
    return null;
  }
}

/// One horizontal Home shelf.
@immutable
class HomeShelf {
  const HomeShelf({
    required this.key,
    required this.title,
    required this.kind,
    required this.order,
    this.category,
    this.songs = const [],
    this.cards = const [],
  });

  final String key;
  final String title;
  final HomeShelfKind kind;

  /// Position used to restore the designed shelf order while shelves load in
  /// parallel and can arrive in any order.
  final int order;
  final HomeFeedCategory? category;

  /// Full song list for song shelves (also used by "Show all").
  final List<Song> songs;
  final List<HomeCard> cards;

  bool get isEmpty => songs.isEmpty && cards.isEmpty;

  Map<String, dynamic> toJson() {
    return {
      'key': key,
      'title': title,
      'kind': kind.name,
      'order': order,
      'category': category?.name,
      'songs': songs.map((song) => song.toJson()).toList(growable: false),
      'cards': cards.map((card) => card.toJson()).toList(growable: false),
    };
  }

  factory HomeShelf.fromJson(Map<String, dynamic> json) {
    return HomeShelf(
      key: json['key'] as String,
      title: json['title'] as String,
      kind: HomeShelfKind.values.firstWhere(
        (value) => value.name == json['kind'],
      ),
      order: (json['order'] as num?)?.toInt() ?? 0,
      category: _categoryFromName(json['category'] as String?),
      songs: ((json['songs'] as List?) ?? const [])
          .whereType<Map>()
          .map((raw) => Song.fromJson(Map<String, dynamic>.from(raw)))
          .toList(growable: false),
      cards: ((json['cards'] as List?) ?? const [])
          .whereType<Map>()
          .map((raw) => HomeCard.fromJson(Map<String, dynamic>.from(raw)))
          .toList(growable: false),
    );
  }

  static HomeFeedCategory? _categoryFromName(String? name) {
    if (name == null) return null;
    for (final value in HomeFeedCategory.values) {
      if (value.name == name) return value;
    }
    return null;
  }
}

/// Builds Home shelves from targeted searches in the selected language.
///
/// Every top-level shelf is fetched in parallel. Each future catches its own
/// failure and returns `null`, so one broken query only hides that shelf.
class HomeFeedService {
  HomeFeedService({
    required YoutubeService youtube,
    required YtMusicRadioClient ytMusic,
    ChannelLanguageLearner? channelLearner,
  }) : _youtube = youtube,
       _ytMusic = ytMusic,
       _channelLearner = channelLearner;

  final YoutubeService _youtube;
  final YtMusicRadioClient _ytMusic;
  final ChannelLanguageLearner? _channelLearner;

  static const int _maxSongsPerShelf = 20;
  static const int _maxCollectionSongs = 20;
  static const int _maxPlaylistCards = 4;
  static const int _maxChartCards = 8;
  static const Duration _timeout = Duration(seconds: 10);

  bool _lastLoadSawNetworkError = false;

  /// True when the most recent [load] hit a [NoNetworkException].
  ///
  /// Every shelf hides its own errors, so Home uses this flag to tell a true
  /// empty feed from an offline device and show "No connection" instead.
  bool get lastLoadSawNetworkError => _lastLoadSawNetworkError;

  /// Emits each shelf as soon as it finishes loading.
  Stream<HomeShelf> load(ContentLanguage language) async* {
    _lastLoadSawNetworkError = false;
    final learner = _channelLearner;
    if (learner != null) {
      try {
        await learner.ensureLoaded();
      } catch (_) {}
    }
    final futures = <Future<HomeShelf?>>[
      _songShelf(language, HomeFeedCategory.trending, order: 0),
      _playlistsShelf(language, order: 1),
      _songShelf(language, HomeFeedCategory.newReleases, order: 2),
      _songShelf(language, HomeFeedCategory.top, order: 3),
      if (language.usesIndiaCharts) _chartShelf(language, order: 4),
    ];

    yield* Stream<HomeShelf?>.fromFutures(
      futures,
    ).where((shelf) => shelf != null).cast<HomeShelf>();
  }

  /// Loads songs for a cover card that was shown without its songs.
  Future<List<Song>> loadCollection(
    String sourceId,
    HomeSourceType sourceType,
    ContentLanguage language,
  ) async {
    try {
      final learner = _channelLearner;
      if (learner != null) {
        try {
          await learner.ensureLoaded();
        } catch (_) {}
      }
      final songs = switch (sourceType) {
        HomeSourceType.playlist =>
          await _youtube.getPlaylistSongs(sourceId).timeout(_timeout),
        HomeSourceType.browse =>
          await _ytMusic.getCollectionSongs(sourceId).timeout(_timeout),
      };
      _observeSongs(songs);

      final filtered = _merge([songs], language, max: _maxCollectionSongs);
      debugLog(
        'Home collection source=$sourceId type=${sourceType.name} '
        'language=${language.name} songs=${filtered.length}',
      );
      return List<Song>.unmodifiable(filtered);
    } catch (error) {
      debugLog('Home collection source=$sourceId failed: $error');
      return const [];
    }
  }

  Future<HomeShelf?> _songShelf(
    ContentLanguage language,
    HomeFeedCategory category, {
    required int order,
  }) async {
    try {
      final queries = switch (category) {
        HomeFeedCategory.trending => language.trendingQueries,
        HomeFeedCategory.newReleases => language.newReleaseQueries,
        HomeFeedCategory.top => language.topQueries,
      };

      final batches = await Future.wait(
        queries.map((query) => _search(language, query, category.key)),
      );
      final songs = _merge(batches, language);
      if (songs.isEmpty) {
        debugLog(
          'Home shelf ${category.key} language=${language.name} '
          'songs=0 (hidden)',
        );
        return null;
      }

      final cards = [
        for (final song in songs)
          HomeCard(
            key: 'song:${song.id}',
            title: song.title,
            subtitle: song.artist,
            typeLabel: 'Song',
            songs: [song],
            coverUrl: song.thumbnailUrl,
            singleSong: true,
          ),
      ];

      final shelf = HomeShelf(
        key: category.key,
        title: switch (category) {
          HomeFeedCategory.trending => 'Trending now',
          HomeFeedCategory.newReleases => 'New releases',
          HomeFeedCategory.top => 'Top hits',
        },
        kind: HomeShelfKind.songs,
        order: order,
        category: category,
        songs: List<Song>.unmodifiable(songs),
        cards: List<HomeCard>.unmodifiable(cards),
      );
      debugLog(
        'Home shelf ${shelf.key} language=${language.name} '
        'songs=${songs.length}',
      );
      return shelf;
    } catch (error) {
      debugLog(
        'Home shelf ${category.key} language=${language.name} failed: $error',
      );
      return null;
    }
  }

  Future<HomeShelf?> _playlistsShelf(
    ContentLanguage language, {
    required int order,
  }) async {
    try {
      final collectionCards = await Future.wait(
        language.collectionQueries.map((query) async {
          final songs = await _search(language, query.query, 'playlists');
          final unique = _merge([songs], language, max: _maxCollectionSongs);
          if (unique.isEmpty) return null;

          debugLog(
            'Home collection "${query.title}" language=${language.name} '
            'query="${query.query}" songs=${unique.length}',
          );
          return HomeCard(
            key: 'collection:${query.slug}',
            title: query.title,
            subtitle: '${language.displayName} · ${unique.length} songs',
            typeLabel: 'Playlist',
            songs: List<Song>.unmodifiable(unique),
            coverUrl: unique.first.thumbnailUrl,
          );
        }),
      );

      final cards = <HomeCard>[
        for (final card in collectionCards)
          if (card != null) card,
      ];
      cards.addAll(await _playlistSearchCards(language));

      if (cards.isEmpty) {
        debugLog('Home shelf playlists language=${language.name} empty');
        return null;
      }

      final shelf = HomeShelf(
        key: 'playlists',
        title: 'Top daily playlists',
        kind: HomeShelfKind.playlists,
        order: order,
        cards: List<HomeCard>.unmodifiable(cards),
      );
      debugLog(
        'Home shelf playlists language=${language.name} '
        'cards=${cards.length}',
      );
      return shelf;
    } catch (error) {
      debugLog('Home shelf playlists language=${language.name} failed: $error');
      return null;
    }
  }

  Future<List<HomeCard>> _playlistSearchCards(ContentLanguage language) async {
    final results = await Future.wait(
      language.playlistQueries.map((query) async {
        try {
          final playlists = await _youtube
              .searchPlaylists(query)
              .timeout(_timeout);
          debugLog(
            'Home playlist search language=${language.name} query="$query" '
            'results=${playlists.length}',
          );
          return playlists;
        } catch (error) {
          if (error is NoNetworkException) _lastLoadSawNetworkError = true;
          debugLog(
            'Home playlist search language=${language.name} query="$query" '
            'failed: $error',
          );
          return const <YoutubePlaylistResult>[];
        }
      }),
    );

    final cards = <HomeCard>[];
    final seen = <String>{};
    for (final playlist in results.expand((batch) => batch)) {
      if (!seen.add(playlist.id)) continue;
      cards.add(
        HomeCard(
          key: 'playlist:${playlist.id}',
          title: playlist.title,
          subtitle: playlist.videoCount > 0
              ? '${language.displayName} · ${playlist.videoCount} songs'
              : '${language.displayName} · playlist',
          typeLabel: 'Playlist',
          songs: const [],
          coverUrl: playlist.thumbnailUrl,
          sourceId: playlist.id,
          sourceType: HomeSourceType.playlist,
        ),
      );
      if (cards.length >= _maxPlaylistCards) break;
    }
    return cards;
  }

  Future<HomeShelf?> _chartShelf(
    ContentLanguage language, {
    required int order,
  }) async {
    try {
      final sections = await _ytMusic.getCharts().timeout(_timeout);
      for (final section in sections) {
        _observeSongs(section.songs);
      }
      final cards = <HomeCard>[];
      final seen = <String>{};

      for (final section in sections) {
        if (section.songs.isNotEmpty && seen.add('songs:${section.title}')) {
          cards.add(
            HomeCard(
              key: 'chart:${section.title}',
              title: section.title,
              subtitle: 'India charts · ${section.songs.length} songs',
              typeLabel: 'Chart',
              songs: section.songs,
              coverUrl: section.songs.first.thumbnailUrl,
            ),
          );
        }

        for (final collection in section.collections) {
          if (!seen.add(collection.browseId)) continue;
          cards.add(
            HomeCard(
              key: 'chart:${collection.browseId}',
              title: collection.title,
              subtitle: collection.subtitle.isEmpty
                  ? 'India charts'
                  : collection.subtitle,
              typeLabel: 'Chart',
              songs: const [],
              coverUrl: collection.thumbnailUrl,
              sourceId: collection.browseId,
              sourceType: HomeSourceType.browse,
            ),
          );
          if (cards.length >= _maxChartCards) break;
        }
        if (cards.length >= _maxChartCards) break;
      }

      if (cards.isEmpty) {
        debugLog('Home shelf indiaCharts language=${language.name} empty');
        return null;
      }

      debugLog(
        'Home shelf indiaCharts language=${language.name} '
        'cards=${cards.length}',
      );
      return HomeShelf(
        key: 'indiaCharts',
        title: 'India charts',
        kind: HomeShelfKind.charts,
        order: order,
        cards: List<HomeCard>.unmodifiable(cards),
      );
    } catch (error) {
      if (error is NoNetworkException) _lastLoadSawNetworkError = true;
      debugLog(
        'Home shelf indiaCharts language=${language.name} failed: $error',
      );
      return null;
    }
  }

  Future<List<Song>> _search(
    ContentLanguage language,
    String query,
    String shelfKey,
  ) async {
    try {
      final results = await _youtube.search(query).timeout(_timeout);
      _observeSongs(results);
      final kept = <Song>[];
      var dropped = 0;

      for (final song in results) {
        if (!_isUsableSong(song) ||
            !_isAllowedTitle(song) ||
            !matchesLanguage(
              song,
              language,
              channelLanguages: _channelLearner,
            )) {
          dropped += 1;
          continue;
        }
        kept.add(song);
      }

      debugLog(
        'Home shelf $shelfKey language=${language.name} query="$query" '
        'kept=${kept.length} dropped=$dropped',
      );
      return kept;
    } catch (error) {
      if (error is NoNetworkException) _lastLoadSawNetworkError = true;
      debugLog(
        'Home shelf $shelfKey language=${language.name} query="$query" '
        'failed: $error',
      );
      return const [];
    }
  }

  List<Song> _merge(
    Iterable<List<Song>> batches,
    ContentLanguage language, {
    int max = _maxSongsPerShelf,
  }) {
    final songs = <Song>[];
    final seenIds = <String>{};
    final seenTitles = <String>{};

    for (final batch in batches) {
      for (final song in batch) {
        if (!_isUsableSong(song) ||
            !_isAllowedTitle(song) ||
            !matchesLanguage(
              song,
              language,
              channelLanguages: _channelLearner,
            )) {
          continue;
        }
        if (!seenIds.add(song.id)) continue;

        final normalized = normalizeSongTitle(song.title);
        if (normalized.isNotEmpty && !seenTitles.add(normalized)) continue;

        songs.add(song);
        if (songs.length >= max) return songs;
      }
    }
    return songs;
  }

  void _observeSongs(Iterable<Song> songs) {
    final learner = _channelLearner;
    if (learner == null) return;
    for (final song in songs) {
      learner.observe(song);
    }
  }

  bool _isUsableSong(Song song) {
    return song.duration > Duration.zero &&
        song.duration <= maxBrowseSongDuration;
  }

  bool _isAllowedTitle(Song song) {
    final title = song.title;
    if (compilationTitlePattern.hasMatch(title)) return false;
    if (radioBlockedTitlePattern.hasMatch(title)) return false;
    if (RegExp(r'#shorts|\bshorts?\b', caseSensitive: false).hasMatch(title)) {
      return false;
    }
    return true;
  }
}
