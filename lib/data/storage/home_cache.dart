import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../domain/models/content_language.dart';
import '../youtube/home_feed_service.dart';
import 'hive_storage.dart';

/// Stale-while-revalidate cache for the last loaded Home shelves.
///
/// Only public song metadata is stored (id, title, artist, thumbnail and
/// duration). Stream URLs are never part of Home shelves and are never cached.
abstract interface class HomeCacheStore {
  Future<List<HomeShelf>?> read(ContentLanguage language);

  Future<void> write(ContentLanguage language, List<HomeShelf> shelves);
}

class HiveHomeCacheStore implements HomeCacheStore {
  const HiveHomeCacheStore();

  static const String _keyPrefix = 'home_v1_';

  String _key(ContentLanguage language) => '$_keyPrefix${language.name}';

  @override
  Future<List<HomeShelf>?> read(ContentLanguage language) async {
    try {
      final box = await openHiveBox(HiveBoxes.homeCache);
      final raw = box.get(_key(language));
      if (raw is! String || raw.isEmpty) return null;

      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final shelvesRaw = decoded['shelves'];
      if (shelvesRaw is! List) return null;

      final shelves = <HomeShelf>[];
      for (final entry in shelvesRaw) {
        if (entry is! Map) continue;
        try {
          shelves.add(HomeShelf.fromJson(Map<String, dynamic>.from(entry)));
        } catch (error) {
          debugPrint('Home cache: skipping malformed shelf: $error');
        }
      }
      if (shelves.isEmpty) return null;
      return List<HomeShelf>.unmodifiable(shelves);
    } catch (error) {
      // Hive may not be initialized in widget tests; Home simply falls back to
      // the network path.
      debugPrint('Home cache read skipped: $error');
      return null;
    }
  }

  @override
  Future<void> write(ContentLanguage language, List<HomeShelf> shelves) async {
    if (shelves.isEmpty) return;
    try {
      final box = await openHiveBox(HiveBoxes.homeCache);
      await box.put(
        _key(language),
        jsonEncode({
          'shelves': shelves
              .map((shelf) => shelf.toJson())
              .toList(growable: false),
        }),
      );
    } catch (error) {
      debugPrint('Home cache write skipped: $error');
    }
  }
}
