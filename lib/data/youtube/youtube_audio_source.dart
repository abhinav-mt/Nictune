import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:just_audio/just_audio.dart' as just_audio;

import '../../core/utils/debug_log.dart';
import '../youtube/media_http.dart';
import '../youtube/youtube_exceptions.dart';
import '../youtube/youtube_service.dart';

/// Serves a resolved YouTube stream to just_audio through its local proxy.
///
/// just_audio cannot play YouTube URLs directly on Android: the player's HTTP
/// requests are rejected with 403. This source downloads the song once through
/// [AudioStreamProvider], which adds the headers YouTube expects, and answers
/// the player's smaller range requests from memory.
///
/// The download starts immediately and bytes are served progressively: a range
/// is handed to the player as soon as its first read window is buffered, and
/// the rest of the response keeps streaming from the growing in-memory buffer.
/// Starting playback therefore never waits for the whole song to download.
///
/// Upstream requests are sequential 1-10 MB `&range=start-end` windows. A
/// throttled URL often answers with only part of a window; the download resumes
/// from the exact next byte instead of giving up. The buffer lives in RAM only,
/// is shared by every seek, and is dropped when the source is replaced or
/// playback stops.
class YoutubeAudioSource extends just_audio.StreamAudioSource {
  YoutubeAudioSource({
    required AudioStreamProvider provider,
    required ResolvedAudioStream resolved,
    Future<ResolvedAudioStream?> Function()? resolveAlternate,
    Duration Function()? recoveryDelay,
  }) : _provider = provider,
       _resolved = resolved,
       _resolveAlternate = resolveAlternate,
       _recoveryDelay = recoveryDelay,
       sessionId = ++_sessionCounter,
       super(tag: resolved.videoId);

  /// Monotonic id so logs and lifecycle decisions can tell two sources apart
  /// even when the same song is re-resolved.
  static int _sessionCounter = 0;

  /// This source's playback session id. Every buffer and request belongs to
  /// exactly one session; replacing a source never shares state with the next.
  final int sessionId;

  final AudioStreamProvider _provider;
  ResolvedAudioStream _resolved;

  /// Optional lookup for another upload of the same song, called again for
  /// each alternate candidate after client recoveries are exhausted.
  final Future<ResolvedAudioStream?> Function()? _resolveAlternate;

  /// Override for the 500-1000 ms pause before re-resolving. Tests pass zero.
  final Duration Function()? _recoveryDelay;

  /// Upstream request size. Matches the package's throttled chunk so a typical
  /// four-minute song is a single request.
  static const int _upstreamChunkBytes = 10 * 1024 * 1024;

  /// How much of a requested range must be buffered before it is handed to
  /// the player. Large enough to keep the first reads smooth, small enough
  /// that playback starts after the first few hundred kilobytes.
  static const int _firstReadWindowBytes = 512 * 1024;

  /// Size of each slice copied out of the shared buffer for the player.
  static const int _streamCopyChunkBytes = 64 * 1024;

  /// Songs no larger than this are still treated as whole-file downloads for
  /// diagnostics; larger files keep the same buffer bounded by its growth.
  static const int _maxWholeFileBytes = 15 * 1024 * 1024;

  /// A rejected range (401/403/410) is recovered by re-resolving with the next
  /// client variant at most this many times per playback session.
  static const int _maxRecoveries = 3;

  /// Number of different alternate uploads tried after client recoveries.
  static const int _maxAlternateAttempts = 2;

  /// Resume a chunk after a temporary network failure instead of closing the
  /// response the player is already reading.
  static const int _maxChunkRetries = 6;
  static const Duration _chunkRetryDelay = Duration(milliseconds: 150);

  final math.Random _random = math.Random();
  final Stopwatch _session = Stopwatch()..start();
  int _upstreamRequests = 0;
  int _downloadedBytes = 0;
  int _playerRequests = 0;
  int _playerBytesServed = 0;
  int _highestEndServed = 0;
  int _failures = 0;
  int _recoveries = 0;
  int _alternateAttempts = 0;
  bool _alternateExhausted = false;
  bool _packageAttempted = false;
  bool _reported = false;
  bool _closed = false;

  /// Every URL this source has sent a request to. Recovery candidates must
  /// use a URL that has not been tried before.
  final Set<String> _triedUrls = {};

  Completer<void> _downloadSettled = Completer<void>();
  final Completer<void> _closedSignal = Completer<void>();
  Completer<void>? _activeUpstream;

  /// Current song bytes, in memory only.
  Uint8List _buffer = Uint8List(0);
  int _buffered = 0;
  Completer<void>? _dataSignal;
  bool _downloadFinished = false;
  Object? _downloadError;
  StackTrace? _downloadStack;
  Future<void>? _download;
  Future<void>? _prefixValidation;
  bool _prefixValidated = false;
  bool _restartedDownload = false;

  /// True when the song is small enough to be fully buffered in one window.
  bool get _wholeFileMode =>
      _resolved.streamInfo.size.totalBytes <= _maxWholeFileBytes;

  /// Whether the full stream has arrived in memory.
  bool get isDownloadComplete {
    final total = _resolved.streamInfo.size.totalBytes;
    if (total <= 0) return true;
    if (_closed) return true;
    return _downloadFinished && _buffered >= total;
  }

  /// Whether this source has been disposed or replaced.
  bool get isClosed => _closed;

  /// Completes when the current download attempt has finished (successfully
  /// or not). Used to serialize prefetch until this song's buffer is complete.
  Future<void> get downloadSettled => _downloadSettled.future;

  /// Serves `[start, end)` to the player.
  ///
  /// [end] is exclusive. The download starts immediately and bytes are yielded
  /// as they arrive, so the player can begin before the whole song is buffered.
  @override
  Future<just_audio.StreamAudioResponse> request([int? start, int? end]) async {
    if (_closed) throw const AudioStreamCancelledException();
    final total = _resolved.streamInfo.size.totalBytes;
    final from = (start ?? 0).clamp(0, total).toInt();
    final to = end == null ? total : end.clamp(from, total).toInt();
    final contentType = _resolved.streamInfo.codec.mimeType;

    if (to <= from) {
      return just_audio.StreamAudioResponse(
        sourceLength: total,
        contentLength: 0,
        offset: from,
        stream: const Stream<List<int>>.empty(),
        contentType: contentType,
      );
    }

    _startDownload();
    _playerRequests++;
    _playerBytesServed += to - from;
    if (to > _highestEndServed) _highestEndServed = to;
    if (kDebugMode) {
      debugLog(
        '[AudioRequest] ${_resolved.videoId} session=$sessionId '
        'client=${_resolved.clientLabel} '
        'requested=$from-${to - 1} end=$end(exclusive) '
        'serve-range=$from-${to - 1} sourceLength=$total '
        'wholeFile=$_wholeFileMode',
      );
    }

    // Hand the response to just_audio as soon as a first read window starting
    // at `from` is buffered. The rest of the range keeps streaming from the
    // growing buffer, so playback never waits for the whole song to download.
    // If the upstream request fails before that window arrives, this throws
    // here so just_audio's proxy answers with a clean error status instead of
    // setting a content length and then writing no bytes (the "No content even
    // though contentLength was specified" crash).
    final windowBytes = math.min(to - from, _firstReadWindowBytes).toInt();
    final waitTarget = math.min(total, from + math.max(windowBytes, 1)).toInt();
    try {
      await _waitForBytes(waitTarget);
      await _ensureValidPrefix(waitTarget);
    } catch (error, stackTrace) {
      debugLog(
        '[AudioRequest] ${_resolved.videoId} session=$sessionId '
        'client=${_resolved.clientLabel} '
        'player-range=$from-${to - 1} failed '
        'cancelled=${error is AudioStreamCancelledException} '
        'error=${error.runtimeType}: $error',
      );
      Error.throwWithStackTrace(error, stackTrace);
    }

    if (kDebugMode) {
      debugLog(
        '[AudioResponse] ${_resolved.videoId} '
        'client=${_resolved.clientLabel} '
        'requested=$from-${to - 1} serving=$from-${to - 1} '
        'offset=$from contentLength=${to - from} sourceLength=$total '
        'buffered=$_buffered/$total streamed=progressive',
      );
    }

    return just_audio.StreamAudioResponse(
      sourceLength: total,
      contentLength: to - from,
      offset: from,
      stream: _streamRange(from, to),
      contentType: contentType,
    );
  }

  /// Streams `[from, to)` from the in-memory buffer as download progress
  /// permits, copying each slice so replacing this source cannot invalidate a
  /// response that is already in flight.
  Stream<List<int>> _streamRange(int from, int to) async* {
    var cursor = from;
    while (cursor < to) {
      if (_closed) throw const AudioStreamCancelledException();
      final availableEnd = math.min(_buffered, to);
      if (availableEnd > cursor) {
        final chunkEnd = math.min(availableEnd, cursor + _streamCopyChunkBytes);
        final chunk = Uint8List.fromList(
          Uint8List.sublistView(_buffer, cursor, chunkEnd),
        );
        cursor = chunkEnd;
        yield chunk;
        continue;
      }
      final error = _downloadError;
      if (error != null) {
        Error.throwWithStackTrace(error, _downloadStack ?? StackTrace.current);
      }
      if (_downloadFinished) {
        throw StreamResolveException(
          'Audio stream ended after $_buffered of $to bytes.',
        );
      }
      await _waitForData();
    }
  }

  void _startDownload() {
    if (_download != null || _closed) return;
    _download = _downloadAll()
        .then((_) {
          _downloadFinished = true;
          _signal();
          if (!_downloadSettled.isCompleted) _downloadSettled.complete();
        })
        .catchError((Object error, StackTrace stackTrace) {
          _downloadError = error;
          _downloadStack = stackTrace;
          _signal();
          if (!_downloadSettled.isCompleted) _downloadSettled.complete();
        });
  }

  Future<void> _downloadAll() async {
    var offset = 0;
    while (!_closed) {
      final total = _resolved.streamInfo.size.totalBytes;
      if (offset >= total) return;

      final endExclusive = math.min(offset + _upstreamChunkBytes, total);
      final written = await _downloadChunk(offset, endExclusive);
      if (written <= 0) {
        throw StreamResolveException(
          'Audio stream returned no bytes for '
          '$offset-${endExclusive - 1}.',
        );
      }
      offset += written;
    }
  }

  /// Fetches one upstream range and appends it to the buffer as it arrives.
  ///
  /// A short body (YouTube throttles a window to a fraction of its length) is
  /// resumed with a new request from the exact next byte. A network failure
  /// after some bytes have arrived does the same. A 401/403/410 rejection is
  /// never retried on the same URL: it waits 500-1000 ms, refreshes
  /// visitorData, re-resolves with the next client variant (up to
  /// [_maxRecoveries] times), then tries up to two alternate uploads, then the
  /// package's own downloader as the last resort.
  Future<int> _downloadChunk(int start, int endExclusive) async {
    final expected = endExclusive - start;
    var attempted = _resolved;
    var written = 0;
    var transientFailures = 0;
    var progress = 0;
    final stopwatch = Stopwatch()..start();

    while (true) {
      _upstreamRequests++;

      // Bytes already appended before this attempt must be skipped in the new
      // response, because the request restarts at [start]. This target is fixed
      // when the attempt begins: comparing against the growing [written] would
      // skip data from every normal chunk of a single response and shift the
      // whole buffer (noise, then ExoPlayer EOF while parsing MP4 atoms).
      final skipTarget = written;
      var skipped = 0;

      try {
        final currentUrl = attempted.streamInfo.url.toString();
        if (mediaUrlIpMismatch(attempted.streamInfo.url)) {
          debugPrint(
            '[UrlInfo] MISMATCH video=${attempted.videoId} '
            'client=${attempted.clientLabel} '
            'host=${attempted.streamInfo.url.host} '
            'urlIp=${mediaUrlIpFamily(attempted.streamInfo.url)} '
            'policy=${mediaIpPolicyLabel()} action=re-resolve',
          );
          throw const _MediaIpMismatch();
        }

        _triedUrls.add(currentUrl);
        final opened = await _provider.openAudioStream(
          attempted.streamInfo,
          start: start,
          end: endExclusive,
          clientLabel: attempted.clientLabel,
          resolvedAt: attempted.resolvedAt,
          userAgent: attempted.userAgent,
          headers: attempted.headers,
          visitorData: attempted.visitorData,
        );

        await _consumeCancellable(opened.stream, (chunk) {
          if (chunk.isEmpty) return true;
          var data = chunk;
          if (skipped < skipTarget) {
            final skipNow = math.min(data.length, skipTarget - skipped);
            skipped += skipNow;
            if (skipNow >= data.length) return true;
            data = data.sublist(skipNow);
          }
          final remaining = expected - written;
          if (remaining <= 0) return false;
          if (data.length > remaining) {
            data = data.sublist(0, remaining);
          }
          _append(data);
          written += data.length;
          return written < expected;
        });

        if (_closed) throw const AudioStreamCancelledException();
        if (written == 0) {
          throw StreamResolveException(
            'Audio stream returned no bytes for $start-${endExclusive - 1} '
            '(HTTP ${opened.statusCode}).',
          );
        }

        _provider.noteRangeSuccess(
          attempted.clientLabel,
          afterFirstChunk: start > 0,
        );
        _downloadedBytes += written;
        debugPrint(
          '[AudioRange] ${attempted.videoId} session=$sessionId '
          'client=${attempted.clientLabel} '
          'range=$start-${start + written - 1} mode=stream '
          'headerMode=${opened.headerMode ?? 'unknown'} '
          'age=${_ageSeconds(attempted)}s status=${opened.statusCode} '
          'usedRangeParam=${opened.usedRangeParam} bytes=$written '
          'ua=${attempted.userAgent} '
          'headers=${attempted.headers.keys.join(',')} '
          'elapsed=${stopwatch.elapsedMilliseconds}ms',
        );
        return written;
      } catch (error, stackTrace) {
        if (_closed || error is AudioStreamCancelledException) {
          // Our own dispose/replace cancelled this request. Never count it as
          // a song failure or retry it.
          throw const AudioStreamCancelledException();
        }
        _failures++;
        final mismatch = error is _MediaIpMismatch;
        final status = error is AudioStreamRequestException
            ? error.statusCode
            : null;
        final refreshable =
            mismatch || status == 401 || status == 403 || status == 410;

        debugPrint(
          '[AudioRange] ${attempted.videoId} session=$sessionId '
          'client=${attempted.clientLabel} '
          'range=$start-${endExclusive - 1} failed '
          'status=${status ?? (mismatch ? 'ip-mismatch' : error.runtimeType)} '
          'refreshable=$refreshable '
          'ua=${attempted.userAgent} buffered=$_buffered '
          'written=$written/${expected - written} left',
        );

        if (refreshable) {
          if (!mismatch) {
            _provider.noteRangeFailure(
              attempted.clientLabel,
              afterFirstChunk: start > 0,
            );
          }

          // 1. Re-resolve with the next client variant after refreshing the
          //    visitor id and pausing 500-1000 ms.
          var replacement = await _tryClientRecovery(
            attempted,
            reason: mismatch ? 'ip-family-mismatch' : 'status=$status',
            start: start,
            requireFamilyMatch: mismatch,
          );
          if (replacement != null) {
            attempted = replacement;
            if (_buffered == 0) written = 0;
            transientFailures = 0;
            progress = 0;
            stopwatch.reset();
            continue;
          }

          // 2. Try up to two different alternate uploads, only while nothing
          //    has been buffered yet so reading from byte zero stays valid.
          if (_buffered == 0 && start == 0) {
            if (_resolveAlternate == null) {
              debugPrint(
                '[AudioRecovery] ${attempted.videoId} '
                'step=alternate-upload skipped reason=no-resolver',
              );
            } else {
              while (_alternateAttempts < _maxAlternateAttempts &&
                  !_alternateExhausted) {
                _alternateAttempts++;
                replacement = await _tryAlternate(
                  attempted,
                  attempt: _alternateAttempts,
                  reason: 'status=$status',
                );
                if (replacement != null) break;
              }
            }
            if (replacement != null) {
              attempted = replacement;
              written = 0;
              transientFailures = 0;
              progress = 0;
              stopwatch.reset();
              continue;
            }
          } else if (_buffered != 0) {
            debugPrint(
              '[AudioRecovery] ${attempted.videoId} '
              'step=alternate-upload skipped reason=buffer-not-empty '
              'buffered=$_buffered',
            );
          }

          // 3. Last resort: the package's own downloader. Never used for a
          //    URL signed for the wrong IP family; the package would request
          //    the same mismatched URL.
          if (!_packageAttempted && !mismatch) {
            _packageAttempted = true;
            final appended = await _downloadWithPackage(
              attempted,
              start: start,
              stopwatch: stopwatch,
            );
            if (appended != null) return written + appended;
          }

          debugPrint(
            '[AudioRecovery] ${attempted.videoId} step=give-up '
            'recoveries=$_recoveries/$_maxRecoveries '
            'alternates=$_alternateAttempts/$_maxAlternateAttempts '
            'packageAttempted=$_packageAttempted -> skip',
          );
          if (mismatch) throw const AudioStreamIpMismatchException();
          Error.throwWithStackTrace(error, stackTrace);
        }

        // A dropped connection or truncated body is temporary. Resume from the
        // next missing byte instead of ending the stream the player is reading.
        if (written > progress) {
          progress = written;
          transientFailures = 0;
        }
        transientFailures++;
        if (transientFailures > _maxChunkRetries || _closed) {
          Error.throwWithStackTrace(error, stackTrace);
        }

        debugPrint(
          '[AudioRange] ${attempted.videoId} resuming '
          'at=${start + written} after ${error.runtimeType} '
          'attempt=$transientFailures',
        );
        await Future<void>.delayed(_chunkRetryDelay * transientFailures);
        continue;
      }
    }
  }

  Duration _nextRecoveryDelay() {
    final custom = _recoveryDelay;
    if (custom != null) return custom();
    return Duration(milliseconds: 500 + _random.nextInt(501));
  }

  /// Re-resolves [failed] with the next client variant, at most
  /// [_maxRecoveries] times per playback session.
  ///
  /// Waits 500-1000 ms, fetches fresh visitorData and never accepts a URL that
  /// was already tried. A replacement with a different byte size is only
  /// accepted while the buffer is still empty. When [requireFamilyMatch] is
  /// set (after an `ip=` mismatch) the fresh URL must also agree with the
  /// pinned connection family, since the re-resolve itself runs through the
  /// shared family-pinned client.
  Future<ResolvedAudioStream?> _tryClientRecovery(
    ResolvedAudioStream failed, {
    required String reason,
    required int start,
    bool requireFamilyMatch = false,
  }) async {
    while (_recoveries < _maxRecoveries) {
      if (_closed) throw const AudioStreamCancelledException();
      _recoveries++;
      final delay = _nextRecoveryDelay();
      debugPrint(
        '[AudioRecovery] ${failed.videoId} step=client-recovery '
        'attempt=$_recoveries/$_maxRecoveries reason=$reason '
        'from=${failed.clientLabel} delay=${delay.inMilliseconds}ms',
      );
      await Future<void>.delayed(delay);
      if (_closed) throw const AudioStreamCancelledException();
      await _provider.refreshVisitorData();
      if (_closed) throw const AudioStreamCancelledException();
      try {
        final candidate = await _provider.resolvePlaybackAudio(
          failed.videoId,
          forceRefresh: true,
          avoidClient: failed.clientLabel == 'unknown'
              ? null
              : failed.clientLabel,
        );
        if (_closed) throw const AudioStreamCancelledException();
        if (requireFamilyMatch && mediaUrlIpMismatch(candidate.streamInfo.url)) {
          debugPrint(
            '[AudioRecovery] ${failed.videoId} step=client-recovery '
            'attempt=$_recoveries/$_maxRecoveries result=rejected '
            'reason=ip-family-mismatch client=${candidate.clientLabel} '
            'urlIp=${mediaUrlIpFamily(candidate.streamInfo.url)} '
            'policy=${mediaIpPolicyLabel()}',
          );
          continue;
        }
        final candidateUrl = candidate.streamInfo.url.toString();
        final alreadyTried =
            candidateUrl == failed.streamInfo.url.toString() ||
            _triedUrls.contains(candidateUrl);
        final sizeChanged =
            candidate.streamInfo.size.totalBytes !=
            failed.streamInfo.size.totalBytes;
        if (alreadyTried) {
          debugPrint(
            '[AudioRecovery] ${failed.videoId} step=client-recovery '
            'attempt=$_recoveries/$_maxRecoveries result=rejected '
            'reason=already-tried-url client=${candidate.clientLabel}',
          );
          continue;
        }
        if (_buffered > 0 && sizeChanged) {
          debugPrint(
            '[AudioRecovery] ${failed.videoId} step=client-recovery '
            'attempt=$_recoveries/$_maxRecoveries result=rejected '
            'reason=size-mismatch '
            '${candidate.streamInfo.size.totalBytes}!='
            '${failed.streamInfo.size.totalBytes}',
          );
          continue;
        }
        debugPrint(
          '[AudioRecovery] ${failed.videoId} step=client-recovery '
          'attempt=$_recoveries/$_maxRecoveries result=ok '
          'from=${failed.clientLabel} to=${candidate.clientLabel} '
          'rangeStart=$start freshUrl=true '
          'freshVisitor=${candidate.visitorData == null ? 'none' : 'present'}',
        );
        _resolved = candidate;
        return candidate;
      } catch (error) {
        if (error is AudioStreamCancelledException) rethrow;
        debugPrint(
          '[AudioRecovery] ${failed.videoId} step=client-recovery '
          'attempt=$_recoveries/$_maxRecoveries result=resolve-failed '
          'error=${mediaErrorSummary(error)} -> alternate',
        );
        break;
      }
    }
    debugPrint(
      '[AudioRecovery] ${failed.videoId} step=client-recovery '
      'exhausted recoveries=$_recoveries/$_maxRecoveries',
    );
    return null;
  }

  /// Looks up one alternate upload of the same song. The original [Song]
  /// metadata shown in the UI never changes.
  Future<ResolvedAudioStream?> _tryAlternate(
    ResolvedAudioStream failed, {
    required int attempt,
    required String reason,
  }) async {
    final resolveAlternate = _resolveAlternate;
    if (resolveAlternate == null) {
      _alternateExhausted = true;
      return null;
    }
    debugPrint(
      '[AudioRecovery] ${failed.videoId} step=alternate-upload '
      'attempt=$attempt/$_maxAlternateAttempts reason=$reason',
    );
    try {
      final alternate = await resolveAlternate();
      if (_closed) throw const AudioStreamCancelledException();
      if (alternate == null) {
        _alternateExhausted = true;
        debugPrint(
          '[AudioRecovery] ${failed.videoId} step=alternate-upload '
          'attempt=$attempt/$_maxAlternateAttempts result=none',
        );
        return null;
      }
      final alternateUrl = alternate.streamInfo.url.toString();
      if (alternate.videoId == failed.videoId ||
          alternateUrl == failed.streamInfo.url.toString() ||
          _triedUrls.contains(alternateUrl)) {
        _alternateExhausted = true;
        debugPrint(
          '[AudioRecovery] ${failed.videoId} step=alternate-upload '
          'attempt=$attempt/$_maxAlternateAttempts result=rejected '
          'reason=duplicate video=${alternate.videoId}',
        );
        return null;
      }
      debugPrint(
        '[AudioRecovery] ${failed.videoId} step=alternate-upload '
        'attempt=$attempt/$_maxAlternateAttempts result=ok '
        'originalSongKept=true video=${alternate.videoId} '
        'client=${alternate.clientLabel}',
      );
      _resolved = alternate;
      return alternate;
    } on AudioStreamCancelledException {
      rethrow;
    } catch (error) {
      _alternateExhausted = true;
      debugPrint(
        '[AudioRecovery] ${failed.videoId} step=alternate-upload '
        'attempt=$attempt/$_maxAlternateAttempts result=error '
        'error=${mediaErrorSummary(error)}',
      );
      return null;
    }
  }

  /// Downloads the remaining bytes through the YouTube package's own stream
  /// client. Returns the number of bytes appended, or `null` on failure.
  Future<int?> _downloadWithPackage(
    ResolvedAudioStream attempted, {
    required int start,
    required Stopwatch stopwatch,
  }) async {
    final total = attempted.streamInfo.size.totalBytes;
    debugPrint(
      '[AudioRecovery] ${attempted.videoId} step=package-download '
      'client=${attempted.clientLabel} buffered=$_buffered/$total',
    );
    Stream<List<int>>? stream;
    try {
      stream = _provider.openPackageDownloadStream(attempted);
    } catch (error) {
      debugPrint(
        '[StreamProbe] ${attempted.videoId} use-package-downloader=false '
        'reason=open-failed error=${mediaErrorSummary(error)}',
      );
      stream = null;
    }
    if (stream == null) {
      debugPrint(
        '[StreamProbe] ${attempted.videoId} use-package-downloader=false '
        'reason=unavailable',
      );
      return null;
    }

    MediaActivity.begin('package-download');
    var appended = 0;
    try {
      final skip = _buffered;
      var skipped = 0;
      await _consumeCancellable(
        stream.timeout(const Duration(seconds: 30)),
        (chunk) {
          if (chunk.isEmpty) return true;
          var data = chunk;
          if (skipped < skip) {
            final skipNow = math.min(data.length, skip - skipped);
            skipped += skipNow;
            if (skipNow >= data.length) return true;
            data = data.sublist(skipNow);
          }
          final remaining = total - _buffered;
          if (remaining <= 0) return false;
          if (data.length > remaining) {
            data = data.sublist(0, remaining);
          }
          _append(data);
          appended += data.length;
          return _buffered < total;
        },
      );
      if (_closed) throw const AudioStreamCancelledException();
      if (_buffered < total) {
        debugPrint(
          '[StreamProbe] ${attempted.videoId} use-package-downloader=false '
          'bytes=$_buffered/$total appended=$appended '
          'elapsed=${stopwatch.elapsedMilliseconds}ms',
        );
        return null;
      }
      _provider.noteRangeSuccess(
        attempted.clientLabel,
        afterFirstChunk: start > 0,
      );
      _downloadedBytes += appended;
      debugPrint(
        '[StreamProbe] ${attempted.videoId} use-package-downloader=true '
        'bytes=$_buffered/$total appended=$appended '
        'elapsed=${stopwatch.elapsedMilliseconds}ms',
      );
      return appended;
    } on AudioStreamCancelledException {
      rethrow;
    } catch (error) {
      debugPrint(
        '[StreamProbe] ${attempted.videoId} use-package-downloader=false '
        'bytes=$_buffered/$total error=${mediaErrorSummary(error)} '
        'elapsed=${stopwatch.elapsedMilliseconds}ms',
      );
      return null;
    } finally {
      MediaActivity.end('package-download');
    }
  }

  /// Consumes [stream] while the source is open.
  ///
  /// Cancelling the subscription when [reportSession] closes the source closes
  /// the upstream connection, so a replaced song stops downloading instead of
  /// competing with the new one. [onChunk] returns false to stop early.
  Future<void> _consumeCancellable(
    Stream<List<int>> stream,
    bool Function(List<int> chunk) onChunk,
  ) async {
    final done = Completer<void>();
    final upstreamReleased = Completer<void>();
    _activeUpstream = upstreamReleased;
    late StreamSubscription<List<int>> subscription;

    void release() {
      if (!upstreamReleased.isCompleted) upstreamReleased.complete();
    }

    void fail(Object error, StackTrace stackTrace) {
      if (done.isCompleted) return;
      done.completeError(error, stackTrace);
    }

    subscription = stream.listen(
      (chunk) {
        if (done.isCompleted) return;
        try {
          if (!onChunk(chunk)) {
            unawaited(
              subscription.cancel().whenComplete(() {
                release();
                if (!done.isCompleted) done.complete();
              }),
            );
          }
        } catch (error, stackTrace) {
          unawaited(subscription.cancel().whenComplete(release));
          fail(error, stackTrace);
        }
      },
      onError: (Object error, StackTrace stackTrace) => fail(error, stackTrace),
      onDone: () {
        release();
        if (!done.isCompleted) done.complete();
      },
      cancelOnError: true,
    );

    void onClosed() {
      if (done.isCompleted) {
        release();
        return;
      }
      unawaited(subscription.cancel().whenComplete(release));
      fail(const AudioStreamCancelledException(), StackTrace.current);
    }

    if (_closed) {
      onClosed();
    } else {
      unawaited(_closedSignal.future.then((_) => onClosed()));
    }

    try {
      await done.future;
    } finally {
      if (identical(_activeUpstream, upstreamReleased)) {
        _activeUpstream = null;
      }
    }
  }

  int? _ageSeconds(ResolvedAudioStream resolved) =>
      DateTime.now().difference(resolved.resolvedAt).inSeconds;

  /// Waits until the buffer holds [target] bytes.
  ///
  /// Throws the upstream error, or a clean resolution error, before any
  /// response headers are written to the player.
  Future<void> _waitForBytes(int target) async {
    while (_buffered < target) {
      if (_closed) {
        throw const AudioStreamCancelledException();
      }
      final error = _downloadError;
      if (error != null) {
        Error.throwWithStackTrace(error, _downloadStack ?? StackTrace.current);
      }
      if (_downloadFinished) {
        throw StreamResolveException(
          'Audio stream ended after $_buffered of $target bytes.',
        );
      }
      await _waitForData();
    }
  }

  Future<void> _waitForData() {
    final signal = _dataSignal ??= Completer<void>();
    return signal.future;
  }

  void _signal() {
    final signal = _dataSignal;
    _dataSignal = null;
    if (signal != null && !signal.isCompleted) signal.complete();
  }

  void _append(List<int> data) {
    if (_closed) return;
    final needed = _buffered + data.length;
    if (needed > _buffer.length) {
      var capacity = _buffer.isEmpty ? 256 * 1024 : _buffer.length;
      while (capacity < needed) {
        capacity *= 2;
      }
      final replacement = Uint8List(capacity)..setRange(0, _buffered, _buffer);
      _buffer = replacement;
    }
    _buffer.setRange(_buffered, needed, data);
    _buffered = needed;
    _signal();
  }

  /// Ensures the buffered MP4 prefix is structurally valid before serving it.
  ///
  /// Only the bytes already buffered are inspected, so playback starts as soon
  /// as the first window arrives. A misaligned prefix (for example from a
  /// shifted resume) is downloaded once more from scratch; a second failure is
  /// reported cleanly instead of serving corrupt audio. Concurrent player
  /// ranges share one validation.
  Future<void> _ensureValidPrefix(int waitTarget) {
    if (_prefixValidated) return Future<void>.value();
    return _prefixValidation ??= _validateOrRestartPrefix(waitTarget)
        .whenComplete(() {
          _prefixValidation = null;
        });
  }

  Future<void> _validateOrRestartPrefix(int waitTarget) async {
    final total = _resolved.streamInfo.size.totalBytes;
    if (_isPrefixValid(total)) {
      _prefixValidated = true;
      if (kDebugMode) {
        debugLog(
          '[AudioBuffer] ${_resolved.videoId} '
          'client=${_resolved.clientLabel} valid-prefix '
          'length=$_buffered/$total first16=${_hex16(_buffer)}',
        );
      }
      return;
    }

    debugLog(
      '[AudioBuffer] ${_resolved.videoId} '
      'client=${_resolved.clientLabel} invalid '
      'length=$_buffered/$total first16=${_hex16(_buffer)} '
      'restart=$_restartedDownload',
    );

    if (_restartedDownload) {
      throw StreamResolveException(
        'Downloaded audio is incomplete or misaligned '
        '($_buffered of $total bytes).',
      );
    }

    _restartedDownload = true;
    _resetDownload();
    await _waitForBytes(waitTarget);

    if (!_isPrefixValid(total)) {
      throw StreamResolveException(
        'Downloaded audio is still incomplete or misaligned '
        '($_buffered of $total bytes).',
      );
    }

    _prefixValidated = true;
    debugLog(
      '[AudioBuffer] ${_resolved.videoId} '
      'client=${_resolved.clientLabel} valid after restart '
      'length=$_buffered/$total first16=${_hex16(_buffer)}',
    );
  }

  /// Drops a bad buffer and starts the whole download again.
  void _resetDownload() {
    _download = null;
    _downloadFinished = false;
    _downloadError = null;
    _downloadStack = null;
    _buffer = Uint8List(0);
    _buffered = 0;
    _downloadedBytes = 0;
    if (_downloadSettled.isCompleted) _downloadSettled = Completer<void>();
    _signal();
    _startDownload();
  }

  /// Checks the buffered prefix of an MP4: it must start with `ftyp` and every
  /// top-level atom header that is fully buffered must have a valid size that
  /// stays inside the file. A missing or shifted region makes an atom's size
  /// overrun the next boundary, so this catches the corruption that produced
  /// noise and ExoPlayer EOF errors before any bytes reach the player.
  bool _isPrefixValid(int total) {
    if (total <= 0) return total == 0;
    final mime = _resolved.streamInfo.codec.mimeType.toLowerCase();
    if (!mime.contains('mp4')) return true;
    if (total < 8 || _buffered < 8) return false;
    if (String.fromCharCodes(_buffer.sublist(4, 8)) != 'ftyp') return false;

    var offset = 0;
    var boxes = 0;
    while (offset < total) {
      if (offset + 8 > total) return false;
      // The header of the next atom has not arrived yet; what is buffered so
      // far is valid.
      if (offset + 8 > _buffered) return true;
      final size32 = ByteData.sublistView(
        _buffer,
        offset,
        offset + 8,
      ).getUint32(0);
      var size = size32;
      var header = 8;
      if (size32 == 1) {
        if (offset + 16 > total) return false;
        if (offset + 16 > _buffered) return true;
        size = ByteData.sublistView(
          _buffer,
          offset + 8,
          offset + 16,
        ).getUint64(0);
        header = 16;
      } else if (size32 == 0) {
        size = total - offset;
      }
      if (size < header || offset + size > total) return false;
      offset += size;
      boxes++;
      if (boxes > 1000000) return false;
    }
    return offset == total;
  }

  static String _hex16(List<int> bytes) {
    final take = math.min(bytes.length, 16);
    final buffer = StringBuffer();
    for (var i = 0; i < take; i++) {
      buffer.write(bytes[i].toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  /// Closes this source and waits until its active upstream download has been
  /// cancelled, so a replacement only starts after this one stops reading.
  Future<void> shutdown(String reason) async {
    reportSession(reason);
    final active = _activeUpstream;
    if (active != null) await active.future;
  }

  /// Logs how this source behaved and drops the in-memory song buffer.
  ///
  /// `coverage` is how much of the stream the player asked for and `survived`
  /// is false when any range had to be recovered.
  void reportSession(String reason) {
    if (_reported) return;
    _reported = true;
    _closed = true;
    _session.stop();
    _signal();
    if (!_closedSignal.isCompleted) _closedSignal.complete();
    if (!_downloadSettled.isCompleted) _downloadSettled.complete();

    final total = _resolved.streamInfo.size.totalBytes;
    final coverage = total <= 0
        ? 0.0
        : (_highestEndServed / total * 100).clamp(0.0, 100.0);

    debugLog(
      '[StreamSession] ${_resolved.videoId} session=$sessionId '
      'client=${_resolved.clientLabel} reason=$reason '
      'upstreamRequests=$_upstreamRequests downloaded=$_downloadedBytes '
      'playerRequests=$_playerRequests playerBytes=$_playerBytesServed '
      'failures=$_failures recoveries=$_recoveries '
      'coverage=${coverage.toStringAsFixed(0)}% '
      'survived=${_failures == 0} elapsed=${_session.elapsed.inSeconds}s',
    );

    _buffer = Uint8List(0);
    _buffered = 0;
  }
}

/// Internal signal: the signed URL names a different IP family than the
/// shared connections use, so it must be re-resolved instead of requested.
class _MediaIpMismatch implements Exception {
  const _MediaIpMismatch();
}
