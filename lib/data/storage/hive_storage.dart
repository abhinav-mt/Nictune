import 'package:hive_ce_flutter/hive_flutter.dart';

/// Names of the Hive boxes used by the app.
abstract final class HiveBoxes {
  static const String songs = 'songs';
  static const String playlists = 'playlists';
  static const String likes = 'likes';
  static const String history = 'history';
  static const String queue = 'queue';
  static const String settings = 'settings';
  static const String homeCache = 'home_cache';
  static const String channelLanguages = 'channel_languages';

  static const List<String> all = [
    songs,
    playlists,
    likes,
    history,
    queue,
    settings,
    homeCache,
    channelLanguages,
  ];
}

/// Boxes that must be available before the first screen is built.
///
/// Everything else is opened lazily on first use or warmed in the background
/// after the first frame so startup is not held up by unrelated storage.
const List<String> _startupBoxes = [HiveBoxes.settings];

final Map<String, Future<Box<dynamic>>> _openingBoxes = {};

/// Initializes Hive and opens only the boxes needed for the first frame.
///
/// Call this after [WidgetsFlutterBinding.ensureInitialized] and before
/// `runApp`.
Future<void> initHive() async {
  await Hive.initFlutter();
  for (final name in _startupBoxes) {
    await openHiveBox(name);
  }
}

/// Opens [name] lazily and de-duplicates concurrent opens of the same box.
///
/// Returns the already-open box when another caller opened it first. A failed
/// open is removed from the in-flight cache so a later attempt can retry.
Future<Box<dynamic>> openHiveBox(String name) {
  if (Hive.isBoxOpen(name)) {
    return Future<Box<dynamic>>.value(Hive.box<dynamic>(name));
  }
  final pending = _openingBoxes[name];
  if (pending != null) return pending;

  final opening = Future<Box<dynamic>>.sync(() => Hive.openBox<dynamic>(name));
  _openingBoxes[name] = opening;
  return opening.then(
    (box) {
      if (identical(_openingBoxes[name], opening)) {
        _openingBoxes.remove(name);
      }
      return box;
    },
    onError: (Object error, StackTrace stackTrace) {
      if (identical(_openingBoxes[name], opening)) {
        _openingBoxes.remove(name);
      }
      Error.throwWithStackTrace(error, stackTrace);
    },
  );
}

/// Starts opening non-essential boxes in parallel after startup.
///
/// Repositories still call [openHiveBox] themselves, so this is only a
/// warm-up; concurrent calls share the same in-flight future.
Future<void> warmHiveBoxes() async {
  await Future.wait(
    HiveBoxes.all
        .where((name) => !_startupBoxes.contains(name))
        .map(openHiveBox),
  );
}

/// Returns an already-open box, or throws a clear error when [initHive] was
/// not called first.
Box<dynamic> hiveBox(String name) {
  if (!Hive.isBoxOpen(name)) {
    throw StateError('Hive box "$name" is not open. Call initHive() first.');
  }
  return Hive.box<dynamic>(name);
}
