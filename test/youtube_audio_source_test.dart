import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:http_parser/http_parser.dart' show MediaType;
import 'package:just_audio/just_audio.dart' as just_audio;
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt;

import 'package:nictune/data/youtube/youtube_audio_source.dart';
import 'package:nictune/data/youtube/youtube_exceptions.dart';
import 'package:nictune/data/youtube/youtube_service.dart';

import 'support/mp4_fixture.dart';

/// Deterministic media bytes so every requested range can be compared exactly.
final Uint8List _media = mp4Fixture(4 * 1024 * 1024);

yt.AudioOnlyStreamInfo _streamInfo({
  required String videoId,
  required String url,
  required int totalBytes,
}) {
  return yt.AudioOnlyStreamInfo(
    yt.VideoId(videoId),
    140,
    Uri.parse(url),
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

class _OpenCall {
  _OpenCall(
    this.url,
    this.start,
    this.endExclusive,
    this.userAgent,
    this.headers,
    this.visitorData,
  );

  final String url;
  final int start;
  final int endExclusive;
  final String? userAgent;
  final Map<String, String>? headers;
  final String? visitorData;
}

class _FakeAudioProvider implements AudioStreamProvider {
  _FakeAudioProvider({required this.clientLabel});

  final String clientLabel;
  final List<_OpenCall> calls = [];
  final List<String> avoidClients = [];

  int resolveCalls = 0;
  int _generation = 1;

  /// Returns true when a request for [url] starting at [start] must fail.
  bool Function(String url, int start)? rejectRange;

  /// Splits each response body into chunks of this size.
  int? chunkSize;

  /// Returns at most this many bytes per upstream request, like a throttled
  /// YouTube response that ends before the requested window.
  int? maxBytesPerCall;

  /// Yields some bytes and then a temporary error once.
  bool failMidStreamOnce = false;

  /// When set, the response stream does not produce bytes until completed.
  Completer<void>? streamGate;

  /// Video id returned by the alternate-upload lookup, if any.
  String? alternateVideoId;

  /// Distinct alternate uploads returned in order by [alternate].
  List<String> alternateVideoIds = [];

  int alternateCalls = 0;
  int refreshVisitorCalls = 0;
  int packageCalls = 0;

  /// Mimics the package's own downloader being unavailable.
  bool packageUnavailable = false;

  /// Bytes the package downloader yields; null means use [_media].
  List<int>? packageBytes;

  /// Mimics every client refusing to resolve, forcing the alternate path.
  bool failResolve = false;

  /// Fresh resolutions that still carry a non-pinned IP family, one per call.
  int mismatchedResolvesRemaining = 0;

  ResolvedAudioStream initial(String videoId) {
    return ResolvedAudioStream(
      videoId: videoId,
      streamInfo: _streamInfo(
        videoId: videoId,
        url: 'https://media.example/v$_generation',
        totalBytes: _media.length,
      ),
      clientLabel: clientLabel,
      userAgent: 'ios-ua',
      resolvedAt: DateTime.now(),
    );
  }

  @override
  Future<ResolvedAudioStream> resolvePlaybackAudio(
    String videoId, {
    bool forceRefresh = false,
    String? preferredClient,
    String? avoidClient,
  }) async {
    resolveCalls++;
    avoidClients.add(avoidClient ?? '<none>');
    if (failResolve) {
      throw const StreamResolveException('all clients refused');
    }
    _generation++;
    final mismatch = mismatchedResolvesRemaining > 0;
    if (mismatch) mismatchedResolvesRemaining--;
    return ResolvedAudioStream(
      videoId: videoId,
      streamInfo: _streamInfo(
        videoId: videoId,
        url: mismatch
            ? 'https://media.example/v$_generation?ip=2001%3Adb8%3A%3A1'
            : 'https://media.example/v$_generation',
        totalBytes: _media.length,
      ),
      clientLabel: 'client-$_generation',
      userAgent: 'refreshed-ua',
      resolvedAt: DateTime.now(),
    );
  }

  Future<ResolvedAudioStream?> alternate() async {
    final index = alternateCalls++;
    String? id;
    String url;
    if (alternateVideoIds.isNotEmpty) {
      if (index >= alternateVideoIds.length) return null;
      id = alternateVideoIds[index];
      url = 'https://media.example/alt-$id';
    } else {
      if (index > 0 || alternateVideoId == null) return null;
      id = alternateVideoId!;
      url = 'https://media.example/alternate';
    }
    return ResolvedAudioStream(
      videoId: id,
      streamInfo: _streamInfo(
        videoId: id,
        url: url,
        totalBytes: _media.length,
      ),
      clientLabel: 'alternate-client',
      userAgent: 'alternate-ua',
      resolvedAt: DateTime.now(),
    );
  }

  @override
  Future<OpenedAudioStream> openAudioStream(
    yt.StreamInfo streamInfo, {
    required int start,
    int? end,
    String? clientLabel,
    DateTime? resolvedAt,
    String? userAgent,
    Map<String, String>? headers,
    String? visitorData,
  }) async {
    final endExclusive = end ?? _media.length;
    final url = streamInfo.url.toString();
    calls.add(
      _OpenCall(url, start, endExclusive, userAgent, headers, visitorData),
    );

    if (rejectRange?.call(url, start) ?? false) {
      throw const AudioStreamRequestException(403);
    }

    final stop = maxBytesPerCall == null
        ? endExclusive
        : math.min(endExclusive, start + maxBytesPerCall!);
    final bytes = Uint8List.fromList(_media.sublist(start, stop));

    Stream<List<int>> stream;
    if (streamGate != null) {
      final gate = streamGate!;
      final controller = StreamController<List<int>>();
      gate.future.then((_) {
        if (controller.isClosed) return;
        controller.add(bytes);
        controller.close();
      });
      stream = controller.stream;
    } else if (failMidStreamOnce) {
      failMidStreamOnce = false;
      final split = math.min(1000, bytes.length);
      final controller = StreamController<List<int>>();
      controller.add(bytes.sublist(0, split));
      controller.addError(const AudioStreamRequestException(500));
      controller.close();
      stream = controller.stream;
    } else if (chunkSize != null) {
      final chunks = <Uint8List>[];
      for (var i = 0; i < bytes.length; i += chunkSize!) {
        chunks.add(bytes.sublist(i, math.min(i + chunkSize!, bytes.length)));
      }
      stream = Stream<List<int>>.fromIterable(chunks);
    } else {
      stream = Stream<List<int>>.value(bytes);
    }

    return OpenedAudioStream(
      stream: stream,
      statusCode: 206,
      contentLength: bytes.length,
      offset: start,
      totalBytes: _media.length,
      contentType: 'audio/mp4',
    );
  }

  @override
  void noteRangeFailure(String clientLabel, {required bool afterFirstChunk}) {}

  @override
  void noteRangeSuccess(String clientLabel, {required bool afterFirstChunk}) {}

  @override
  Future<void> refreshVisitorData() async {
    refreshVisitorCalls++;
  }

  @override
  Stream<List<int>>? openPackageDownloadStream(ResolvedAudioStream resolved) {
    packageCalls++;
    if (packageUnavailable) return null;
    final bytes = packageBytes ?? _media;
    return Stream<List<int>>.value(bytes);
  }
}

Future<Uint8List> _read(just_audio.StreamAudioResponse response) async {
  final builder = BytesBuilder(copy: false);
  await for (final chunk in response.stream) {
    builder.add(chunk);
  }
  return builder.takeBytes();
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
  test(
    'serves several player ranges from one large upstream request',
    () async {
      final provider = _FakeAudioProvider(clientLabel: 'ios');
      final source = YoutubeAudioSource(
        provider: provider,
        resolved: provider.initial('abcdefghijk'),
      );

      final first = await source.request(0, 256 * 1024);
      expect(await _read(first), _media.sublist(0, 256 * 1024));

      final middle = await source.request(1024 * 1024, 1280 * 1024);
      expect(await _read(middle), _media.sublist(1024 * 1024, 1280 * 1024));

      final end = await source.request(
        _media.length - 128 * 1024,
        _media.length,
      );
      expect(
        await _read(end),
        _media.sublist(_media.length - 128 * 1024, _media.length),
      );

      expect(provider.resolveCalls, 0);
      expect(provider.calls, hasLength(1));
      expect(provider.calls.single.start, 0);
      expect(provider.calls.single.endExclusive, _media.length);
      expect(provider.calls.single.userAgent, 'ios-ua');
      expect(provider.calls.single.url, 'https://media.example/v1');
    },
  );

  test('keeps byte order when the body arrives in many small chunks', () async {
    final provider = _FakeAudioProvider(clientLabel: 'ios')..chunkSize = 4096;
    final source = YoutubeAudioSource(
      provider: provider,
      resolved: provider.initial('abcdefghijk'),
    );

    final response = await source.request(0, _media.length);

    expect(await _read(response), _media);
    expect(provider.calls, hasLength(1));
  });

  test('resumes a short upstream body from the exact next byte', () async {
    final provider = _FakeAudioProvider(clientLabel: 'ios')
      ..maxBytesPerCall = 300000;
    final source = YoutubeAudioSource(
      provider: provider,
      resolved: provider.initial('abcdefghijk'),
    );

    final response = await source.request(0, 128 * 1024);

    expect(await _read(response), _media.sublist(0, 128 * 1024));
    expect(provider.calls.length, greaterThan(1));
    final starts = provider.calls.map((call) => call.start).toList();
    for (var i = 1; i < starts.length; i++) {
      expect(starts[i], greaterThan(starts[i - 1]));
    }
  });

  test(
    'resumes after a temporary mid-stream error without duplicating bytes',
    () async {
      final provider = _FakeAudioProvider(clientLabel: 'ios')
        ..failMidStreamOnce = true;
      final source = YoutubeAudioSource(
        provider: provider,
        resolved: provider.initial('abcdefghijk'),
      );

      final response = await source.request(0, 128 * 1024);

      expect(await _read(response), _media.sublist(0, 128 * 1024));
      expect(provider.calls, hasLength(2));
    },
  );

  test('a 403 re-resolves with a different client and retries once', () async {
    final provider = _FakeAudioProvider(clientLabel: 'ios');
    provider.rejectRange = (url, start) => url.endsWith('/v1');
    final source = YoutubeAudioSource(
      provider: provider,
      resolved: provider.initial('abcdefghijk'),
      recoveryDelay: () => Duration.zero,
    );

    final first = await source.request(0, 512 * 1024);
    expect(await _read(first), _media.sublist(0, 512 * 1024));

    expect(provider.resolveCalls, 1);
    expect(provider.avoidClients, ['ios']);
    expect(provider.refreshVisitorCalls, 1);
    expect(provider.calls.map((call) => call.url), [
      'https://media.example/v1',
      'https://media.example/v2',
    ]);
    expect(provider.calls.last.start, 0);
    expect(provider.calls.last.endExclusive, _media.length);
  });

  test(
    'first-chunk 403 never retries the same URL and stops after 3 recoveries',
    () async {
      final provider = _FakeAudioProvider(clientLabel: 'ios');
      provider.rejectRange = (url, start) => true;
      provider.packageUnavailable = true;
      final source = YoutubeAudioSource(
        provider: provider,
        resolved: provider.initial('abcdefghijk'),
        recoveryDelay: () => Duration.zero,
      );

      await expectLater(
        source.request(0, 1024),
        throwsA(isA<AudioStreamRequestException>()),
      );

      final urls = provider.calls.map((call) => call.url).toList();
      expect(urls.toSet(), hasLength(urls.length), reason: 'no URL reused');
      expect(
        urls,
        containsAll([
          'https://media.example/v1',
          'https://media.example/v2',
          'https://media.example/v3',
          'https://media.example/v4',
        ]),
      );
      expect(provider.resolveCalls, 3);
      expect(provider.refreshVisitorCalls, 3);
      expect(provider.calls.every((call) => call.start == 0), isTrue);
      expect(provider.alternateCalls, 0);
      expect(provider.packageCalls, 1);
    },
  );

  test('alternate-upload fallback runs after the client recoveries fail', () async {
    final provider = _FakeAudioProvider(clientLabel: 'ios');
    provider.rejectRange = (url, start) => url.contains('/v');
    provider.alternateVideoIds = ['altonevideo', 'alttwovideo'];
    final source = YoutubeAudioSource(
      provider: provider,
      resolved: provider.initial('abcdefghijk'),
      resolveAlternate: provider.alternate,
      recoveryDelay: () => Duration.zero,
    );

    final response = await source.request(0, 1024);
    expect(await _read(response), _media.sublist(0, 1024));

    expect(provider.resolveCalls, 3);
    expect(provider.refreshVisitorCalls, 3);
    expect(provider.alternateCalls, 1);
    expect(provider.packageCalls, 0);
    expect(provider.calls.map((call) => call.url), [
      'https://media.example/v1',
      'https://media.example/v2',
      'https://media.example/v3',
      'https://media.example/v4',
      'https://media.example/alt-altonevideo',
    ]);
  });

  test('tries up to two different alternate uploads', () async {
    final provider = _FakeAudioProvider(clientLabel: 'ios');
    provider.rejectRange = (url, start) =>
        url.contains('/v') || url.contains('/alt-altonevideo');
    provider.alternateVideoIds = ['altonevideo', 'alttwovideo', 'altthreevid'];
    final source = YoutubeAudioSource(
      provider: provider,
      resolved: provider.initial('abcdefghijk'),
      resolveAlternate: provider.alternate,
      recoveryDelay: () => Duration.zero,
    );

    final response = await source.request(0, 1024);
    expect(await _read(response), _media.sublist(0, 1024));

    expect(provider.alternateCalls, 2);
    expect(provider.calls.last.url, 'https://media.example/alt-alttwovideo');
  });

  test(
    'uses the package downloader as the last resort after alternates fail',
    () async {
      final logs = _captureLogs();
      final provider = _FakeAudioProvider(clientLabel: 'ios');
      provider.rejectRange = (url, start) => true;
      provider.alternateVideoIds = ['altonevideo', 'alttwovideo'];
      final source = YoutubeAudioSource(
        provider: provider,
        resolved: provider.initial('abcdefghijk'),
        resolveAlternate: provider.alternate,
        recoveryDelay: () => Duration.zero,
      );

      final response = await source.request(0, 1024);
      expect(await _read(response), _media.sublist(0, 1024));

      expect(provider.alternateCalls, 2);
      expect(provider.packageCalls, 1);
      expect(
        logs.any(
          (line) =>
              line.contains('[StreamProbe] alttwovideo ') &&
              line.contains('use-package-downloader=true'),
        ),
        isTrue,
      );
    },
  );

  test('fails the request cleanly before writing a response', () async {
    final provider = _FakeAudioProvider(clientLabel: 'ios');
    provider.rejectRange = (url, start) => true;
    provider.packageUnavailable = true;
    final source = YoutubeAudioSource(
      provider: provider,
      resolved: provider.initial('abcdefghijk'),
      recoveryDelay: () => Duration.zero,
    );

    // The throw must happen inside request(), before just_audio's proxy sets
    // a content length. That is what turns the old "No content even though
    // contentLength was specified" crash into a clean error status.
    await expectLater(
      source.request(0, 1024),
      throwsA(isA<AudioStreamRequestException>()),
    );

    expect(provider.resolveCalls, 3);
    expect(provider.calls, hasLength(4));
    expect(provider.packageCalls, 1);
  });

  test(
    'concurrent range requests share one download and one recovery',
    () async {
      final provider = _FakeAudioProvider(clientLabel: 'ios');
      provider.rejectRange = (url, start) => url.endsWith('/v1');
      final source = YoutubeAudioSource(
        provider: provider,
        resolved: provider.initial('abcdefghijk'),
        recoveryDelay: () => Duration.zero,
      );

      final responses = await Future.wait([
        source.request(1024 * 1024, 1280 * 1024),
        source.request(2048 * 1024, 2304 * 1024),
      ]);
      final bytes = await Future.wait(responses.map(_read));

      expect(bytes[0], _media.sublist(1024 * 1024, 1280 * 1024));
      expect(bytes[1], _media.sublist(2048 * 1024, 2304 * 1024));
      expect(provider.resolveCalls, 1);
      expect(provider.calls, hasLength(2));
    },
  );

  test(
    'falls back to an alternate upload when no other client works',
    () async {
      final provider = _FakeAudioProvider(clientLabel: 'ios');
      provider.rejectRange = (url, start) => url.endsWith('/v1');
      provider.alternateVideoId = 'zzzzzzzzzzz';
      provider.failResolve = true;
      final source = YoutubeAudioSource(
        provider: provider,
        resolved: provider.initial('abcdefghijk'),
        resolveAlternate: provider.alternate,
        recoveryDelay: () => Duration.zero,
      );

      final response = await source.request(0, 1024);
      expect(await _read(response), _media.sublist(0, 1024));

      expect(provider.resolveCalls, 1);
      expect(provider.calls.map((call) => call.url), [
        'https://media.example/v1',
        'https://media.example/alternate',
      ]);
    },
  );

  test('a URL whose ip= family does not match triggers a re-resolve', () async {
    final logs = _captureLogs();
    final provider = _FakeAudioProvider(clientLabel: 'ios');
    final resolved = ResolvedAudioStream(
      videoId: 'abcdefghijk',
      streamInfo: _streamInfo(
        videoId: 'abcdefghijk',
        url:
            'https://rr1.googlevideo.com/videoplayback'
            '?ip=2001%3Adb8%3A%3A1&expire=1',
        totalBytes: _media.length,
      ),
      clientLabel: 'ios',
      userAgent: 'ios-ua',
      resolvedAt: DateTime.now(),
    );
    final source = YoutubeAudioSource(
      provider: provider,
      resolved: resolved,
      recoveryDelay: () => Duration.zero,
    );

    final response = await source.request(0, 1024);
    expect(await _read(response), _media.sublist(0, 1024));

    expect(provider.resolveCalls, 1);
    expect(provider.calls.map((call) => call.url), [
      'https://media.example/v2',
    ]);
    expect(provider.refreshVisitorCalls, 1);
    expect(
      logs.any((line) => line.contains('MISMATCH') && line.contains('ipv6')),
      isTrue,
    );
  });

  test(
    're-resolve rejects fresh URLs that still mismatch the pinned IP family',
    () async {
      final logs = _captureLogs();
      final provider = _FakeAudioProvider(clientLabel: 'ios')
        ..mismatchedResolvesRemaining = 1;
      final resolved = ResolvedAudioStream(
        videoId: 'abcdefghijk',
        streamInfo: _streamInfo(
          videoId: 'abcdefghijk',
          url:
              'https://rr1.googlevideo.com/videoplayback'
              '?ip=2001%3Adb8%3A%3A1&expire=1',
          totalBytes: _media.length,
        ),
        clientLabel: 'ios',
        userAgent: 'ios-ua',
        resolvedAt: DateTime.now(),
      );
      final source = YoutubeAudioSource(
        provider: provider,
        resolved: resolved,
        recoveryDelay: () => Duration.zero,
      );

      final response = await source.request(0, 1024);
      expect(await _read(response), _media.sublist(0, 1024));

      expect(provider.resolveCalls, 2);
      expect(provider.refreshVisitorCalls, 2);
      // The still-mismatched fresh URL was never requested.
      expect(provider.calls.map((call) => call.url), [
        'https://media.example/v3',
      ]);
      expect(
        logs.any((line) => line.contains('reason=ip-family-mismatch')),
        isTrue,
      );
    },
  );

  test(
    'uses exactly the headers, visitor id and user agent of the resolved result',
    () async {
      final provider = _FakeAudioProvider(clientLabel: 'ignored');
      final base = provider.initial('abcdefghijk');
      final resolved = ResolvedAudioStream(
        videoId: 'abcdefghijk',
        streamInfo: base.streamInfo,
        clientLabel: 'visionos',
        userAgent: 'visionos-ua',
        headers: const {
          'X-YouTube-Client-Name': '101',
          'X-YouTube-Client-Version': '1.02',
          'X-Goog-Visitor-Id': 'VISITOR-1',
        },
        visitorData: 'VISITOR-1',
        resolvedAt: DateTime.now(),
      );
      final source = YoutubeAudioSource(provider: provider, resolved: resolved);

      final response = await source.request(0, 1024);
      expect(await _read(response), _media.sublist(0, 1024));

      expect(provider.calls, isNotEmpty);
      for (final call in provider.calls) {
        expect(call.userAgent, 'visionos-ua');
        expect(call.headers, resolved.headers);
        expect(call.visitorData, 'VISITOR-1');
      }
    },
  );

  test(
    'replacing a source makes its pending request a cancellation, not a failure',
    () async {
      final gate = Completer<void>();
      final provider = _FakeAudioProvider(clientLabel: 'ios')
        ..streamGate = gate;
      final source = YoutubeAudioSource(
        provider: provider,
        resolved: provider.initial('abcdefghijk'),
      );

      final pending = source.request(0, 1024);
      while (provider.calls.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(source.isDownloadComplete, isFalse);

      // Simulate the audio service replacing the old source while its request
      // is still reading the upstream stream.
      source.reportSession('replaced');
      gate.complete();

      await expectLater(pending, throwsA(isA<AudioStreamCancelledException>()));
      expect(provider.resolveCalls, 0);
      expect(provider.calls, hasLength(1));
    },
  );

  test(
    'isDownloadComplete turns true once the whole song is buffered',
    () async {
      final gate = Completer<void>();
      final provider = _FakeAudioProvider(clientLabel: 'ios')
        ..streamGate = gate;
      final source = YoutubeAudioSource(
        provider: provider,
        resolved: provider.initial('abcdefghijk'),
      );

      final pending = source.request(0, 1024);
      while (provider.calls.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(source.isDownloadComplete, isFalse);

      gate.complete();
      final response = await pending;
      expect(await _read(response), _media.sublist(0, 1024));
      expect(source.isDownloadComplete, isTrue);
    },
  );
}
