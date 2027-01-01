# Nictune: Task Split (one prompt per subtask)

Companion to `nictune-handover.md` (keep both in the project root).

## How to use

1. Paste the **Project rules** block into Antigravity once (as a workspace rule or at the start of the session).
2. Run **one task prompt at a time**, in order.
3. After each task: run the app, test the "Done when" check, then commit to git before moving on.
4. If a task fails, fix it before starting the next one. Never stack tasks.

## Project rules (paste once)

```
You are building Nictune, a private Flutter music streaming app (Android only).
Always read nictune-handover.md first; it is the source of truth for stack, features and design.

Rules for every task:
- Do ONLY the task I give you. Do not build features from other tasks.
- Follow the folder structure and layer separation in the handover (core / data / domain / features / shared).
- UI code never talks to YouTube or storage directly; it goes through providers and repositories.
- Never store YouTube stream URLs; store video IDs and resolve fresh URLs before playback.
- Use Riverpod for state, go_router for navigation.
- Match the design spec (colors, rounded shapes, Plus Jakarta Sans, lime accent).
- No downloads, no lyrics.
- When done: run flutter analyze, fix all issues, confirm the app builds and launches, and summarize what you created in a few lines.
```

## Task list

- [ ] 1. Project setup + theme
- [ ] 2. Navigation shell + reusable widgets
- [ ] 3. Domain models + repository interfaces
- [ ] 4. Local storage + local repositories
- [ ] 5. YouTube service (search + stream resolve)
- [ ] 6. Trending source check
- [ ] 7. Basic audio playback
- [ ] 8. Player state + mini player
- [ ] 9. Now Playing screen
- [ ] 10. Background playback + lock screen controls
- [ ] 11. Queue logic
- [ ] 12. Queue screen
- [ ] 13. Search screen
- [ ] 14. Liked songs
- [ ] 15. Playlists: list + create
- [ ] 16. Playlist detail + editing + add-to-playlist
- [ ] 17. Home: layout + trending
- [ ] 18. Home: recommendations + user name
- [ ] 19. Polish: errors, empty states, loading
- [ ] 20. Build the APK
- [ ] 21. Phase 2a: Google sign-in
- [ ] 22. Phase 2b: Cloud sync

---

## Task 1: Project setup + theme

**Done when:** app launches with a dark purple-black screen and correct fonts.

```
Task 1: Project setup + theme.

Create a new Flutter project called nictune (Android only) in this folder. Create the folder structure from section 2 of nictune-handover.md (core, data, domain, features, shared/widgets) with empty placeholder files where needed.

Add dependencies: flutter_riverpod, go_router, cached_network_image, google_fonts.

Create core/theme with app_colors, app_text_styles and app_theme using the colors, shapes and Plus Jakarta Sans typography from the Design spec section. Dark theme only.

Wrap the app in a ProviderScope. main.dart shows a simple placeholder screen using the theme.

Do not build navigation or any features.
```

## Task 2: Navigation shell + reusable widgets

**Done when:** you can tap between 5 placeholder tabs using the floating pill nav.

```
Task 2: Navigation shell + reusable widgets.

Set up go_router with a shell route and a floating rounded pill bottom nav with 5 tabs: Home, Search, Library, Liked, Profile. The active icon sits in a lime circle. Each tab shows a simple placeholder screen with its name. Leave room above the nav bar for a mini player later.

In shared/widgets create: FilterChip (active = lime fill with dark text, inactive = dark surface), CircularIconButton, AccentPlayButton (lime circle), GradientBackground (blurred purple/pink/lime glow), FloatingNavBar.

Show a demo of the widgets on the Home placeholder so I can check them visually.

Do not build any real features.
```

## Task 3: Domain models + repository interfaces

**Done when:** project compiles; models and interfaces exist with no UI changes.

```
Task 3: Domain models + repository interfaces.

In domain/models create Song (id = YouTube video ID, title, artist, thumbnailUrl, duration), Playlist (id, name, coverUrl optional, songIds, createdAt, updatedAt), and QueueState (songIds, currentIndex, position). Include toJson/fromJson.

In domain/repositories create abstract interfaces: PlaylistRepository, LikesRepository, HistoryRepository, with the methods needed for the v1 features in the handover (create/rename/delete playlist, add/remove/reorder songs, like/unlike, list liked, add history entry, list recent history).

Songs must be stored with enough metadata to display without re-fetching from YouTube.

No UI and no implementations yet.
```

## Task 4: Local storage + local repositories

**Done when:** a quick test (or debug button) can create a playlist, like a song, restart the app, and the data is still there.

```
Task 4: Local storage + local repositories.

Add Hive (hive_ce or hive plus hive_flutter) and set it up in data/storage. Implement local_playlist_repository, local_likes_repository and local_history_repository in data/repositories, implementing the interfaces from domain/repositories.

Expose them through Riverpod providers so the UI only depends on the interfaces. Also store simple settings (userName, shuffle, repeatMode).

Add a temporary debug screen or button (clearly marked, easy to delete) that proves data persists after an app restart.

No real UI yet.
```

## Task 5: YouTube service (search + stream resolve)

**Done when:** a debug screen can search a song name and print results with titles and thumbnails, and resolve an audio stream URL for one result.

```
Task 5: YouTube service.

Add youtube_explode_dart. In data/youtube create youtube_service with:
- search(query) returning a list of Song
- resolveAudioStream(videoId) returning a fresh audio-only stream URL (best quality audio)
- getRelated(videoId) returning related songs

Handle errors (no network, unavailable or age-restricted video) with clear custom exceptions. Expose the service through a Riverpod provider.

Add a temporary debug screen (clearly marked, easy to delete) to test search and stream resolving.

Do not store stream URLs anywhere. Do not build playback yet.
```

## Task 6: Trending source check

**Done when:** you have a clear answer on how Home will get trending music.

```
Task 6: Trending source check (research only, minimal code).

The handover says it is unverified how we get YouTube trending music. Investigate and report:
1. Whether youtube_explode_dart can provide trending or music charts.
2. Whether a Dart YouTube Music package exists that is maintained and can provide charts, home sections and music-only search. Compare it briefly with youtube_explode_dart.
3. The fallback: curated search queries (for example "trending songs India", "new releases") through our existing search.

Recommend one approach with pros and cons. Add a short method to youtube_service for the chosen approach (getTrending) and test it in the debug screen. Do not touch any UI beyond the debug screen.
```

## Task 7: Basic audio playback

**Done when:** tapping a search result on the debug screen plays the song through the speaker.

```
Task 7: Basic audio playback.

Add just_audio. In data/audio create an audio handler/service wrapping the player. It should: play a Song (resolve a fresh stream URL right before playing), pause, resume, seek, stop, and expose streams for position, duration, and playing state.

If the stream fails or expires, re-resolve the URL once and retry before showing an error.

Test it on the existing debug screen: tapping a search result plays it. No new UI, no mini player yet.
```

## Task 8: Player state + mini player

**Done when:** playing a song shows a persistent mini player above the nav bar on every tab.

```
Task 8: Player state + mini player.

Create player_provider (Riverpod) exposing the current song, playing state, position and duration from the audio service.

Build MiniPlayer in features/player: artwork, title, artist, play/pause. It sits above the floating nav bar on every tab and only shows when a song is loaded. Include a thin progress indicator. Tapping it will open Now Playing later (leave a TODO route for now).

Style it with the design spec (dark rounded surface, lime play button).
```

## Task 9: Now Playing screen

**Done when:** tapping the mini player opens a full-screen player that matches the design.

```
Task 9: Now Playing screen.

Build now_playing_screen as a full-screen route opened from the mini player, following Screen 2 in the handover design spec:
- top bar with back button, "Now Playing" title, heart button (not wired yet)
- blurred gradient background taken from the artwork colors
- large circular artwork (make it larger since there are no lyrics)
- title and artist below
- SeekBar widget with elapsed time on the left and remaining time on the right
- controls row: shuffle, previous, large lime play/pause, next, queue icon (shuffle/prev/next/queue can be visual placeholders for now)

Create the reusable SeekBar in shared/widgets. Play/pause and seeking must work.
```

## Task 10: Background playback + lock screen controls

**Done when:** music keeps playing with the screen off, and notification and lock screen controls work.

```
Task 10: Background playback + lock screen controls.

Add audio_service (or just_audio_background) and integrate it with the existing audio service so playback continues in the background and when the screen locks.

Show a media notification with artwork, title, artist, and play/pause/next/previous controls. Lock screen controls must work. Update the Android manifest and permissions (foreground service, wake lock, notifications) correctly.

Handle audio focus (pause when a call comes in) and headphone unplug.

Test steps to report back: lock the screen while playing, and use the notification buttons.
```

## Task 11: Queue logic

**Done when:** you can queue several songs and next/previous/shuffle/repeat behave correctly.

```
Task 11: Queue logic (no UI yet).

Implement queue support in the audio layer and player_provider:
- play a song with a list as context (tapping a song in a list queues the rest)
- add to queue, play next
- remove item, reorder item
- next / previous, auto-advance when a song ends
- shuffle on/off and repeat off / all / one
- persist the queue state (songIds, currentIndex) locally so it restores on app start

Resolve stream URLs lazily (current and next song only), never for the whole queue. Wire the shuffle, previous, next buttons on Now Playing to this logic.
```

## Task 12: Queue screen

**Done when:** the queue icon on Now Playing opens a Spotify-style queue you can edit.

```
Task 12: Queue screen.

Build queue_screen opened from the queue icon on Now Playing (bottom sheet or full screen). Show "Now playing" and "Next up". Support drag to reorder, swipe or button to remove, tap to jump to a song, and repeat/shuffle toggles.

Use the SongTile widget (create it in shared/widgets if missing). Style it according to the design spec. Add an empty state for an empty queue.
```

## Task 13: Search screen

**Done when:** you can search, tap to play, and use the song menu.

```
Task 13: Search screen.

Build search_screen and search_provider using youtube_service. Include: search field with debounce, results list using SongTile, loading and error states, and recent searches stored locally (tap to reuse, clear all).

Tapping a result plays it with the results as queue context. Add a menu on each result (long-press or three dots) with: Play next, Add to queue. ("Add to playlist" comes later.)
```

## Task 14: Liked songs

**Done when:** you can like songs from anywhere, and see them under Liked.

```
Task 14: Liked songs.

Wire the heart button on Now Playing and the song menu to likes_repository. Build the Liked tab screen listing liked songs (SongTile, play button, play all, shuffle). Liking must update instantly everywhere (use Riverpod). Add an empty state.
```

## Task 15: Playlists: list + create

**Done when:** you can create a playlist and see it in My Music.

```
Task 15: Playlists: list + create.

Build library_screen following Screen 3 of the design spec: top bar, filter chips All / Playlists / Liked Songs (no Downloads), and the vertical list of PlaylistTile (thumbnail, title, "By <name> · N Songs", circular play button).

Add a "Create new playlist" button that opens create_playlist_sheet (name, optional cover). Uses playlist_repository. Add an empty state for no playlists yet.
```

## Task 16: Playlist detail + editing + add-to-playlist

**Done when:** you can add a song to a playlist from anywhere, then edit the playlist.

```
Task 16: Playlist detail + editing + add-to-playlist.

Build playlist_detail_screen: header with cover and name, play and shuffle buttons, song list. Build edit options: rename, delete (with confirmation), remove songs, reorder songs by drag, and add songs (via a search picker).

Add "Add to playlist" to the song menu everywhere (search results, queue, Now Playing, liked songs). It opens a sheet listing playlists plus a "New playlist" option.
```

## Task 17: Home: layout + trending

**Done when:** Home looks like Screen 1 and shows real trending music.

```
Task 17: Home: layout + trending.

Build home_screen following Screen 1 of the design spec: GradientBackground glow at the top, avatar, search and heart icon buttons, greeting, filter chips (All, New Release, Trending, Top), "Curated & trending" horizontal FeaturedCard list (lavender card with play and more buttons, no download icon), and a "Top daily playlists" list with "See all".

Fill the trending and new release content using the getTrending approach chosen in Task 6. Chips filter the content. Add loading skeletons and a retry on error. Tapping a play button plays it with the list as queue context.
```

## Task 18: Home: recommendations + user name

**Done when:** after listening to a few songs, Home shows a "Recommended for you" section; the greeting uses your name.

```
Task 18: Home: recommendations + user name.

1. First launch: ask for the user's name once (simple screen or dialog), save it in settings, and use it in the Home greeting. Make it editable from the Profile tab.
2. Record every played song in history_repository.
3. Add a "Recommended for you" section on Home: take recent history and liked songs, fetch related songs with getRelated, remove duplicates and already-played songs, and show them. If there is no history yet, show a friendly empty state or fall back to trending.

Keep it simple; no complex algorithm.
```

## Task 19: Polish: errors, empty states, loading

**Done when:** nothing in the app shows a blank screen or crashes when offline.

```
Task 19: Polish.

Go through every screen and make sure there are: loading skeletons, empty states, and error states with a retry button (no network, video unavailable, expired stream). Show a snackbar and auto-skip when a queued song is unavailable.

Check the app when offline, when a song fails to load, and when the app is killed and reopened (queue restores). Fix visual inconsistencies against the design spec. Add the app icon and name "Nictune".
```

## Task 20: Build the APK

**Done when:** you have an APK that installs and works on a friend's phone.

```
Task 20: Build the APK.

Prepare the app for sharing: set the package name and app name, add a launcher icon, make sure the Android manifest has the internet permission and the foreground service settings, and enable release signing with a local keystore (explain where it is stored and tell me to back it up).

Build a release APK, tell me where the file is, and list steps to install it on another phone.
```

## Task 21: Phase 2a: Google sign-in

**Done when:** you can sign in with Google and see your name and photo. Do this only after the local app is stable.

```
Task 21: Phase 2a: Google sign-in.

Add Firebase to the project and implement Google sign-in with firebase_auth and google_sign_in. Walk me through the Firebase console steps I must do manually (SHA-1, google-services.json).

Show the account name and photo in the Profile tab and Home avatar, with sign-in / sign-out. The app must still work fully when signed out (local-only mode).
```

## Task 22: Phase 2b: Cloud sync

**Done when:** playlists, likes and history follow you to a second phone after signing in.

```
Task 22: Phase 2b: Cloud sync.

Using Cloud Firestore, implement cloud versions of playlist_repository, likes_repository and history_repository. Do NOT change any UI code; only swap the repository implementations by sign-in state.

On first sign-in, merge the existing local data into the cloud account (no duplicates). Add Firestore security rules so each user can read and write only their own data. Keep local data as an offline cache.
```
