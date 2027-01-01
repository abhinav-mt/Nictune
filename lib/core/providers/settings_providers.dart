import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/app_settings.dart';
import 'storage_providers.dart';

/// User settings, kept live so the library owner label stays current.
final settingsProvider = StreamProvider<AppSettings>((ref) {
  try {
    return ref.watch(settingsRepositoryProvider).watchSettings();
  } catch (error) {
    debugPrint('Settings storage unavailable: $error');
    return Stream.value(const AppSettings());
  }
});
