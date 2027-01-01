import 'package:hive_ce/hive.dart';

import '../../domain/models/queue_state.dart';
import '../../domain/repositories/queue_repository.dart';
import '../storage/hive_storage.dart';

/// Hive-backed implementation of [QueueRepository].
class LocalQueueRepository implements QueueRepository {
  LocalQueueRepository({Box<dynamic>? queueBox, String? boxName})
    : assert(queueBox != null || boxName != null),
      _queueBox = queueBox,
      _boxName = boxName ?? HiveBoxes.queue;

  static const String _queueKey = 'queue_state';

  Box<dynamic>? _queueBox;
  final String _boxName;

  Future<Box<dynamic>> _box() async {
    final existing = _queueBox;
    if (existing != null) return existing;
    final opened = await openHiveBox(_boxName);
    _queueBox = opened;
    return opened;
  }

  @override
  Future<QueueState?> load() async {
    final raw = (await _box()).get(_queueKey);
    if (raw is! Map) return null;
    return QueueState.fromJson(Map<String, dynamic>.from(raw));
  }

  @override
  Future<void> save(QueueState state) async {
    await (await _box()).put(_queueKey, state.toJson());
  }

  @override
  Future<void> clear() async {
    await (await _box()).delete(_queueKey);
  }
}
