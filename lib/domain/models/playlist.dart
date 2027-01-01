/// Sentinel used by [Playlist.copyWith] to distinguish "not provided" from an
/// explicit `null` cover URL.
const Object _unsetCoverUrl = Object();

/// A user-created playlist.
///
/// Songs are referenced by ID so the playlist stays small. The repository is
/// responsible for storing the full song metadata separately.
class Playlist {
  const Playlist({
    required this.id,
    required this.name,
    this.coverUrl,
    this.songIds = const [],
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String name;
  final String? coverUrl;

  /// Ordered YouTube video IDs.
  final List<String> songIds;

  final DateTime createdAt;
  final DateTime updatedAt;

  Playlist copyWith({
    String? id,
    String? name,
    Object? coverUrl = _unsetCoverUrl,
    List<String>? songIds,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return Playlist(
      id: id ?? this.id,
      name: name ?? this.name,
      coverUrl: identical(coverUrl, _unsetCoverUrl)
          ? this.coverUrl
          : coverUrl as String?,
      songIds: songIds ?? this.songIds,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'coverUrl': coverUrl,
      'songIds': songIds,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  factory Playlist.fromJson(Map<String, dynamic> json) {
    return Playlist(
      id: json['id'] as String,
      name: json['name'] as String,
      coverUrl: json['coverUrl'] as String?,
      songIds: List<String>.unmodifiable(
        (json['songIds'] as List<dynamic>? ?? const []).map(
          (id) => id as String,
        ),
      ),
      createdAt: DateTime.parse(json['createdAt'] as String),
      updatedAt: DateTime.parse(json['updatedAt'] as String),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is Playlist &&
            other.id == id &&
            other.name == name &&
            other.coverUrl == coverUrl &&
            _listEquals(other.songIds, songIds) &&
            other.createdAt == createdAt &&
            other.updatedAt == updatedAt;
  }

  @override
  int get hashCode {
    return Object.hash(
      id,
      name,
      coverUrl,
      Object.hashAll(songIds),
      createdAt,
      updatedAt,
    );
  }

  @override
  String toString() =>
      'Playlist(id: $id, name: $name, songs: ${songIds.length})';
}

bool _listEquals(List<String> a, List<String> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
