/// Public video metadata used by the radio language guard.
///
/// Only description and keyword tags are kept. Stream URLs are never part of
/// this object.
class VideoMetadata {
  const VideoMetadata({this.description = '', this.tags = const []});

  final String description;
  final List<String> tags;

  bool get isEmpty => description.trim().isEmpty && tags.isEmpty;
}
