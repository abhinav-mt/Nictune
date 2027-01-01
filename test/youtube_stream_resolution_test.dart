import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http_parser/http_parser.dart' show MediaType;
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt;

import 'package:nictune/data/audio/audio_service.dart';
import 'package:nictune/data/youtube/visionos_client.dart';
import 'package:nictune/data/youtube/youtube_exceptions.dart';
import 'package:nictune/data/youtube/youtube_service.dart';

/// Builds an audio-only stream for a fake manifest.
///
/// `ratebypass=yes` marks the stream as unthrottled, matching what the
/// resolver prefers.
yt.AudioOnlyStreamInfo _audio({
  int tag = 140,
  int bitrate = 128000,
  String container = 'mp4',
  String audioCodec = 'mp4a.40.2',
  bool throttled = false,
  String videoId = 'abcdefghijk',
}) {
  return yt.AudioOnlyStreamInfo(
    yt.VideoId(videoId),
    tag,
    Uri.parse(
      'https://rr1.googlevideo.com/videoplayback'
      '?ratebypass=${throttled ? 'no' : 'yes'}',
    ),
    yt.StreamContainer.parse(container),
    yt.FileSize(1024 * 1024),
    yt.Bitrate(bitrate),
    audioCodec,
    'medium',
    const [],
    MediaType.parse(container == 'mp4' ? 'audio/mp4' : 'audio/webm'),
    null,
  );
}

String _clientLabel(yt.YoutubeApiClient client) {
  if (identical(client, yt.YoutubeApiClient.androidVr)) return 'androidVr';
  if (identical(client, yt.YoutubeApiClient.ios)) return 'ios';
  if (identical(client, yt.YoutubeApiClient.androidMusic)) {
    return 'androidMusic';
  }
  if (identical(client, yt.YoutubeApiClient.mweb)) return 'mweb';
  if (identical(client, yt.YoutubeApiClient.safari)) return 'safari';
  if (identical(client, yt.YoutubeApiClient.tv)) return 'tv';
  if (identical(client, yt.YoutubeApiClient.android)) return 'android';
  return 'unknown';
}

class _FakeManifestResolver {
  _FakeManifestResolver(this.handler);

  final Future<yt.StreamManifest> Function(
    String videoId,
    yt.YoutubeApiClient client,
  )
  handler;

  final List<String> calls = [];

  Future<yt.StreamManifest> resolve(
    String videoId,
    yt.YoutubeApiClient client,
  ) {
    calls.add(_clientLabel(client));
    return handler(videoId, client);
  }
}

void main() {
  test('stops at the first client that returns playable audio', () async {
    final resolver = _FakeManifestResolver((videoId, client) async {
      if (identical(client, yt.YoutubeApiClient.androidVr)) {
        return yt.StreamManifest([_audio(tag: 140)]);
      }
      throw StateError('unexpected client ${_clientLabel(client)}');
    });
    final service = YoutubeService(manifestResolver: resolver.resolve);
    addTearDown(service.dispose);

    final stream = await service.resolvePlaybackStream('video');

    expect(stream.tag, 140);
    expect(resolver.calls, ['androidVr']);
  });

  test('a failing client does not break the client chain', () async {
    final resolver = _FakeManifestResolver((videoId, client) async {
      if (identical(client, yt.YoutubeApiClient.androidVr)) {
        throw Exception('HTTP 403 forbidden');
      }
      if (identical(client, yt.YoutubeApiClient.ios)) {
        return yt.StreamManifest([
          _audio(tag: 251, container: 'webm', audioCodec: 'opus'),
        ]);
      }
      throw StateError('unexpected client ${_clientLabel(client)}');
    });
    final service = YoutubeService(manifestResolver: resolver.resolve);
    addTearDown(service.dispose);

    final stream = await service.resolvePlaybackStream('video');

    expect(stream.tag, 251);
    expect(resolver.calls, ['androidVr', 'ios']);
  });

  test('prefers m4a/AAC audio over other containers', () async {
    final resolver = _FakeManifestResolver((videoId, client) async {
      return yt.StreamManifest([
        _audio(
          tag: 251,
          container: 'webm',
          audioCodec: 'opus',
          bitrate: 160000,
        ),
        _audio(
          tag: 140,
          container: 'mp4',
          audioCodec: 'mp4a.40.2',
          bitrate: 128000,
        ),
      ]);
    });
    final service = YoutubeService(manifestResolver: resolver.resolve);
    addTearDown(service.dispose);

    final stream = await service.resolvePlaybackStream('video');

    expect(stream.tag, 140);
  });

  test('concurrent resolves share a single in-flight request', () async {
    final completer = Completer<yt.StreamManifest>();
    var calls = 0;
    final service = YoutubeService(
      manifestResolver: (videoId, client) {
        calls++;
        return completer.future;
      },
    );
    addTearDown(service.dispose);

    final first = service.resolvePlaybackStream('same');
    final second = service.resolvePlaybackStream('same');

    expect(calls, 1);

    completer.complete(yt.StreamManifest([_audio(tag: 140)]));
    final results = await Future.wait([first, second]);

    expect(results.map((stream) => stream.tag), everyElement(140));
    expect(calls, 1);
  });

  test('retries the whole chain once before failing', () async {
    var calls = 0;
    final service = YoutubeService(
      manifestResolver: (videoId, client) async {
        calls++;
        throw Exception('HTTP 403 forbidden');
      },
    );
    addTearDown(service.dispose);

    await expectLater(
      service.resolvePlaybackStream('blocked'),
      throwsA(isA<StreamResolveException>()),
    );

    // Seven clients, tried twice.
    expect(calls, 14);
  });

  test('tries the last working client first on the next resolve', () async {
    final resolver = _FakeManifestResolver((videoId, client) async {
      if (identical(client, yt.YoutubeApiClient.androidVr)) {
        throw Exception('HTTP 403 forbidden');
      }
      if (identical(client, yt.YoutubeApiClient.ios)) {
        return yt.StreamManifest([_audio(tag: 140)]);
      }
      throw StateError('unexpected client ${_clientLabel(client)}');
    });
    final service = YoutubeService(manifestResolver: resolver.resolve);
    addTearDown(service.dispose);

    await service.resolvePlaybackStream('aaaaaaaaaaa');
    expect(resolver.calls, ['androidVr', 'ios']);

    resolver.calls.clear();
    await service.resolvePlaybackStream('bbbbbbbbbbb');

    expect(resolver.calls, ['ios']);
  });

  test('never deprioritizes the only client that can resolve a song', () async {
    final resolver = _FakeManifestResolver((videoId, client) async {
      if (identical(client, yt.YoutubeApiClient.ios)) {
        return yt.StreamManifest([_audio(tag: 140)]);
      }
      throw Exception('HTTP 403 forbidden');
    });
    final service = YoutubeService(manifestResolver: resolver.resolve);
    addTearDown(service.dispose);

    // The ios client is the only one that resolves, yet its throttled URLs
    // keep rejecting later ranges. It must stay in the chain.
    service.noteRangeFailure('ios', afterFirstChunk: true);
    service.noteRangeFailure('ios', afterFirstChunk: true);

    final resolved = await service.resolvePlaybackAudio('aaaaaaaaaaa');

    expect(resolved.clientLabel, 'ios');
    expect(resolver.calls, ['androidVr', 'ios']);
  });

  test('tries VISIONOS before iOS', () async {
    final visionOs = VisionOsClient(
      resolver: (videoId, variant) async {
        expect(variant.label, 'visionos');
        return yt.StreamManifest([_audio(tag: 140)]);
      },
    );
    addTearDown(visionOs.dispose);

    var manifestCalls = 0;
    final service = YoutubeService(
      manifestResolver: (videoId, client) async {
        manifestCalls++;
        throw StateError('iOS should not be reached');
      },
      visionOsClient: visionOs,
    );
    addTearDown(service.dispose);

    final resolved = await service.resolvePlaybackAudio('aaaaaaaaaaa');

    expect(resolved.clientLabel, 'visionos');
    expect(
      resolved.userAgent,
      'com.google.ios.youtube/1.02 '
      '(RealityDevice17,1; U; visionOS 2_3)',
    );
    expect(manifestCalls, 0);
  });

  test(
    'falls back to the next VISIONOS variant when the first fails',
    () async {
      final variants = <String>[];
      final visionOs = VisionOsClient(
        resolver: (videoId, variant) async {
          variants.add(variant.label);
          if (variant.label == 'visionos') {
            throw Exception('VISIONOS bot-check');
          }
          return yt.StreamManifest([_audio(tag: 140)]);
        },
      );
      addTearDown(visionOs.dispose);

      final service = YoutubeService(
        manifestResolver: (videoId, client) async {
          throw StateError('iOS should not be reached');
        },
        visionOsClient: visionOs,
      );
      addTearDown(service.dispose);

      final resolved = await service.resolvePlaybackAudio('aaaaaaaaaaa');

      expect(resolved.clientLabel, 'visionos-1.04');
      expect(variants, ['visionos', 'visionos-1.04']);
    },
  );

  test(
    'tries the YouTube Music web client after VISIONOS and mobile clients fail',
    () async {
      final visionOs = VisionOsClient(
        resolver: (videoId, variant) async {
          throw Exception('VISIONOS HTTP 403 forbidden');
        },
      );
      addTearDown(visionOs.dispose);

      final clientNames = <String>[];
      final service = YoutubeService(
        manifestResolver: (videoId, client) async {
          final name =
              client.payload['context']['client']['clientName'] as String;
          clientNames.add(name);
          if (name == 'WEB_REMIX') {
            return yt.StreamManifest([_audio(tag: 140)]);
          }
          throw Exception('HTTP 403 forbidden');
        },
        visionOsClient: visionOs,
      );
      addTearDown(service.dispose);

      final resolved = await service.resolvePlaybackAudio('aaaaaaaaaaa');

      expect(resolved.clientLabel, 'webRemix');
      expect(clientNames.first, isNot('WEB_REMIX'));
      expect(clientNames.last, 'WEB_REMIX');
    },
  );

  test('avoidClient tries every other client before the failing one', () async {
    final resolver = _FakeManifestResolver((videoId, client) async {
      if (identical(client, yt.YoutubeApiClient.ios)) {
        return yt.StreamManifest([_audio(tag: 140)]);
      }
      throw Exception('HTTP 403 forbidden');
    });
    final service = YoutubeService(manifestResolver: resolver.resolve);
    addTearDown(service.dispose);

    final first = await service.resolvePlaybackAudio('aaaaaaaaaaa');
    expect(first.clientLabel, 'ios');
    expect(
      first.userAgent,
      'com.google.ios.youtube/20.10.4 '
      '(iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)',
    );

    resolver.calls.clear();
    final refreshed = await service.resolvePlaybackAudio(
      'aaaaaaaaaaa',
      forceRefresh: true,
      avoidClient: 'ios',
    );

    expect(refreshed.clientLabel, 'ios');
    expect(resolver.calls.first, isNot('ios'));
    expect(resolver.calls.last, 'ios');
  });

  test(
    'resolved result carries the headers and visitor that signed it',
    () async {
      VisitorDataStore.record('VISITOR-V');
      addTearDown(VisitorDataStore.invalidate);
      final visionOs = VisionOsClient(
        resolver: (videoId, variant) async {
          return yt.StreamManifest([_audio(tag: 140)]);
        },
      );
      addTearDown(visionOs.dispose);
      final service = YoutubeService(
        manifestResolver: (videoId, client) async {
          throw StateError('iOS should not be reached');
        },
        visionOsClient: visionOs,
      );
      addTearDown(service.dispose);

      final resolved = await service.resolvePlaybackAudio('aaaaaaaaaaa');

      expect(resolved.clientLabel, 'visionos');
      expect(resolved.itag, 140);
      expect(resolved.contentLength, 1024 * 1024);
      expect(resolved.visitorData, 'VISITOR-V');
      expect(resolved.headers['X-YouTube-Client-Name'], '101');
      expect(resolved.headers['X-YouTube-Client-Version'], '1.02');
      expect(resolved.headers['X-Goog-Visitor-Id'], 'VISITOR-V');
    },
  );

  test('a failed resolve is not cached', () async {
    var fail = true;
    var calls = 0;
    final service = YoutubeService(
      manifestResolver: (videoId, client) async {
        calls++;
        if (fail) throw Exception('HTTP 403 forbidden');
        return yt.StreamManifest([_audio(tag: 140)]);
      },
    );
    addTearDown(service.dispose);

    await expectLater(
      service.resolvePlaybackAudio('aaaaaaaaaaa'),
      throwsA(isA<StreamResolveException>()),
    );
    expect(calls, 14);

    fail = false;
    calls = 0;
    final resolved = await service.resolvePlaybackAudio('aaaaaaaaaaa');

    expect(resolved.clientLabel, 'androidVr');
    expect(calls, 1);
  });

  test('caps skipping with a blocking message after five failures', () {
    expect(
      AudioPlayerService.unavailableNoticeFor(1),
      'Song unavailable, skipping',
    );
    expect(
      AudioPlayerService.unavailableNoticeFor(4),
      'Song unavailable, skipping',
    );
    expect(
      AudioPlayerService.unavailableNoticeFor(5),
      'YouTube is blocking requests, try again in a while',
    );
  });
}
