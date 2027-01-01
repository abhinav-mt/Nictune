import 'package:hive_ce/hive.dart';

import '../../domain/models/app_settings.dart';
import '../../domain/models/content_language.dart';
import '../../domain/repositories/settings_repository.dart';

/// Hive-backed implementation of [SettingsRepository].
class LocalSettingsRepository implements SettingsRepository {
  LocalSettingsRepository({required Box<dynamic> settingsBox})
    : _settingsBox = settingsBox;

  static const String _settingsKey = 'app_settings';

  final Box<dynamic> _settingsBox;

  @override
  Stream<AppSettings> watchSettings() async* {
    yield _read();
    yield* _settingsBox.watch(key: _settingsKey).map((_) => _read());
  }

  @override
  Future<AppSettings> getSettings() async {
    return _read();
  }

  @override
  AppSettings read() => _read();

  @override
  Future<void> save(AppSettings settings) async {
    await _settingsBox.put(_settingsKey, settings.toJson());
  }

  @override
  Future<void> setUserName(String userName) async {
    await save(_read().copyWith(userName: userName));
  }

  @override
  Future<void> setShuffle(bool shuffle) async {
    await save(_read().copyWith(shuffle: shuffle));
  }

  @override
  Future<void> setRepeatMode(RepeatMode repeatMode) async {
    await save(_read().copyWith(repeatMode: repeatMode));
  }

  @override
  Future<void> setContentLanguage(ContentLanguage language) async {
    await save(_read().copyWith(contentLanguage: language));
  }

  AppSettings _read() {
    final raw = _settingsBox.get(_settingsKey);
    if (raw is! Map) return const AppSettings();
    return AppSettings.fromJson(Map<String, dynamic>.from(raw));
  }
}
