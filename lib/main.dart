import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import 'app.dart';
import 'core/providers/audio_providers.dart';
import 'core/theme/app_colors.dart';
import 'core/utils/debug_log.dart';
import 'core/utils/startup_gate.dart';
import 'data/audio/nictune_audio_handler.dart';
import 'data/storage/hive_storage.dart';

Future<void> main() async {
  StartupTimings.log('main-start');
  // just_audio's proxy handler is asynchronous. If it ever throws after
  // headers were sent, catch it here so a failed upstream response cannot take
  // the app down.
  await runZonedGuarded<Future<void>>(_startApp, (error, stackTrace) {
    debugPrint(
      'Unhandled async playback error (kept alive): '
      '$error\n$stackTrace',
    );
  });
}

Future<void> _startApp() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Only settings are needed for routing and the first Home build. Every other
  // Hive box opens lazily or during the post-frame warm-up.
  final hiveWatch = Stopwatch()..start();
  await initHive();
  StartupTimings.log('hive-init(settings) ${hiveWatch.elapsedMilliseconds}ms');

  // One container and one set of providers for the whole app. The shared
  // YoutubeService (and its single YouTube HTTP client) is created by
  // youtubeServiceProvider and reused by Home, Search and playback.
  final container = ProviderContainer();

  // Home/recommendation network work waits for this gate so the first frame is
  // never held up by network calls.
  StartupGate.armAfterFirstFrame();

  final runAppWatch = Stopwatch()..start();
  runApp(
    UncontrolledProviderScope(container: container, child: const NictuneApp()),
  );
  StartupTimings.log('run-app-called ${runAppWatch.elapsedMilliseconds}ms');

  WidgetsBinding.instance.addPostFrameCallback((_) {
    StartupTimings.log('first-frame');

    // The platform audio handler is initialized only after the first frame is
    // visible, in parallel with Hive warm-up and the permission prompt.
    final audioWatch = Stopwatch()..start();
    unawaited(_initAudioService(container, audioWatch));

    // Open the remaining boxes in the background so first use is instant.
    unawaited(
      warmHiveBoxes().then(
        (_) => StartupTimings.log('hive-warm-done'),
        onError: (Object error, StackTrace stackTrace) {
          debugPrint('Hive warm-up failed: $error\n$stackTrace');
        },
      ),
    );

    // Ask after the first frame so the system permission dialog has a visible
    // activity to attach to.
    unawaited(_requestNotificationPermission());
  });
}

Future<void> _initAudioService(
  ProviderContainer container,
  Stopwatch audioWatch,
) async {
  try {
    final audioHandler = await AudioService.init(
      builder: () =>
          NictuneAudioHandler(container.read(audioPlayerServiceProvider)),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.nictune.nictune.playback',
        androidNotificationChannelName: 'Playback',
        androidNotificationChannelDescription: 'Nictune playback controls',
        androidNotificationIcon: 'drawable/ic_notification',
        notificationColor: AppColors.background,
        androidStopForegroundOnPause: true,
        androidNotificationOngoing: false,
      ),
    );
    StartupTimings.log(
      'audio-service-init ${audioWatch.elapsedMilliseconds}ms',
    );

    // Safety net: if the Flutter view is detached (for example when the task is
    // removed from recents), make sure playback and the media session are fully
    // torn down even if onTaskRemoved is not delivered.
    WidgetsBinding.instance.addObserver(_AudioLifecycleObserver(audioHandler));
  } catch (error, stackTrace) {
    debugPrint('Audio service init failed: $error\n$stackTrace');
  }
}

/// Android 13+ requires a runtime permission before the media notification can
/// be shown.
Future<void> _requestNotificationPermission() async {
  if (defaultTargetPlatform != TargetPlatform.android) return;

  try {
    final status = await Permission.notification.status;
    if (!status.isGranted) {
      await Permission.notification.request();
    }
  } catch (error, stackTrace) {
    debugPrint('Notification permission request failed: $error\n$stackTrace');
  }
}

/// Stops playback when the Flutter view is detached from the engine. Merely
/// backgrounding the app (home button, lock screen, recents) does not detach,
/// so playback keeps running in those cases.
class _AudioLifecycleObserver extends WidgetsBindingObserver {
  _AudioLifecycleObserver(this._handler);

  final AudioHandler _handler;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      unawaited(_handler.stop());
    }
  }
}
