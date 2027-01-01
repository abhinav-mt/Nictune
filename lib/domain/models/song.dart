/// A song available for streaming.
///
/// Only the YouTube video ID is stored. Stream URLs are resolved on demand and
/// must never be persisted on this model.
class Song {
  const Song({
    required this.id,
    required this.title,
    required this.artist,
    required this.thumbnailUrl,
    required this.duration,
    this.tags = const [],
    this.description = '',
  });

  /// YouTube video ID.
  final String id;

  final String title;
  final String artist;
  final String thumbnailUrl;
  final Duration duration;

  /// Optional metadata used by language guards when a source provides it.
  final List<String> tags;
  final String description;

  Song copyWith({
    String? id,
    String? title,
    String? artist,
    String? thumbnailUrl,
    Duration? duration,
    List<String>? tags,
    String? description,
  }) {
    return Song(
      id: id ?? this.id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
      duration: duration ?? this.duration,
      tags: tags ?? this.tags,
      description: description ?? this.description,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'artist': artist,
      'thumbnailUrl': thumbnailUrl,
      'duration': duration.inSeconds,
      if (tags.isNotEmpty) 'tags': tags,
      if (description.isNotEmpty) 'description': description,
    };
  }

  factory Song.fromJson(Map<String, dynamic> json) {
    final rawTags = json['tags'];
    return Song(
      id: json['id'] as String,
      title: json['title'] as String,
      artist: json['artist'] as String,
      thumbnailUrl: json['thumbnailUrl'] as String,
      duration: Duration(seconds: (json['duration'] as num).toInt()),
      tags: rawTags is List
          ? List<String>.unmodifiable(rawTags.whereType<String>())
          : const [],
      description: json['description'] as String? ?? '',
    );
  }

  /// Songs are identified by their YouTube video ID.
  @override
  bool operator ==(Object other) {
    return identical(this, other) || other is Song && other.id == id;
  }

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'Song(id: $id, title: $title)';
}
