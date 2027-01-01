import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../domain/models/app_settings.dart';
import '../../domain/models/song.dart';

/// A read-only view of the playback queue.
@immutable
class QueueSnapshot {
  const QueueSnapshot({
    this.queue = const [],
    this.currentIndex = -1,
    this.shuffle = false,
    this.repeatMode = RepeatMode.off,
    this.autoplayIds = const {},
  });

  final List<Song> queue;
  final int currentIndex;
  final bool shuffle;
  final RepeatMode repeatMode;

  /// IDs of songs added by autoplay/radio rather than by the user.
  final Set<String> autoplayIds;

  Song? get currentSong {
    if (currentIndex < 0 || currentIndex >= queue.length) return null;
    return queue[currentIndex];
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is QueueSnapshot &&
            listEquals(other.queue, queue) &&
            other.currentIndex == currentIndex &&
            other.shuffle == shuffle &&
            other.repeatMode == repeatMode &&
            setEquals(other.autoplayIds, autoplayIds);
  }

  @override
  int get hashCode => Object.hash(
    Object.hashAll(queue),
    currentIndex,
    shuffle,
    repeatMode,
    Object.hashAllUnordered(autoplayIds),
  );
}

/// Pure queue model used by [AudioPlayerService].
///
/// It owns ordering, the current index, shuffle and repeat. It never resolves
/// streams and never stores URLs; the audio service only reads the current and
/// next songs from it.
class PlaybackQueue {
  PlaybackQueue({Random? random}) : _random = random ?? Random();

  final Random _random;

  /// The queue in its unshuffled order.
  final List<Song> _original = [];

  /// The queue in its current playback order.
  final List<Song> _order = [];

  /// IDs appended by autoplay/radio. Manual additions are not tagged.
  final Set<String> _autoplayIds = {};

  int _currentIndex = -1;
  bool _shuffle = false;
  RepeatMode _repeatMode = RepeatMode.off;

  List<Song> get songs => List.unmodifiable(_order);

  Set<String> get autoplayIds => Set.unmodifiable(_autoplayIds);

  int get currentIndex => _currentIndex;

  Song? get currentSong {
    if (_currentIndex < 0 || _currentIndex >= _order.length) return null;
    return _order[_currentIndex];
  }

  bool get shuffle => _shuffle;

  RepeatMode get repeatMode => _repeatMode;

  bool get isEmpty => _order.isEmpty;

  int get length => _order.length;

  QueueSnapshot get snapshot => QueueSnapshot(
    queue: List.unmodifiable(_order),
    currentIndex: _currentIndex,
    shuffle: _shuffle,
    repeatMode: _repeatMode,
    autoplayIds: Set.unmodifiable(_autoplayIds),
  );

  /// Empties the queue but keeps the shuffle and repeat preferences.
  void clear() {
    _original.clear();
    _order.clear();
    _autoplayIds.clear();
    _currentIndex = -1;
  }

  /// Replaces the queue and selects [startIndex].
  ///
  /// When shuffle is enabled the selected song stays first and the rest is
  /// shuffled.
  void setQueue(List<Song> songs, {int startIndex = 0, bool? shuffle}) {
    if (shuffle != null) _shuffle = shuffle;

    _original
      ..clear()
      ..addAll(songs);
    _order.clear();
    _autoplayIds.clear();

    if (songs.isEmpty) {
      _currentIndex = -1;
      return;
    }

    final index = startIndex.clamp(0, songs.length - 1);
    if (_shuffle) {
      final current = songs[index];
      final rest = <Song>[...songs]..removeAt(index);
      rest.shuffle(_random);
      _order
        ..add(current)
        ..addAll(rest);
      _currentIndex = 0;
    } else {
      _order.addAll(songs);
      _currentIndex = index;
    }
  }

  /// Restores a persisted queue without resolving anything.
  void restore(
    List<Song> songs, {
    required int currentIndex,
    required bool shuffle,
    required RepeatMode repeatMode,
  }) {
    _shuffle = shuffle;
    _repeatMode = repeatMode;
    setQueue(songs, startIndex: currentIndex);
  }

  /// Adds a song manually after the current song.
  ///
  /// Manual entries are kept ahead of the autoplay block so they play before
  /// the radio picks. When there is no autoplay block this simply appends.
  void addToQueue(Song song) {
    if (_order.isEmpty) {
      addAllToQueue([song]);
      return;
    }

    final searchFrom = (_currentIndex + 1).clamp(0, _order.length);
    var insertAt = -1;
    for (var i = searchFrom; i < _order.length; i++) {
      if (_autoplayIds.contains(_order[i].id)) {
        insertAt = i;
        break;
      }
    }

    if (insertAt < 0) {
      addAllToQueue([song]);
      return;
    }

    _insertSong(insertAt, song);
  }

  /// Appends [songs] after the last queue entry.
  ///
  /// Set [autoplay] for songs produced by radio/autoplay so the queue screen
  /// can label that block.
  void addAllToQueue(Iterable<Song> songs, {bool autoplay = false}) {
    var added = false;
    for (final song in songs) {
      _original.add(song);
      _order.add(song);
      if (autoplay) _autoplayIds.add(song.id);
      added = true;
    }
    if (added && _currentIndex < 0) _currentIndex = 0;
  }

  /// Inserts [song] at [index], used by the queue screen's Undo action.
  void insertAt(int index, Song song, {bool autoplay = false}) {
    if (_order.isEmpty) {
      setQueue([song], startIndex: 0);
      if (autoplay) _autoplayIds.add(song.id);
      return;
    }

    final at = index.clamp(0, _order.length);
    _insertSong(at, song, autoplay: autoplay);
  }

  void _insertSong(int index, Song song, {bool autoplay = false}) {
    _order.insert(index, song);
    if (autoplay) _autoplayIds.add(song.id);

    if (_shuffle) {
      _original.add(song);
    } else {
      _original
        ..clear()
        ..addAll(_order);
    }

    if (_currentIndex >= index) _currentIndex++;
  }

  /// Selects [index] and returns its song, used when tapping a queue entry.
  Song? jumpTo(int index) {
    if (index < 0 || index >= _order.length) return null;
    _currentIndex = index;
    return currentSong;
  }

  /// Removes every song after the current one, keeping playback in place.
  void clearUpcoming() {
    if (_currentIndex < 0) {
      clear();
      return;
    }
    if (_currentIndex >= _order.length - 1) return;

    _order.removeRange(_currentIndex + 1, _order.length);
    final kept = _order.map((song) => song.id).toSet();
    _original.removeWhere((song) => !kept.contains(song.id));
    _autoplayIds.removeWhere((id) => !kept.contains(id));
  }

  /// Inserts [song] immediately after the current song.
  void playNext(Song song) {
    if (_order.isEmpty) {
      addToQueue(song);
      return;
    }

    final insertAt = (_currentIndex + 1).clamp(0, _order.length);
    _order.insert(insertAt, song);

    final current = currentSong;
    final originalIndex = current == null ? -1 : _original.indexOf(current);
    if (originalIndex >= 0) {
      _original.insert(originalIndex + 1, song);
    } else {
      _original.add(song);
    }
  }

  /// Removes the entry at [index] and keeps the current song selected.
  ///
  /// When the current song itself is removed, the following song becomes
  /// current (or the previous one when the removed song was last).
  Song? removeAt(int index) {
    if (index < 0 || index >= _order.length) {
      throw RangeError.index(index, _order, 'index');
    }

    final removed = _order.removeAt(index);
    final originalIndex = _original.indexOf(removed);
    if (originalIndex >= 0) _original.removeAt(originalIndex);
    if (!_order.any((song) => song.id == removed.id)) {
      _autoplayIds.remove(removed.id);
    }

    if (_order.isEmpty) {
      _currentIndex = -1;
      return removed;
    }

    if (index < _currentIndex) {
      _currentIndex--;
    } else if (index == _currentIndex && _currentIndex >= _order.length) {
      _currentIndex = _order.length - 1;
    }

    return removed;
  }

  /// Moves an entry, keeping the same song current.
  void reorder(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _order.length) {
      throw RangeError.index(oldIndex, _order, 'oldIndex');
    }
    if (newIndex < 0 || newIndex >= _order.length) {
      throw RangeError.index(newIndex, _order, 'newIndex');
    }

    final current = currentSong;
    final song = _order.removeAt(oldIndex);
    _order.insert(newIndex, song);

    // Reordering while shuffled is a temporary view; turning shuffle off
    // restores the original order.
    if (!_shuffle) {
      _original
        ..clear()
        ..addAll(_order);
    }

    _currentIndex = current == null ? -1 : _order.indexOf(current);
  }

  /// Enables or disables shuffle while keeping the current song selected.
  void setShuffle(bool enabled) {
    if (_shuffle == enabled) return;
    if (_order.isEmpty) {
      _shuffle = enabled;
      return;
    }

    final current = currentSong;
    _shuffle = enabled;

    if (enabled) {
      _original
        ..clear()
        ..addAll(_order);
      final rest = <Song>[..._order]..removeAt(_currentIndex);
      rest.shuffle(_random);
      _order
        ..clear()
        ..add(current!)
        ..addAll(rest);
      _currentIndex = 0;
    } else {
      _order
        ..clear()
        ..addAll(_original);
      _currentIndex = current == null ? -1 : _order.indexOf(current);
      if (_currentIndex < 0 && _order.isNotEmpty) _currentIndex = 0;
    }
  }

  void setRepeatMode(RepeatMode repeatMode) {
    _repeatMode = repeatMode;
  }

  /// Advances for a manual next action.
  ///
  /// Returns `null` at the end when repeat is off, which tells the audio
  /// service to perform the Task 10 full teardown.
  Song? next() {
    if (_order.isEmpty) return null;
    if (_currentIndex < _order.length - 1) {
      _currentIndex++;
      return currentSong;
    }
    if (_repeatMode == RepeatMode.all) {
      _currentIndex = 0;
      return currentSong;
    }
    return null;
  }

  /// Goes back for a manual previous action.
  ///
  /// Returns `null` at the start when repeat is off; the audio service then
  /// restarts the current song.
  Song? previous() {
    if (_order.isEmpty) return null;
    if (_currentIndex > 0) {
      _currentIndex--;
      return currentSong;
    }
    if (_repeatMode == RepeatMode.all) {
      _currentIndex = _order.length - 1;
      return currentSong;
    }
    return null;
  }

  /// Advances when the current song finishes.
  ///
  /// Repeat-one returns the current song, repeat-all wraps, and repeat-off
  /// returns `null` after the last song.
  Song? nextAuto() {
    if (_order.isEmpty) return null;
    if (_repeatMode == RepeatMode.one) return currentSong;
    return next();
  }

  /// Peeks at the song [nextAuto] would select without changing the index.
  Song? peekNextAuto() {
    if (_order.isEmpty) return null;
    if (_repeatMode == RepeatMode.one) return currentSong;
    if (_currentIndex < _order.length - 1) return _order[_currentIndex + 1];
    if (_repeatMode == RepeatMode.all) return _order.first;
    return null;
  }

  /// Removes the current song after it failed to load and moves forward.
  ///
  /// Returns `null` when there is no next song, which tells the audio service
  /// to stop. This keeps a broken entry from stalling the queue and avoids
  /// retrying it forever.
  Song? skipCurrent() {
    if (_order.isEmpty) return null;

    final index = _currentIndex;
    final removed = _order.removeAt(index);
    final originalIndex = _original.indexOf(removed);
    if (originalIndex >= 0) _original.removeAt(originalIndex);
    if (!_order.any((song) => song.id == removed.id)) {
      _autoplayIds.remove(removed.id);
    }

    if (_order.isEmpty) {
      _currentIndex = -1;
      return null;
    }

    if (index < _order.length) {
      _currentIndex = index;
      return currentSong;
    }

    if (_repeatMode == RepeatMode.all) {
      _currentIndex = 0;
      return currentSong;
    }

    _currentIndex = _order.length - 1;
    return null;
  }
}
