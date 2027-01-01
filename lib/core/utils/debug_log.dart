import 'package:flutter/foundation.dart';

/// Prints diagnostics in debug builds only.
///
/// Use this for the verbose radio, recommendation and feed traces so release
/// builds stay quiet while development keeps its useful logs.
void debugLog(String message) {
  if (kDebugMode) debugPrint(message);
}

/// Startup elapsed-time trace printed through [debugPrint].
///
/// Intentionally independent of [kDebugMode] so release builds can be measured
/// on-device (`flutter run --release` / `adb logcat`). It only prints a handful
/// of one-line stage timestamps during launch.
///
/// Lives beside [debugLog] so any startup stage can report a number relative
/// to the same origin without threading a stopwatch through providers.
abstract final class StartupTimings {
  static final Stopwatch _sinceStart = Stopwatch()..start();

  static int get elapsedMs => _sinceStart.elapsedMilliseconds;

  static void log(String message) {
    debugPrint('[Startup] +${elapsedMs}ms $message');
  }
}
