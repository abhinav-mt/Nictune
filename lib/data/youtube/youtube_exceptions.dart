/// Base class for errors raised by the YouTube data layer.
///
/// UI code can catch this type without depending on the YouTube package.
class YoutubeServiceException implements Exception {
  const YoutubeServiceException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// No usable internet connection was available.
final class NoNetworkException extends YoutubeServiceException {
  const NoNetworkException([
    super.message = 'No internet connection. Check your network and try again.',
  ]);
}

/// The requested video does not exist, is private, removed, or blocked.
final class VideoUnavailableException extends YoutubeServiceException {
  const VideoUnavailableException([
    super.message = 'This video is unavailable and cannot be played.',
  ]);
}

/// The requested video is age-restricted.
final class AgeRestrictedException extends YoutubeServiceException {
  const AgeRestrictedException([
    super.message = 'This video is age-restricted and cannot be played.',
  ]);
}

/// An audio stream URL could not be resolved for the requested video.
class StreamResolveException extends YoutubeServiceException {
  const StreamResolveException([
    super.message = 'Could not resolve an audio stream for this video.',
  ]);
}

/// A resolved audio stream URL rejected a byte-range request.
///
/// [statusCode] lets the playback source tell an expired/blocked URL (403) from
/// a permanent failure, so it can re-resolve once and continue the same range
/// instead of restarting the song.
final class AudioStreamRequestException extends StreamResolveException {
  const AudioStreamRequestException(this.statusCode, [String? message])
    : super(message ?? 'Audio stream request failed (HTTP $statusCode).');

  final int statusCode;
}

/// A signed stream URL names a different IP family than the shared player
/// connections, and no matching URL could be resolved.
final class AudioStreamIpMismatchException extends StreamResolveException {
  const AudioStreamIpMismatchException()
    : super('The audio stream URL did not match the pinned IP family.');
}

/// The playback source was deliberately stopped or replaced.
///
/// This is not a song failure: it is raised when our own lifecycle code
/// disposes a source while the player still has a range request pending. The
/// audio service ignores it instead of counting a consecutive failure and
/// showing "Song unavailable, skipping".
final class AudioStreamCancelledException implements Exception {
  const AudioStreamCancelledException([
    this.message = 'Audio source was stopped.',
  ]);

  final String message;

  @override
  String toString() => message;
}

/// YouTube is rate limiting requests.
///
/// No stream resolution is attempted for a short cooldown after this is thrown,
/// so the user sees one clear message instead of a retry loop.
final class RateLimitedException extends YoutubeServiceException {
  const RateLimitedException([
    super.message = 'YouTube is limiting requests, try again in a minute',
  ]);
}
