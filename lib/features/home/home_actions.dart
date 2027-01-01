import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/models/song.dart';
import '../player/player_provider.dart';

/// Whole-list actions offered by Home cards.
enum HomeListAction { playNext, addToQueue }

/// Plays [songs] as the queue context, starting at [index].
Future<void> playHomeList(
  WidgetRef ref,
  List<Song> songs, {
  int index = 0,
  bool shuffle = false,
}) async {
  if (songs.isEmpty) return;
  final safeIndex = index.clamp(0, songs.length - 1);
  final player = ref.read(playerProvider.notifier);
  if (shuffle) await player.setShuffle(true);
  await player.playSong(songs[safeIndex], context: songs, index: safeIndex);
}

/// Plays one song with related-song radio, used by single-song cards.
Future<void> playHomeSong(WidgetRef ref, Song song) {
  return ref
      .read(playerProvider.notifier)
      .playSong(song, autoplayRelated: true);
}

/// Applies a whole-list queue action.
Future<void> handleHomeListAction(
  WidgetRef ref,
  List<Song> songs,
  HomeListAction action,
) async {
  if (songs.isEmpty) return;
  final player = ref.read(playerProvider.notifier);
  final current = ref.read(playerProvider);

  switch (action) {
    case HomeListAction.playNext:
      if (current.queue.isEmpty ||
          current.song == null ||
          current.currentIndex < 0) {
        for (final song in songs) {
          await player.addToQueue(song);
        }
      } else {
        // Inserting in reverse keeps the list's original order.
        for (final song in songs.reversed) {
          await player.playNext(song);
        }
      }
    case HomeListAction.addToQueue:
      for (final song in songs) {
        await player.addToQueue(song);
      }
  }
}

/// Shows the Home family's compact floating snack bar.
void showHomeSnack(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message, maxLines: 1, overflow: TextOverflow.ellipsis),
        behavior: SnackBarBehavior.floating,
      ),
    );
}
