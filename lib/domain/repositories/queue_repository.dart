import '../models/queue_state.dart';

/// Persistence contract for the playback queue.
abstract interface class QueueRepository {
  /// Loads the last saved queue, or `null` when nothing has been saved.
  Future<QueueState?> load();

  /// Saves the queue so it can be restored on the next app start.
  Future<void> save(QueueState state);

  /// Removes the saved queue.
  Future<void> clear();
}
