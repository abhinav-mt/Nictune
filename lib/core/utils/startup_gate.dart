import 'dart:async';

import 'package:flutter/widgets.dart';

/// Holds background/network work until the first Flutter frame is visible.
///
/// Only armed by `main()` so unit tests that never pump frames are unaffected.
abstract final class StartupGate {
  static bool _armed = false;
  static final Completer<void> _firstFrame = Completer<void>();

  /// True when running inside the real app after [armAfterFirstFrame].
  static bool get isArmed => _armed;

  /// Arms the gate and completes it after the next frame finishes.
  static void armAfterFirstFrame() {
    _armed = true;
    if (_firstFrame.isCompleted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_firstFrame.isCompleted) _firstFrame.complete();
    });
  }

  /// Resolves after the first frame in the real app, or immediately in tests.
  static Future<void> get firstFrameOrImmediate =>
      _armed ? _firstFrame.future : Future<void>.value();
}
