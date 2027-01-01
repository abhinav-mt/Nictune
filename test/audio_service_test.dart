import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:http_parser/http_parser.dart' show MediaType;
import 'package:just_audio/just_audio.dart' as just_audio;
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt;

import 'package:nictune/data/audio/audio_service.dart';
import 'package:nictune/data/audio/radio_autoplay.dart';
import 'package:nictune/data/youtube/visionos_client.dart';
import 'package:nictune/data/youtube/youtube_audio_source.dart';
import 'package:nictune/data/youtube/youtube_exceptions.dart';
import 'package:nictune/data/youtube/youtube_service.dart';
import 'package:nictune/data/youtube/ytmusic_radio_client.dart';
import 'package:nictune/domain/models/app_settings.dart';
import 'package:nictune/domain/models/content_language.dart';
import 'package:nictune/domain/models/song.dart';

import 'support/mp4_fixture.dart';

const _songA = Song(
  id: 'aaaaaaaaaaa',
  title: 'Song A',
  artist: 'Artist',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);

const _songB = Song(
  id: 'bbbbbbbbbbb',
  title: 'Song B',
  artist: 'Artist',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);

const _songC = Song(
  id: 'ccccccccccc',
  title: 'Song C',
  artist: 'Artist',
  thumbnailUrl: '',
  duration: Duration(minutes: 3),
);

String _clientName(yt.YoutubeApiClient client) {
  return client.payload['context']['client']['clientName'] as String;
}

String? _clientUserAgent(yt.YoutubeApiClient client) {
  return client.payload['context']?['client']?['userAgent'] as String?;
}

String? _header(http.Request request, String name) {
  for (final entry in request.headers.entries) {
    if (entry.key.toLowerCase() == name.toLowerCase()) return entry.value;
  }
  return null;
}

yt.AudioOnlyStreamInfo _streamInfo(String videoId, int totalBytes) {
  return yt.AudioOnlyStreamInfo(
    yt.VideoId(videoId),
    140,
    Uri.parse(
      'https://rr1.googlevideo.com/videoplayback'
      '?v=$videoId&ratebypass=yes&expire=1',
    ),
    yt.StreamContainer.parse('mp4'),
    yt.FileSize(totalBytes),
    yt.Bitrate(128000),
    'mp4a.40.2',
    'medium',
    const [],
    MediaType.parse('audio/mp4'),
    null,
  );
}

String _clientLabel(yt.YoutubeApiClient client) {
  if (identical(client, yt.YoutubeApiClient.ios)) return 'ios';
  if (identical(client, yt.YoutubeApiClient.androidVr)) return 'androidVr';
  if (identical(client, yt.YoutubeApiClient.androidMusic)) {
    return 'androidMusic';
  }
  if (identical(client, yt.YoutubeApiClient.mweb)) return 'mweb';
  if (identical(client, yt.YoutubeApiClient.safari)) return 'safari';
  if (identical(client, yt.YoutubeApiClient.tv)) return 'tv';
  if (identical(client, yt.YoutubeApiClient.android)) return 'android';
  return 'unknown';
}

class _FakePlayer extends just_audio.AudioPlayer {
  _FakePlayer()
    : super(
        handleInterruptions: false,
        handleAudioSessionActivation: false,
        androidApplyAudioAttributes: false,
      );

  final StreamController<just_audio.ProcessingState> _processing =
      StreamController<just_audio.ProcessingState>.broadcast();
  final StreamController<just_audio.PlayerException> _errors =
      StreamController<just_audio.PlayerException>.broadcast();
  final StreamController<Duration> _position =
      StreamController<Duration>.broadcast();
  final StreamController<Duration?> _duration =
      StreamController<Duration?>.broadcast();
  final StreamController<bool> _playing = StreamController<bool>.broadcast();

  final List<just_audio.AudioSource> sources = [];
  int stopCalls = 0;
  int playCalls = 0;

  /// Returns an error for a source load; used to simulate a failed load.
  Object? Function(YoutubeAudioSource source)? failSetSource;

  /// Runs while a source is still being handed to the player.
  Future<void> Function(YoutubeAudioSource source)? onSetSource;

  bool _playingValue = false;
  just_audio.ProcessingState _processingValue = just_audio.ProcessingState.idle;
  Duration? _durationValue;
  Duration _positionValue = Duration.zero;

  @override
  Stream<just_audio.ProcessingState> get processingStateStream =>
      _processing.stream;

  @override
  just_audio.ProcessingState get processingState => _processingValue;

  @override
  Stream<just_audio.PlayerException> get errorStream => _errors.stream;

  @override
  Stream<Duration> get positionStream => _position.stream;

  @override
  Stream<Duration?> get durationStream => _duration.stream;

  @override
  Stream<bool> get playingStream => _playing.stream;

  @override
  bool get playing => _playingValue;

  @override
  Duration? get duration => _durationValue;

  @override
  Duration get position => _positionValue;

  @override
  double get volume => 1.0;

  @override
  Future<Duration?> setAudioSource(
    just_audio.AudioSource audioSource, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    sources.add(audioSource);
    final source = audioSource as YoutubeAudioSource;
    final failure = failSetSource?.call(source);
    if (failure != null) throw failure;

    // behave like the player: ask the source for bytes, so the source's real
    // download/validation/header path runs.
    final response = await source.request(0, null);
    await response.stream.drain<void>();

    _durationValue = const Duration(minutes: 3);
    _duration.add(_durationValue);
    _positionValue = initialPosition ?? Duration.zero;
    _position.add(_positionValue);
    _processingValue = just_audio.ProcessingState.ready;
    _processing.add(_processingValue);

    final hook = onSetSource;
    if (hook != null) await hook(source);
    return _durationValue;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    _playingValue = false;
    _durationValue = null;
    if (!_playing.isClosed) _playing.add(false);
    _processingValue = just_audio.ProcessingState.idle;
    if (!_processing.isClosed) _processing.add(_processingValue);
  }

  @override
  Future<void> play() async {
    playCalls++;
    _playingValue = true;
    if (!_playing.isClosed) _playing.add(true);
  }

  @override
  Future<void> pause() async {
    _playingValue = false;
    if (!_playing.isClosed) _playing.add(false);
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    _positionValue = position ?? Duration.zero;
    if (!_position.isClosed) _position.add(_positionValue);
  }

  @override
  Future<void> setVolume(double volume) async {}

  void emitPosition(Duration position) {
    _positionValue = position;
    if (!_position.isClosed) _position.add(position);
  }

  void emitCompleted() {
    _processingValue = just_audio.ProcessingState.completed;
    if (!_processing.isClosed) _processing.add(_processingValue);
  }

  void emitError(just_audio.PlayerException error) {
    if (!_errors.isClosed) _errors.add(error);
  }

  @override
  Future<void> dispose() async {
    await _processing.close();
    await _errors.close();
    await _position.close();
    await _duration.close();
    await _playing.close();
  }
}

class _Harness {
  _Harness({
    http.BaseClient? googlevideoClient,
    Uint8List? mediaOverride,
    RadioPageFetcher? fetchRadioPage,
    ContentLanguageLoader? loadContentLanguage,
  }) {
    media = mediaOverride ?? mp4Fixture(64 * 1024);
    manifestHandler = (videoId, client) async =>
        yt.StreamManifest([_streamInfo(videoId, media.length)]);

    final googlevideo =
        googlevideoClient ??
        MockClient((request) async {
          httpRequests.add(request);
          final videoId = request.url.queryParameters['v'];
          if (failStreamVideos.contains(videoId)) {
            return http.Response('forbidden', 403, request: request);
          }
          return _serve(request);
        });
    httpClient = yt.YoutubeHttpClient(googlevideo);
    service = YoutubeService(
      httpClient: httpClient,
      manifestResolver: (videoId, client) {
        resolverCalls.add('$videoId:${_clientLabel(client)}');
        return manifestHandler(videoId, client);
      },
    );
    player = _FakePlayer();
    audio = AudioPlayerService(
      youtubeService: service,
      player: player,
      onPlaybackStarted: (song) async => started.add(song.id),
      fetchRadioPage: fetchRadioPage,
      loadContentLanguage:
          loadContentLanguage ?? () async => ContentLanguage.malayalam,
    );
  }

  late final Uint8List media;
  late final yt.YoutubeHttpClient httpClient;
  late final YoutubeService service;
  late final _FakePlayer player;
  late final AudioPlayerService audio;

  late Future<yt.StreamManifest> Function(String, yt.YoutubeApiClient)
  manifestHandler;

  final List<http.Request> httpRequests = [];
  final List<String> resolverCalls = [];
  final List<String> started = [];
  final Set<String> failStreamVideos = {};

  Future<http.Response> _serve(http.Request request) async {
    final range =
        request.url.queryParameters['range'] ??
        request.headers['range'] ??
        request.headers['Range'];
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

  Future<void> dispose() async {
    await audio.dispose();
    service.dispose();
  }
}

/// Serves googlevideo ranges while counting concurrent downloads and holding
/// one song's response body open after its first playback window.
class _ControlledGooglevideoClient extends http.BaseClient {
  _ControlledGooglevideoClient({required this.media, required this.stalledId});

  final Uint8List media;
  final String stalledId;
  int active = 0;
  int maxConcurrent = 0;
  bool stalledFirstSent = false;
  bool stalledCancelled = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final videoId = request.url.queryParameters['v'];
    final rawRange =
        request.url.queryParameters['range'] ??
        request.headers['range'] ??
        request.headers['Range'] ??
        '';
    final parts = rawRange.replaceFirst('bytes=', '').split('-');
    final start = int.parse(parts[0]);
    final end = int.parse(parts[1]);
    final bytes = media.sublist(start, end + 1);

    active++;
    if (active > maxConcurrent) maxConcurrent = active;
    var released = false;
    void release() {
      if (released) return;
      released = true;
      active--;
    }

    final controller = StreamController<List<int>>();
    controller.onCancel = () {
      if (videoId == stalledId) stalledCancelled = true;
      release();
    };
    controller.onListen = () {
      if (videoId == stalledId && bytes.length > 512 * 1024) {
        controller.add(bytes.sublist(0, 512 * 1024));
        stalledFirstSent = true;
      } else {
        controller.add(bytes);
        controller.close();
      }
    };
    controller.done.whenComplete(release);
    return http.StreamedResponse(
      controller.stream,
      206,
      contentLength: bytes.length,
      request: request,
      headers: {
        'content-type': 'audio/mp4',
        'content-range': 'bytes $start-$end/${media.length}',
        'accept-ranges': 'bytes',
      },
    );
  }
}

Future<void> _waitFor(
  bool Function() condition, {
  String reason = 'condition',
  Duration timeout = const Duration(seconds: 5),
}) async {
  final stopwatch = Stopwatch()..start();
  while (!condition()) {
    if (stopwatch.elapsed > timeout) {
      fail('Timed out waiting for $reason');
    }
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

List<String> _captureLogs() {
  final logs = <String>[];
  final original = debugPrint;
  debugPrint = (String? message, {int? wrapWidth}) {
    if (message != null) logs.add(message);
  };
  addTearDown(() => debugPrint = original);
  return logs;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(VisitorDataStore.invalidate);

  test(
    'auto-advance reuses prefetched info with its own client headers',
    () async {
      final logs = _captureLogs();
      final harness = _Harness();
      addTearDown(harness.dispose);
      VisitorDataStore.record('VISITOR-PREFETCH');
      addTearDown(VisitorDataStore.invalidate);

      // Song A resolves with iOS; song B only resolves with Android VR so the
      // prefetched result has a different client identity than A.
      harness.manifestHandler = (videoId, client) async {
        if (videoId == _songA.id &&
            identical(client, yt.YoutubeApiClient.androidVr)) {
          throw Exception('HTTP 403 forbidden');
        }
        if (videoId == _songB.id &&
            identical(client, yt.YoutubeApiClient.ios)) {
          throw Exception('HTTP 403 forbidden');
        }
        return yt.StreamManifest([_streamInfo(videoId, harness.media.length)]);
      };

      await harness.audio.playSong(_songA, context: [_songA, _songB]);
      await _waitFor(
        () => harness.started.contains(_songA.id),
        reason: 'song A started',
      );
      expect(harness.audio.currentSong?.id, _songA.id);
      expect(harness.player.sources, hasLength(1));
      final aRequest = harness.httpRequests.single;
      // The first request uses minimal standard headers (no visitor/client
      // identity headers) and the User-Agent matching the resolved client.
      expect(_header(aRequest, 'x-youtube-client-name'), isNull);
      expect(_header(aRequest, 'x-goog-visitor-id'), isNull);
      final iosUa = _clientUserAgent(yt.YoutubeApiClient.ios);
      if (iosUa != null && iosUa.trim().isNotEmpty) {
        expect(_header(aRequest, 'user-agent'), iosUa);
      }
      expect(aRequest.url.queryParameters['range'], isNotNull);

      // The next song is prefetched right after A starts, and again while it
      // is playing; each prefetch attempt is de-duplicated.
      harness.player.emitPosition(const Duration(seconds: 170));
      await _waitFor(
        () => harness.resolverCalls.any((c) => c.startsWith(_songB.id)),
        reason: 'prefetch resolve of B',
      );
      harness.player.emitPosition(const Duration(seconds: 171));
      harness.player.emitPosition(const Duration(seconds: 172));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        harness.resolverCalls.where((c) => c.startsWith(_songB.id)),
        hasLength(2),
        reason: 'B tries ios, then androidVr once each',
      );

      harness.player.emitCompleted();
      await _waitFor(
        () =>
            harness.audio.currentSong?.id == _songB.id &&
            harness.player.sources.length == 2,
        reason: 'auto-advance to B',
      );
      await _waitFor(
        () => harness.started.contains(_songB.id),
        reason: 'B playback started',
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // Exactly one advance; the prefetched result was reused (no new resolve
      // for B) and playback is on B.
      expect(harness.audio.currentSong?.id, _songB.id);
      expect(harness.audio.queueSnapshot.currentIndex, 1);
      expect(harness.player.sources, hasLength(2));
      expect(harness.started, [_songA.id, _songB.id]);
      expect(
        harness.resolverCalls.where((c) => c.startsWith(_songB.id)),
        hasLength(2),
      );

      // B was fetched with the client identity captured when B was resolved,
      // not with A's iOS identity.
      final bRequests = harness.httpRequests
          .where((r) => r.url.queryParameters['v'] == _songB.id)
          .toList();
      expect(bRequests, isNotEmpty);
      final androidName = _clientName(yt.YoutubeApiClient.androidVr);
      expect(androidName, isNot(_clientName(yt.YoutubeApiClient.ios)));
      final androidUa = _header(bRequests.first, 'user-agent');
      expect(androidUa, isNotNull);
      if (iosUa != null) expect(androidUa, isNot(iosUa));
      for (final request in bRequests) {
        // Minimal header modes never send visitor/client identity headers.
        expect(_header(request, 'x-youtube-client-name'), isNull);
        expect(_header(request, 'x-goog-visitor-id'), isNull);
        expect(_header(request, 'user-agent'), androidUa);
      }

      // The logs show prefetch and auto-advance going through the same resolve
      // entry point as a tap, with auto-advance hitting the prefetched cache.
      expect(
        logs.any(
          (l) => l.contains(
            '[Playback] resolve path=tap video=${_songA.id} result=ok '
            'client=ios',
          ),
        ),
        isTrue,
        reason: 'tap resolve log',
      );
      expect(
        logs.any(
          (l) => l.contains(
            '[Playback] resolve path=prefetch video=${_songB.id} result=ok '
            'client=androidVr',
          ),
        ),
        isTrue,
        reason: 'prefetch resolve log',
      );
      expect(
        logs.any(
          (l) => l.contains(
            '[Playback] resolve path=auto-advance video=${_songB.id} '
            'cache=hit',
          ),
        ),
        isTrue,
        reason: 'auto-advance used the prefetched cache',
      );
      expect(
        logs.any(
          (l) => l.contains(
            '[Playback] resolve path=auto-advance video=${_songB.id} '
            'result=ok client=androidVr',
          ),
        ),
        isTrue,
        reason: 'auto-advance resolve log',
      );
    },
  );

  test(
    'downloads are serialized: starting another song cancels the loading one',
    () async {
      final media = mp4Fixture(1024 * 1024);
      final client = _ControlledGooglevideoClient(
        media: media,
        stalledId: _songA.id,
      );
      final harness = _Harness(
        googlevideoClient: client,
        mediaOverride: media,
      );
      addTearDown(harness.dispose);

      // Song A downloads its first 512 KB window and then stalls mid-body.
      final playA = harness.audio.playSong(
        _songA,
        context: [_songA, _songB],
        index: 0,
      );
      await _waitFor(
        () => client.stalledFirstSent,
        reason: 'A received its first window',
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(harness.player.sources, hasLength(1));
      expect(client.active, 1);

      // Tapping B while A is still loading closes A and cancels its upstream
      // stream before B's download begins.
      await harness.audio.playSong(
        _songB,
        context: [_songA, _songB],
        index: 1,
      );
      await _waitFor(
        () => harness.started.contains(_songB.id),
        reason: 'B started',
      );
      await playA;

      expect(client.stalledCancelled, isTrue);
      expect(client.maxConcurrent, 1);
      expect(harness.started, isNot(contains(_songA.id)));
      expect(harness.started, contains(_songB.id));
    },
  );

  test('prefetches the next song as soon as the current one starts', () async {
    final logs = _captureLogs();
    final harness = _Harness();
    addTearDown(harness.dispose);

    await harness.audio.playSong(_songA, context: [_songA, _songB]);
    await _waitFor(() => harness.started.contains(_songA.id));

    await _waitFor(
      () => logs.any(
        (l) => l.contains(
          '[Playback] resolve path=prefetch video=${_songB.id} result=ok',
        ),
      ),
      reason: 'B prefetched on A start',
    );
    expect(
      harness.resolverCalls.where((c) => c.startsWith(_songB.id)),
      hasLength(1),
    );

    await harness.audio.next();
    await _waitFor(() => harness.started.contains(_songB.id));
    expect(harness.audio.currentSong?.id, _songB.id);
    expect(
      harness.resolverCalls.where((c) => c.startsWith(_songB.id)),
      hasLength(1),
      reason: 'next reuses the prefetched stream with one manifest request',
    );
    expect(
      logs.any(
        (l) => l.contains(
          '[Playback] resolve path=next video=${_songB.id} cache=hit',
        ),
      ),
      isTrue,
      reason: 'next started from the prefetched cache',
    );
  });

  test('a completed event triggers exactly one auto-advance', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);

    await harness.audio.playSong(_songA, context: [_songA, _songB, _songC]);
    await _waitFor(() => harness.started.contains(_songA.id));

    harness.player.onSetSource = (source) async {
      // A stale completed event arriving while B is loading must be ignored.
      if (source.tag == _songB.id) harness.player.emitCompleted();
    };
    harness.player.emitCompleted();
    // Duplicate completed event from the same song.
    harness.player.emitCompleted();

    await _waitFor(
      () =>
          harness.audio.currentSong?.id == _songB.id &&
          harness.player.sources.length == 2,
      reason: 'single advance to B',
    );
    await _waitFor(() => harness.started.contains(_songB.id));
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(harness.audio.currentSong?.id, _songB.id);
    expect(harness.audio.queueSnapshot.currentIndex, 1);
    expect(harness.player.sources, hasLength(2));
    expect(harness.started, [_songA.id, _songB.id]);
    expect(
      harness.resolverCalls.where((c) => c.startsWith(_songB.id)),
      hasLength(1),
    );
    // B's next song (C) is prefetched as soon as B's source is set; neither
    // B's earlier prefetch nor C's extra resolve changes the advance count.
    expect(
      harness.resolverCalls.where((c) => c.startsWith(_songC.id)),
      hasLength(1),
      reason: 'the next song is prefetched as soon as B starts',
    );
  });

  test('a cancelled request is not treated as an unavailable song', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    final notices = <String>[];
    final errors = <YoutubeServiceException>[];
    final noticeSub = harness.audio.noticeStream.listen(
      (notice) => notices.add(notice.message),
    );
    final errorSub = harness.audio.errorStream.listen(errors.add);
    addTearDown(noticeSub.cancel);
    addTearDown(errorSub.cancel);

    harness.player.failSetSource = (source) =>
        source.tag == _songA.id ? const AudioStreamCancelledException() : null;

    await harness.audio.playSong(_songA);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(harness.audio.consecutiveFailures, 0);
    expect(notices, isEmpty);
    expect(errors, isEmpty);

    // A late error from a source that was already cancelled must also be
    // ignored by recovery.
    harness.player.emitError(
      just_audio.PlayerException(-1, 'Audio source was stopped.', null),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(harness.audio.consecutiveFailures, 0);
    expect(notices, isEmpty);
  });

  test('the failure counter resets after the next song starts', () async {
    final harness = _Harness();
    addTearDown(harness.dispose);
    final notices = <String>[];
    final noticeSub = harness.audio.noticeStream.listen(
      (notice) => notices.add(notice.message),
    );
    addTearDown(noticeSub.cancel);

    // Song A fails to load every attempt; B succeeds.
    harness.player.failSetSource = (source) =>
        source.tag == _songA.id ? const NoNetworkException() : null;

    await harness.audio.playSong(_songA, context: [_songA, _songB]);
    await _waitFor(
      () =>
          harness.audio.currentSong?.id == _songB.id &&
          harness.started.contains(_songB.id),
      reason: 'B started after A was skipped',
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(notices, ['Song unavailable, skipping']);
    expect(harness.audio.consecutiveFailures, 0);
    expect(harness.audio.queueSnapshot.queue.map((s) => s.id), [_songB.id]);
    expect(harness.started, [_songB.id]);
    expect(
      harness.resolverCalls.where((c) => c.startsWith(_songA.id)).length,
      2,
    );
  });

  test(
    'restored queue stays idle until play, then emits loading and plays',
    () async {
      final harness = _Harness();
      addTearDown(harness.dispose);

      final states = <AudioProcessingState>[];
      final sub = harness.audio.processingStateStream.listen(states.add);
      addTearDown(sub.cancel);
      await Future<void>.delayed(Duration.zero);
      expect(states.last, AudioProcessingState.idle);

      await harness.audio.restoreQueue(
        const [_songA, _songB],
        currentIndex: 0,
        shuffle: false,
        repeatMode: RepeatMode.off,
        position: const Duration(seconds: 42),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(harness.audio.currentSong?.id, _songA.id);
      expect(states.last, AudioProcessingState.idle);
      expect(harness.resolverCalls, isEmpty);
      expect(harness.started, isEmpty);
      expect(harness.player.sources, isEmpty);
      expect(harness.player.playCalls, 0);

      final resumeFuture = harness.audio.resume();
      await _waitFor(
        () => states.contains(AudioProcessingState.loading),
        reason: 'loading emitted on resume of a restored queue',
      );
      await resumeFuture;
      await _waitFor(
        () => harness.started.contains(_songA.id),
        reason: 'restored song starts playing',
      );

      expect(states.last, AudioProcessingState.ready);
      expect(harness.player.sources, hasLength(1));
      expect(harness.player.playCalls, 1);
      expect(harness.player.position, const Duration(seconds: 42));
    },
    timeout: const Timeout(Duration(seconds: 15)),
  );

  test(
    'clear queue immediately refills from the current song as the new seed',
    () async {
      final seeds = <String>[];
      final harness = _Harness(
        fetchRadioPage: (seed, {continuation}) async {
          seeds.add(seed.id);
          final prefix = seeds.length == 1 ? 'a' : 'b';
          return RadioPage(
            songs: List.generate(
              12,
              (i) => Song(
                id: '$prefix${i.toString().padLeft(10, '0')}',
                title: 'Malayalam Radio $i',
                artist: 'Artist $i',
                thumbnailUrl: '',
                duration: const Duration(minutes: 3),
              ),
            ),
          );
        },
      );
      addTearDown(harness.dispose);
      final preparing = <bool>[];
      final preparingSub = harness.audio.preparingStream.listen(
        preparing.add,
      );
      addTearDown(preparingSub.cancel);

      await harness.audio.playSong(_songA, autoplayRelated: true);
      await _waitFor(() => harness.started.contains(_songA.id));
      await _waitFor(
        () => harness.audio.queueSnapshot.queue.length > 1,
        reason: 'initial autoplay refill',
      );
      expect(seeds.first, _songA.id);

      final nextSong = harness.audio.queueSnapshot.queue[1];
      await harness.audio.jumpTo(1);
      await _waitFor(
        () => harness.started.contains(nextSong.id),
        reason: 'jump to first autoplay song',
      );

      await harness.audio.clearUpcoming();
      await _waitFor(
        () =>
            harness.audio.queueSnapshot.currentSong?.id == nextSong.id &&
            harness.audio.queueSnapshot.queue.length > 2,
        reason: 'clear queue refills after the current song',
      );

      expect(seeds.last, nextSong.id);
      expect(preparing, contains(true));
      expect(harness.audio.queueSnapshot.queue[2].id, startsWith('b'));
    },
    timeout: const Timeout(Duration(seconds: 15)),
  );

  test(
    'a prefetch failure neither skips nor is cached; the song resolves on start',
    () async {
      final logs = _captureLogs();
      final harness = _Harness();
      addTearDown(harness.dispose);
      final notices = <String>[];
      final noticeSub = harness.audio.noticeStream.listen(
        (notice) => notices.add(notice.message),
      );
      addTearDown(noticeSub.cancel);

      var failB = true;
      harness.manifestHandler = (videoId, client) async {
        if (videoId == _songB.id && failB) {
          throw Exception('HTTP 403 forbidden');
        }
        return yt.StreamManifest([_streamInfo(videoId, harness.media.length)]);
      };

      await harness.audio.playSong(_songA, context: [_songA, _songB]);
      await _waitFor(() => harness.started.contains(_songA.id));

      // Prefetch starts as soon as A starts, so its failure is observed well
      // before A ends; later position updates do not retry it.
      await _waitFor(
        () => logs.any(
          (l) => l.contains('[Playback] prefetch failed video=${_songB.id}'),
        ),
        reason: 'prefetch failure logged',
      );
      harness.player.emitPosition(const Duration(seconds: 170));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        logs
            .where(
              (l) =>
                  l.contains('[Playback] prefetch failed video=${_songB.id}'),
            )
            .length,
        1,
      );

      // Nothing was skipped and A is still playing.
      expect(harness.audio.currentSong?.id, _songA.id);
      expect(harness.audio.queueSnapshot.currentIndex, 0);
      expect(notices, isEmpty);

      // Browser-like failure is transient: song B resolves when it starts.
      failB = false;
      harness.player.emitCompleted();
      await _waitFor(
        () =>
            harness.audio.currentSong?.id == _songB.id &&
            harness.started.contains(_songB.id),
        reason: 'B resolves and starts after prefetch failed',
      );

      expect(notices, isEmpty);
      expect(harness.audio.consecutiveFailures, 0);
      expect(
        logs.any(
          (l) => l.contains(
            '[Playback] resolve path=auto-advance video=${_songB.id} '
            'cache=miss',
          ),
        ),
        isTrue,
        reason: 'failed prefetch was not cached',
      );
      expect(
        logs.any(
          (l) => l.contains(
            '[Playback] resolve path=auto-advance video=${_songB.id} result=ok',
          ),
        ),
        isTrue,
      );
    },
    timeout: const Timeout(Duration(seconds: 15)),
  );
}
