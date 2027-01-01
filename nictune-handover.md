# Nictune: Project Handover

Working name: **Nictune**. A private, Spotify-style music streaming app built in Flutter. Streaming only. For personal use and a small group of friends (not a public release).

---

## 1. Goals and constraints

- Flutter mobile app (Android first; APK shared with friends)
- Music source: YouTube, accessed **directly from the app** (no custom backend, no external hosting)
- Phase 1: everything stored locally on the device
- Phase 2 (later): Google sign-in + cloud sync of playlists, likes and history
- Streaming only: **no downloads, no lyrics**
- Private use only. Do not publish to stores or monetize (see Risks)

---

## 2. Tech stack

| Area | Choice | Notes |
|---|---|---|
| Framework | Flutter (Dart) | Android first |
| Music source | `youtube_explode_dart` | Search, metadata, audio stream URLs, related videos. Runs on-device |
| Trending / charts | **To be verified** | `youtube_explode_dart` may not provide music charts. Evaluate a Dart YouTube Music package first. Fallback: curated search queries (e.g. "trending songs India") |
| Audio playback | `just_audio` | Audio-only streams, gapless queue |
| Background / lock screen | `audio_service` (or `just_audio_background`) | Notification + lock screen controls |
| State management | Riverpod | |
| Navigation | `go_router` | Bottom nav with 5 tabs, full-screen Now Playing |
| Local storage | Hive (or Isar) | Playlists, liked songs, history, queue state |
| Images | `cached_network_image` | Album art / thumbnails |
| Auth (phase 2) | `firebase_auth` + `google_sign_in` | Or Supabase Auth |
| Cloud DB (phase 2) | Cloud Firestore (or Supabase) | Sync playlists, likes, history |

### Architecture notes

- Put all playlist, likes and history access behind a **repository layer** (e.g. `PlaylistRepository`, `HistoryRepository`). Phase 1 implements it with local storage; Phase 2 swaps in the cloud implementation without UI changes.
- YouTube stream URLs **expire**. Never store them. Store the video ID and resolve a fresh stream URL right before playback.
- Separate layers: `data/` (YouTube service, storage), `domain/` (models, repositories), `presentation/` (screens, widgets, providers).

### Suggested folder structure

```
lib/
  core/        theme, constants, utils
  data/        youtube_service, local storage, repositories (impl)
  domain/      models (Song, Playlist), repository interfaces
  features/
    home/
    search/
    player/    now playing, mini player, queue
    library/   liked songs, playlists, playlist detail/edit
  app.dart
  main.dart
```

---

## 3. Features (v1 scope)

### Home
- Greeting ("Hi, <name>"), search icon, liked/heart icon, profile avatar
- Filter chips: All, New Release, Trending, Top
- "Curated & trending" featured card(s) (e.g. "Discover weekly") with play, and more buttons
- "Top daily playlists" list with "See all"
- Recommendations: built locally from the user's listening history and likes, using YouTube related songs. Simple, not Spotify-level
- YouTube trending music section

### Search
- Search field, results for songs (plus optionally playlists/artists)
- Tap result to play; long-press / menu to add to queue or playlist
- Recent searches stored locally

### Now Playing
- Large circular artwork, song title, artist
- Seek bar with elapsed and remaining time
- Controls: shuffle, previous, play/pause (large accent button), next, queue button
- Like (heart) button, back button
- **No lyrics** (artwork can be larger in the space the design reserves for lyrics)

### Mini player
- Persistent bar above the bottom nav while browsing: artwork, title, play/pause, tap to expand

### Queue (Spotify-style)
- View current queue and "next up"
- Add to queue, play next
- Reorder (drag), remove items
- Shuffle and repeat (off / all / one)

### Library ("My Music")
- Filter chips: All, Playlists, Liked Songs (**Downloads tab removed**)
- List rows: artwork, title, subtitle (e.g. "By <owner> · 24 Songs"), play button
- Create new playlist (name, optional cover)
- Edit playlist: rename, delete, add songs, remove songs, reorder
- Liked songs list

### System
- Background playback, lock screen / notification controls
- Handle errors: no network, unavailable video, expired stream (re-resolve and retry)
- Empty states (no playlists yet, no history yet)

### Out of scope (v1)
- Downloads / offline playback
- Lyrics
- Public release, ads, payments
- Social features

---

## 4. Design spec

Reference: provided UI mockup with 3 screens (Home, Now Playing, My Music). Dark theme with a lime accent and soft gradient/glassmorphism touches. Colors below are **approximations** from the mockup; adjust by eye.

### Visual language
- **Theme:** dark, near-black background (~`#14111A`), slightly purple-tinted
- **Accent:** lime green (~`#C8F169`), used for the active chip, play/pause button, active nav item, progress bar fill
- **Feature card color:** soft lavender/purple (~`#B79CF2`) for the "Discover weekly" card
- **Text:** white for primary, muted grey (~`#9A97A3`) for secondary
- **Surfaces:** dark grey chips and rounded containers (~`#26232D`)
- **Shapes:** heavily rounded corners (cards ~20-24px, chips fully rounded, album thumbnails ~14px radius)
- **Typography:** clean geometric sans (Plus Jakarta Sans or Poppins), bold headings, regular secondary text
- **Background effect:** colorful blurred gradient glow (purple, pink, lime) behind the top of Home and Now Playing; on Now Playing the album art's colors bleed into the background

### Screen 1: Home
- Top: circular avatar (left), search and heart icon buttons (right, circular dark buttons)
- Greeting "Hi, Samantha" (large, bold). Use the real user's name
- Horizontal chip row: **All** (active, lime fill, dark text), New Release, Trending, Top (dark chips)
- Section "Curated & trending": horizontally scrolling large rounded cards. Lavender card with title, short description, artist image on the right, dark circular play button, download-style and more icons (download icon can be dropped since there are no downloads)
- Section "Top daily playlists" with "See all" link. List rows: rounded square thumbnail, title, "By <artist> · 8 Songs", circular play button on the right
- Bottom nav: floating rounded pill with 5 icons, active item in a lime circle (Home, plus library/explore/etc.)

### Screen 2: Now Playing
- Top bar: back button (left), "Now Playing" title (center), heart (right)
- Blurred artwork-colored gradient background
- Large circular artwork in the center
- Title (bold, centered) and "Artist x Artist" below in muted text
- Seek bar: lime filled portion with a thumb, time stamps at left (elapsed) and right (remaining, negative)
- Control row: shuffle, previous, **large lime circle play/pause**, next, queue icon
- (Mockup shows lyrics between title and seek bar: **omit**)

### Screen 3: My Music
- Top bar: back button, "My Music" title, more (three dots)
- Chips: All (active), Playlists, Liked Songs (Downloads removed)
- Vertical list: thumbnail, title, "By <owner> · N Songs", circular dark play button
- Floating mini controls pill at the bottom (shuffle / play). Replace with the standard mini player + bottom nav

### Components to build once and reuse
`FilterChip`, `SongTile`, `PlaylistTile`, `FeaturedCard`, `CircularIconButton`, `AccentPlayButton`, `MiniPlayer`, `FloatingNavBar`, `SeekBar`, `GradientBackground`

---

## 5. Data models (local)

```
Song:      id (YouTube video ID), title, artist, thumbnailUrl, duration
Playlist:  id, name, coverUrl?, songIds[], createdAt, updatedAt
Liked:     songId, likedAt
History:   songId, playedAt
QueueState: songIds[], currentIndex, position (optional restore)
Settings:  userName, shuffle, repeatMode
```

---

## 6. Build order (suggested)

1. Project setup, theme, navigation shell (bottom nav, routes)
2. YouTube service: search + resolve audio stream
3. Playback: `just_audio`, Now Playing screen, mini player
4. Background playback + lock screen controls
5. Queue (add, play next, reorder, remove)
6. Library: liked songs, playlists (create, edit, add/remove)
7. Home: trending section, recommendations from history/likes
8. Polish: error states, empty states, loading skeletons
9. Phase 2: Google sign-in + cloud sync via the repository layer

---

## 7. Risks and open items

- **ToS risk:** accessing YouTube streams this way is unofficial and against YouTube's Terms of Service. Keep the project private, keep any repo private, and limit it to a few close friends. Do not publish or monetize.
- **Fragility:** YouTube changes can break the packages. Keep dependencies updatable and expect occasional fixes.
- **Trending music:** needs verification of which package can provide music charts (see Tech stack).
- **Recommendations:** limited to local history + related songs until accounts/cloud exist.
- **iOS:** sideloading is hard; target Android first.
- **Phase 2 data:** Google sign-in only identifies the user; syncing needs a cloud database (Firebase or Supabase).
