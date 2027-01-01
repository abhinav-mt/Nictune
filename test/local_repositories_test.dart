import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

import 'package:nictune/data/repositories/local_history_repository.dart';
import 'package:nictune/data/repositories/local_likes_repository.dart';
import 'package:nictune/data/repositories/local_playlist_repository.dart';
import 'package:nictune/data/repositories/local_settings_repository.dart';
import 'package:nictune/data/storage/song_store.dart';
import 'package:nictune/domain/models/app_settings.dart';
import 'package:nictune/domain/models/song.dart';

void main() {
  test(
    'local repositories persist data across a box close and reopen',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'nictune_hive_test',
      );
      Hive.init(tempDir.path);

      try {
        var songBox = await Hive.openBox<dynamic>('test_songs');
        var playlistBox = await Hive.openBox<dynamic>('test_playlists');
        var likesBox = await Hive.openBox<dynamic>('test_likes');
        var historyBox = await Hive.openBox<dynamic>('test_history');
        var settingsBox = await Hive.openBox<dynamic>('test_settings');

        const first = Song(
          id: 'song-one',
          title: 'First Song',
          artist: 'First Artist',
          thumbnailUrl: 'https://example.com/one.jpg',
          duration: Duration(seconds: 123),
        );
        const second = Song(
          id: 'song-two',
          title: 'Second Song',
          artist: 'Second Artist',
          thumbnailUrl: 'https://example.com/two.jpg',
          duration: Duration(seconds: 234),
        );

        var songStore = SongStore(songBox);
        var playlists = LocalPlaylistRepository(
          playlistBox: playlistBox,
          songStore: songStore,
        );
        var likes = LocalLikesRepository(
          likesBox: likesBox,
          songStore: songStore,
        );
        var history = LocalHistoryRepository(
          historyBox: historyBox,
          songStore: songStore,
        );
        var settings = LocalSettingsRepository(settingsBox: settingsBox);

        final playlist = await playlists.createPlaylist('Test playlist');
        await playlists.addSong(playlist.id, first);
        await likes.like(second);
        await history.addEntry(first);
        await Future<void>.delayed(const Duration(milliseconds: 2));
        await history.addEntry(second);
        await settings.setUserName('Sam');
        await settings.setShuffle(true);
        await settings.setRepeatMode(RepeatMode.all);

        await Future.wait([
          songBox.close(),
          playlistBox.close(),
          likesBox.close(),
          historyBox.close(),
          settingsBox.close(),
        ]);

        songBox = await Hive.openBox<dynamic>('test_songs');
        playlistBox = await Hive.openBox<dynamic>('test_playlists');
        likesBox = await Hive.openBox<dynamic>('test_likes');
        historyBox = await Hive.openBox<dynamic>('test_history');
        settingsBox = await Hive.openBox<dynamic>('test_settings');

        songStore = SongStore(songBox);
        playlists = LocalPlaylistRepository(
          playlistBox: playlistBox,
          songStore: songStore,
        );
        likes = LocalLikesRepository(likesBox: likesBox, songStore: songStore);
        history = LocalHistoryRepository(
          historyBox: historyBox,
          songStore: songStore,
        );
        settings = LocalSettingsRepository(settingsBox: settingsBox);

        final storedPlaylist = await playlists.getPlaylist(playlist.id);
        expect(storedPlaylist?.name, 'Test playlist');
        expect(storedPlaylist?.songIds, [first.id]);

        final storedSongs = await playlists.getPlaylistSongs(playlist.id);
        expect(storedSongs.single.title, first.title);
        expect(storedSongs.single.artist, first.artist);
        expect(storedSongs.single.duration, first.duration);

        expect(await likes.isLiked(second.id), isTrue);
        expect((await likes.watchLikedSongs().first).single.id, second.id);

        final recent = await history.getRecent();
        expect(recent.map((song) => song.id), [second.id, first.id]);

        final storedSettings = await settings.getSettings();
        expect(storedSettings.userName, 'Sam');
        expect(storedSettings.shuffle, isTrue);
        expect(storedSettings.repeatMode, RepeatMode.all);
      } finally {
        await Hive.close();
        await tempDir.delete(recursive: true);
      }
    },
  );

  test(
    'local playlist repository adds, dedupes, reorders and deletes',
    () async {
      final tempDir = await Directory.systemTemp.createTemp('nictune_playlist');
      Hive.init(tempDir.path);

      try {
        final songBox = await Hive.openBox<dynamic>('edit_songs');
        final playlistBox = await Hive.openBox<dynamic>('edit_playlists');
        final repository = LocalPlaylistRepository(
          playlistBox: playlistBox,
          songStore: SongStore(songBox),
        );

        const first = Song(
          id: 'edit-one',
          title: 'First',
          artist: 'Artist',
          thumbnailUrl: '',
          duration: Duration(minutes: 2),
        );
        const second = Song(
          id: 'edit-two',
          title: 'Second',
          artist: 'Artist',
          thumbnailUrl: '',
          duration: Duration(minutes: 3),
        );

        final playlist = await repository.createPlaylist('Edit me');
        await repository.addSong(playlist.id, first);
        await repository.addSong(playlist.id, second);
        await repository.addSong(playlist.id, first);

        expect((await repository.getPlaylist(playlist.id))?.songIds, [
          first.id,
          second.id,
        ]);

        await repository.reorderSongs(playlist.id, 1, 0);
        expect((await repository.getPlaylist(playlist.id))?.songIds, [
          second.id,
          first.id,
        ]);

        await repository.removeSong(playlist.id, second.id);
        expect((await repository.getPlaylist(playlist.id))?.songIds, [
          first.id,
        ]);

        await repository.renamePlaylist(playlist.id, 'Renamed');
        await repository.setCover(playlist.id, '/covers/local.jpg');

        final updated = await repository.getPlaylist(playlist.id);
        expect(updated?.name, 'Renamed');
        expect(updated?.coverUrl, '/covers/local.jpg');

        await repository.deletePlaylist(playlist.id);
        expect(await repository.getPlaylist(playlist.id), isNull);
      } finally {
        await Hive.close();
        await tempDir.delete(recursive: true);
      }
    },
  );
}
