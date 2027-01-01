/// Sentinel used by [QueueState.copyWith] to distinguish "not provided" from an
/// explicit `null` position.
const Object _unsetPosition = Object();

/// Persisted queue state used to restore playback after an app restart.
class QueueState {
  const QueueState({
    this.songIds = const [],
    this.currentIndex = 0,
    this.position,
  });

  /// Ordered YouTube video IDs in the queue.
  final List<String> songIds;

  final int currentIndex;

  /// Playback position within the current song, when available.
  final Duration? position;

  QueueState copyWith({
    List<String>? songIds,
    int? currentIndex,
    Object? position = _unsetPosition,
  }) {
    return QueueState(
      songIds: songIds ?? this.songIds,
      currentIndex: currentIndex ?? this.currentIndex,
      position: identical(position, _unsetPosition)
          ? this.position
          : position as Duration?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'songIds': songIds,
      'currentIndex': currentIndex,
      'position': position?.inSeconds,
    };
  }

  factory QueueState.fromJson(Map<String, dynamic> json) {
    final position = json['position'];
    return QueueState(
      songIds: List<String>.unmodifiable(
        (json['songIds'] as List<dynamic>? ?? const []).map(
          (id) => id as String,
        ),
      ),
      currentIndex: (json['currentIndex'] as num?)?.toInt() ?? 0,
      position: position == null
          ? null
          : Duration(seconds: (position as num).toInt()),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is QueueState &&
            _listEquals(other.songIds, songIds) &&
            other.currentIndex == currentIndex &&
            other.position == position;
  }

  @override
  int get hashCode {
    return Object.hash(Object.hashAll(songIds), currentIndex, position);
  }

  @override
  String toString() {
    return 'QueueState(songs: ${songIds.length}, currentIndex: $currentIndex)';
  }
}

bool _listEquals(List<String> a, List<String> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
