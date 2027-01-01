import '../models/app_settings.dart';
import '../models/content_language.dart';

/// Persistence contract for simple user settings.
abstract interface class SettingsRepository {
  /// Emits the current settings immediately, then whenever they change.
  Stream<AppSettings> watchSettings();

  Future<AppSettings> getSettings();

  /// Reads the current settings synchronously.
  ///
  /// Used at router start-up so the first route can be chosen without briefly
  /// rendering the wrong screen.
  AppSettings read();

  Future<void> save(AppSettings settings);

  Future<void> setUserName(String userName);

  Future<void> setShuffle(bool shuffle);

  Future<void> setRepeatMode(RepeatMode repeatMode);

  Future<void> setContentLanguage(ContentLanguage language);
}
