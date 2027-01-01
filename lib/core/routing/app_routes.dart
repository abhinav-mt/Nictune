/// Route paths used across the app.
abstract final class AppRoutes {
  static const String home = '/home';
  static const String search = '/search';
  static const String library = '/library';
  static const String history = '/history';
  static const String liked = '/liked';

  /// Full-screen profile route opened from the Home avatar.
  static const String profile = '/profile';

  /// Content-language picker opened from Profile.
  static const String contentLanguage = '/profile/language';

  /// First-launch name capture, shown outside the tab shell.
  static const String welcome = '/welcome';

  /// Full-screen player route opened from the mini player.
  static const String nowPlaying = '/now-playing';

  /// Full-screen playback queue opened from Now Playing.
  static const String queue = '/queue';

  /// Playlist detail route. The real screen arrives in Task 16.
  static const String playlistDetailPattern = '/playlist/:id';

  static String playlistDetail(String id) => '/playlist/$id';

  /// Read-only Home section list, opened from a card or playlist row.
  static const String homeSectionPattern = '/home/section/:section';

  static String homeSection(String key) => '/home/section/$key';

  /// "Show all" grid for a Home shelf.
  static const String homeSeeAllPattern = '/home/shelf/:shelf';

  static String homeSeeAll(String key) => '/home/shelf/$key';

  static const List<String> tabRoutes = [
    home,
    search,
    library,
    history,
    liked,
  ];
}
