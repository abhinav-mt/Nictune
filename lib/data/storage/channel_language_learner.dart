import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/utils/debug_log.dart';
import '../../domain/models/content_language.dart';
import '../../domain/models/song.dart';
import 'hive_storage.dart';

/// Learns which language a channel mostly publishes from songs with a clear
/// language signal, and persists the small counts map in Hive.
///
/// A channel counts as language X once it has at least 3 signals for X and
/// those make up at least 80% of all its signals. The map is capped to roughly
/// 2000 channels.
class ChannelLanguageLearner implements ChannelLanguageLookup {
  ChannelLanguageLearner({
    String boxName = HiveBoxes.channelLanguages,
    bool persistent = true,
  }) : _boxName = boxName,
       _persistent = persistent;

  /// In-memory learner for tests and environments without Hive.
  factory ChannelLanguageLearner.inMemory() =>
      ChannelLanguageLearner(persistent: false);

  static const int minSignals = 3;
  static const double minShare = 0.8;
  static const int maxChannels = 2000;
  static const String _storageKey = 'channel_languages_v1';

  final String _boxName;
  final bool _persistent;
  final Map<String, Map<String, int>> _counts = {};
  Future<void>? _loading;
  bool _loaded = false;
  bool _disposed = false;
  Future<void> _persistChain = Future<void>.value();

  bool get isLoaded => _loaded;

  /// Loads persisted counts once. Never throws: without Hive the learner
  /// simply works in memory.
  Future<void> ensureLoaded() {
    if (_loaded) return Future<void>.value();
    if (!_persistent) {
      _loaded = true;
      return Future<void>.value();
    }
    return _loading ??= _load();
  }

  Future<void> _load() async {
    try {
      final box = await openHiveBox(_boxName);
      final raw = box.get(_storageKey);
      if (raw is String && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final channel = entry.key;
            final value = entry.value;
            if (channel is! String || value is! Map) continue;
            final counts = <String, int>{};
            for (final languageEntry in value.entries) {
              final name = languageEntry.key;
              final count = languageEntry.value;
              if (name is! String || count is! num || count <= 0) continue;
              counts[name] = count.toInt();
            }
            if (counts.isNotEmpty) {
              final key = _normalizeChannel(channel);
              final existing = _counts[key];
              if (existing == null) {
                _counts[key] = counts;
              } else {
                for (final entry in counts.entries) {
                  existing[entry.key] = (existing[entry.key] ?? 0) + entry.value;
                }
              }
            }
          }
        }
      }
      _trimToCap();
      _loaded = true;
      debugLog(
        'ChannelLanguageLearner loaded channels=${_counts.length}',
      );
    } catch (error) {
      _loaded = true;
      debugLog('ChannelLanguageLearner load skipped: $error');
    }
  }

  static String _normalizeChannel(String channel) {
    var lower = channel.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    const topicSuffix = ' - topic';
    if (lower.endsWith(topicSuffix)) {
      lower = lower
          .substring(0, lower.length - topicSuffix.length)
          .trim();
    }
    return lower;
  }

  /// Records a song seen on Home, in search results or in a radio batch.
  ///
  /// Only songs with a clear script or keyword signal are counted, and only
  /// for their channel (artist) field. Returns the learned language, if any.
  ContentLanguage? observe(Song song) {
    final channel = _normalizeChannel(song.artist);
    if (channel.isEmpty) return null;
    final signal = clearLanguageSignalForSong(song);
    if (signal == null) return null;

    final counts = _counts.putIfAbsent(channel, () => <String, int>{});
    final key = signal.name;
    counts[key] = (counts[key] ?? 0) + 1;
    _trimToCap();
    _schedulePersist();
    return learnedLanguageForChannel(channel);
  }

  void _trimToCap() {
    while (_counts.length > maxChannels) {
      String? evictKey;
      var evictTotal = 1 << 30;
      for (final entry in _counts.entries) {
        final total = entry.value.values.fold<int>(0, (sum, c) => sum + c);
        if (total < evictTotal) {
          evictTotal = total;
          evictKey = entry.key;
        }
      }
      if (evictKey == null) break;
      _counts.remove(evictKey);
    }
  }

  @override
  ContentLanguage? learnedLanguageForChannel(String channel) {
    final key = _normalizeChannel(channel);
    if (key.isEmpty) return null;
    final counts = _counts[key];
    if (counts == null || counts.isEmpty) return null;
    final total = counts.values.fold<int>(0, (sum, c) => sum + c);
    if (total <= 0) return null;
    for (final entry in counts.entries) {
      final count = entry.value;
      if (count < minSignals) continue;
      if (count * 100 < total * (minShare * 100).round()) continue;
      final language = contentLanguageFromName(entry.key);
      if (language != null) return language;
    }
    return null;
  }

  /// Raw signal counts for a channel, for diagnostics and tests.
  Map<String, int> countsForChannel(String channel) =>
      Map<String, int>.unmodifiable(_counts[_normalizeChannel(channel)] ?? {});

  void _schedulePersist() {
    if (!_persistent || _disposed) return;
    _persistChain = _persistChain.then((_) => _persist());
    unawaited(_persistChain.catchError((_) {}));
  }

  Future<void> _persist() async {
    if (_disposed) return;
    try {
      final box = await openHiveBox(_boxName);
      if (_disposed) return;
      await box.put(_storageKey, jsonEncode(_counts));
    } catch (error) {
      debugLog('ChannelLanguageLearner persist skipped: $error');
    }
  }

  /// Waits for pending persistence writes, for tests and shutdown.
  Future<void> flush() => _persistChain;

  void dispose() {
    _disposed = true;
  }

  @visibleForTesting
  void clearForTesting() {
    _counts.clear();
    _loaded = true;
  }
}
