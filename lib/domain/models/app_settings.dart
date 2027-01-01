import 'content_language.dart';

/// Repeat mode for playback.
enum RepeatMode {
  off,
  all,
  one;

  static RepeatMode fromJson(Object? value) {
    if (value is String) {
      for (final mode in values) {
        if (mode.name == value) return mode;
      }
    }
    return RepeatMode.off;
  }
}

/// Persisted user settings.
class AppSettings {
  /// Longest accepted display name, shared by onboarding and the profile.
  static const int maxUserNameLength = 24;

  const AppSettings({
    this.userName = '',
    this.shuffle = false,
    this.repeatMode = RepeatMode.off,
    this.recentSearches = const [],
    this.contentLanguage = ContentLanguage.malayalam,
  });

  final String userName;
  final bool shuffle;
  final RepeatMode repeatMode;

  /// Search queries, newest first, without duplicates.
  final List<String> recentSearches;

  /// Language used to build the Home shelves.
  final ContentLanguage contentLanguage;

  AppSettings copyWith({
    String? userName,
    bool? shuffle,
    RepeatMode? repeatMode,
    List<String>? recentSearches,
    ContentLanguage? contentLanguage,
  }) {
    return AppSettings(
      userName: userName ?? this.userName,
      shuffle: shuffle ?? this.shuffle,
      repeatMode: repeatMode ?? this.repeatMode,
      recentSearches: recentSearches ?? this.recentSearches,
      contentLanguage: contentLanguage ?? this.contentLanguage,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'userName': userName,
      'shuffle': shuffle,
      'repeatMode': repeatMode.name,
      'recentSearches': recentSearches,
      'contentLanguage': contentLanguage.name,
    };
  }

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final rawRecent = json['recentSearches'];
    final recentSearches = <String>[];
    if (rawRecent is List) {
      for (final value in rawRecent) {
        if (value is String && value.trim().isNotEmpty) {
          recentSearches.add(value);
        }
      }
    }

    return AppSettings(
      userName: json['userName'] as String? ?? '',
      shuffle: json['shuffle'] as bool? ?? false,
      repeatMode: RepeatMode.fromJson(json['repeatMode']),
      recentSearches: List.unmodifiable(recentSearches),
      contentLanguage: ContentLanguage.fromStorage(json['contentLanguage']),
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is AppSettings &&
            other.userName == userName &&
            other.shuffle == shuffle &&
            other.repeatMode == repeatMode &&
            other.contentLanguage == contentLanguage &&
            _listEquals(other.recentSearches, recentSearches);
  }

  @override
  int get hashCode => Object.hash(
    userName,
    shuffle,
    repeatMode,
    contentLanguage,
    Object.hashAll(recentSearches),
  );

  @override
  String toString() {
    return 'AppSettings(userName: $userName, shuffle: $shuffle, '
        'repeatMode: ${repeatMode.name}, '
        'contentLanguage: ${contentLanguage.name}, '
        'recentSearches: $recentSearches)';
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
