# Transfuse by Zedtel — iOS / iPadOS

SwiftUI app in the Zedtel visual identity (zedtel.ca).

- **Targets:** iPhone and iPad, iOS 26+ (native Liquid Glass: `glassEffect`, `GlassEffectContainer`, `.buttonStyle(.glass)`).
- **Look:** follows system light/dark. Light is the cream Zedtel site (cream `#fffdf7`, sand, ink `#1f332e`); dark is the cinematic Transfuse canvas tinted night green (`#071814`). Zedtel teal replaces the design's indigo accent, Zedtel gold marks eyebrow labels and highlights, Zedtel red is the LIVE colour. The video player and Sleep Mode are always dark.
- **Type:** Montserrat (bundled, SIL OFL — `Resources/Fonts/Montserrat-OFL.txt`), scaled with Dynamic Type.

## Build

```sh
brew install xcodegen
cd ios
xcodegen generate
open Transfuse.xcodeproj
```

CI (`.github/workflows/ios.yml`) generates the project and builds for the iOS Simulator on `macos-26` on every push that touches `ios/`. It then starts a real Diffuse server with recordings (`scripts/server-fixture.sh`) and runs `TransfuseTests` against it. The tests cover sign-in, scheduling with tuner conflicts, series, the live event stream, exports, and loading a recording's HLS in AVFoundation.

## Screens

Every screen in the design (turns 1a–19a) is built for iPhone and iPad:

| Area | Screens (design turn) | Where to find it |
| --- | --- | --- |
| Shell | Floating glass tab bar (iPhone; Books sits under Library), adaptable sidebar with lockup + profile (iPad), tab-bar mini player | — |
| Profiles | Who's watching? (13a/14a), PIN lock (14a), Manage / Switch profiles (13a), kids library "Riley's Zone" (14a) | Launch · Settings › Profiles · pick Riley |
| Home | Unified feed + Jump Back In (2a), On Now, From Your Audio, cross-media For You (10a) | Home |
| Library | Featured film, Movies, Continue Watching (1a) | Library |
| Live TV | iPhone list (1a), iPad Now & Next EPG (1a), program page with cast, details, episodes and Record Series (17a/19a), More Like This (17a), CBC channel hub (7a), channel lineup (17a), drag-to-reorder favourites (16a/17a) | Live (menu top-left) |
| DVR | Recordings + scheduled + storage meter (5a), conflict + manage storage (6a), storage providers (6a), Add NAS (7a), export (17a) | Live › menu › DVR |
| Multiview | 1 main + 4 PIP, tap to promote, speaker to hear, layouts, audio-follow / duck settings (17a–19a) | Live › menu · player › PiP |
| Player | Portrait (1a), landscape (2a), Time Warp for live (5a/6a), Smart Skip intro/ads/outro (8a), Audio & Subtitles with OpenSubtitles + upload (10a), AirPlay (8a), chapters, speed, Sleep Mode (5a) | Play anything |
| Retromodern | 2000s satellite guide (11a) and live player with channel surf + Now/Next (12a), tinted by the theme colour | Settings › Appearance › Retromodern |
| Audio | Music / Podcasts / Radio (3a/6a), Made For You (9a), Because you listened, playlists with likes (9a), smart playlist (10a), Cover Flow (8a), artist + tour dates (8a), taste tuner (9a), equalizer + preset library (10a/11a), Now Playing (2a), synced lyrics (8a), podcast player with chapters + transcript (4a/8a), radio station detail (7a) | Audio |
| Books | Reading Now / Discover / Collections / Finished (3a/4a), reader (2a) | Books (iPad) · Library › Books (iPhone) |
| Search | All media, plus search by lyric (9a) | Search › Lyrics scope |
| Remote | iPhone remote for Apple TV: Live TV (keypad, favourites) and Movie (scrubber) modes with feature panels (14a–16a) | Live › menu › Remote (iPhone) |
| Settings | Hub, Sources & Integrations (4a), Appearance: themes + accent colour with live Retromodern preview (11a/12a), Devices & Battery (12a), Diffuse connection | Avatar (top right) |

Design adaptations: the design's indigo accent is Zedtel teal (or the chosen accent), Time Warp's purple is Zedtel gold, and the Retromodern oval carries the Zedtel wordmark instead of a third-party satellite logo.

Content is placeholder data from the prototype (`Models/MockData*.swift`), and artwork uses the design's striped placeholders. The DVR and Live TV are real once a Diffuse server is connected, and the Library and Home are real once Jellyfin is connected.

## Jellyfin

Sign in under **Settings › Sources & Integrations › Jellyfin** with an address (`media.local`; port 8096 is assumed), a username and a password. The access token is kept in the Keychain, using one device ID per install, as Jellyfin expects. When connected:

- **Library:**
  - A hero for what you're watching (Resume / From Start) or the newest film.
  - Continue Watching, which merges resume points with Next Up.
  - Rails for Recently Added, Movies and Shows, with posters and backdrops from Jellyfin.
  - Search across the server. Pull to refresh.
- **Shows:** a series page with seasons and episodes, each showing progress and a watched mark. It resumes the right episode.
- **Up Next:** episodes show the next one for the last 30 s or during the outro, count down, and roll straight into it.
- **See All:** the Movies and Shows rails stop at 120 items. See All opens a paged grid of the whole library, 60 at a time, sorted by name, date added, release date, rating or runtime, filtered to Unwatched or My List, and by genre.
- **Film pages:** posters open a page with Play / Resume / From Start, My List, Mark as Watched, a trailer link, tagline, overview, director, writers and studio, the cast with photos, and More Like This (`/Items/{id}/Similar`). Continue Watching still starts playback straight away.
- **Chapters:** Jellyfin chapters fill the player's chapter list and the scrubber's marks, with chapter stills when the library has chapter image extraction turned on.
- **Trickplay:** dragging the scrubber shows a frame preview cut from Jellyfin's trickplay tile sheets (Jellyfin 10.9+, when the library generates trickplay images).
- **Smart Skip:** uses Jellyfin's media segments (intro, recap, outro, preview, commercial) when a segment plugin such as Intro Skipper provides them.
- **My List:** Jellyfin favourites, with add/remove on the hero and in context menus, plus Mark as Watched / Unwatched.
- **Quick Connect:** sign in by approving a code from another Jellyfin app. When signed in, you can approve another device's code, such as a TV.
- **Home:** the hero resumes your latest movie or episode.
- **Playback:** `PlaybackInfo` with an iOS device profile. Files iOS can play are direct-played with Range requests; anything else is converted to HLS by Jellyfin. The player reports start, progress (every 10 s) and stop, so resume points and Watched state stay in sync across devices.
- **Streaming quality:** separate limits for Wi-Fi and for cellular or Low Data Mode (default Original and 4 Mbps), chosen from the live network path (`NWPathMonitor`). The limit goes to `PlaybackInfo`, and files above it are converted down (`ContainerBitrateExceedsLimit`).
- **Audio & Subtitles:** the player lists Jellyfin's tracks, including external `.srt` files. Text subtitles arrive as HLS renditions of a converted stream, so they switch in place. A converted stream carries only the audio it was asked for, so another audio track (or subtitles for a direct-played file, or image subtitles that must be burned in) means a new `PlaybackInfo` with `MediaSourceId` plus `AudioStreamIndex` / `SubtitleStreamIndex`. Jellyfin ignores the indices without `MediaSourceId`. Playback continues from the same point, and the old play session is stopped so its conversion ends.
- **Music:** with Jellyfin connected, the Audio tab's Music section shows:
  - Shuffle All, Liked Songs (Jellyfin favourites), Recently Played and New Playlist
  - an instant-mix card for each artist (followed artists first)
  - your albums, artists and playlists
  - artist pages with top songs, discography, Mix and Follow
  - playlist pages with play, shuffle, mix, remove and delete

  Every song has Play Next, Add to Queue, Add to Playlist, Instant Mix and Go to Artist. Now Playing has a real heart, shuffle and repeat (all / one), and lyrics from Jellyfin. Timed LRC lyrics follow playback, and tapping a line jumps to it. Jellyfin 12.1 gives both copies of a repeated song the same playlist entry ID, so Add to Playlist skips songs that are already there. The queue rules live in `Models/PlayQueue.swift` so they can be tested without AVFoundation.
- Requests use `Authorization: MediaBrowser … Token=…`. The legacy `X-Emby-*` headers are removed in Jellyfin 12. Player URLs carry `ApiKey` because AVPlayer can't send headers.

## Radio

Add stations by their stream links under **Audio › Radio**. Supported links:
- direct Icecast or SHOUTcast streams
- `.pls` and `.m3u` playlists, read to their first stream (nested playlists too)
- HLS `.m3u8`, played as is

A station's name comes from its playlist when you leave it empty. When the stream sends Icecast/SHOUTcast titles, the current song shows on the station row, in Now Playing and on the Lock Screen (`AVPlayerItemMetadataOutput`). Not every stream sends them.

Now Playing switches to a live layout: no scrubber, shuffle or skip.

Each station can be routed through a Diffuse server VPN exit. The playlist is then read through the exit too. A routed station refuses to play when the exit isn't available, rather than playing directly.

## VPN exits (per stream)

A Diffuse server can send individual streams through VPN locations: WireGuard configs, or SOCKS5/HTTP proxies such as a Gluetun container running OpenVPN. Several countries can be in use at once. See the [Diffuse README](https://github.com/Zedtel-Software/Diffuse#readme).

- **Settings › Diffuse › VPN Exits:** lists the server's exits. **Check** shows where each one comes out (address, country, latency). **Add** takes a WireGuard `.conf` (pasted, or imported from Files) or a proxy address. The private key stays on the server.
- **Live TV channels:** each channel's info page has **Route via**. The server applies it to live TV and recordings.
- **Radio:** **Route via** is in each station's editor and context menu.
- **Podcasts:** a followed show's page has **Route via**. The feed refresh and episode audio go through the server's relay.
- **No silent fallback:** if the server isn't connected or the exit is gone, the episode doesn't play rather than playing without the VPN.
- **Relay URLs:** the token is in the query, and the value is strictly percent-encoded so `+` in signed URLs survives.

## Podcasts

Podcasts are read straight from RSS. No account is needed.

- **Finding shows:** search Apple Podcasts (the public iTunes Search API, about 20 searches a minute) or browse Apple's Top Podcasts chart for your region. Each chart entry is resolved to its feed with a lookup. You can also paste any RSS link (`feed://`, `podcast://` and links without a scheme work), or import an OPML file from another app. OPML export is in the same sheet.
- **Library:** followed shows, Continue Listening, and Latest Episodes across everything you follow. Each feed is cached, so shows still appear offline and when a refresh fails. Resume points save every few seconds and on pause. The last 30 s (or 2%) counts as played. Serial shows list oldest first.
- **Player:** ±15/30 s skips (also on the Lock Screen), speeds from 0.75× to 2.5× with pitch kept natural, and a sleep timer that pauses audio or stops at the end of the episode at any speed.
  - The panes show show notes, Podcasting 2.0 chapters (`podcast:chapters` JSON) and transcripts (`podcast:transcript`: JSON, WebVTT or SRT).
  - The transcript follows playback, can be searched, and jumps to a line when you tap it.

## Books (Calibre)

Connect under **Settings › Sources & Integrations › Calibre** (or the books button in **Books**). In Calibre, start the content server (**Connect/share › Start Content server**). Enter its address, such as `books.local` or `192.168.1.20`; port 8080 and the `/opds` catalog are assumed. Enter a username and password if the server requires one. Other OPDS 1.x libraries (COPS, Kavita, Komga) work with their full catalog address.

- **Sign-in:** Basic and Digest both work. Calibre uses Digest over plain HTTP by default. The password is kept in the Keychain.
- **Discover:** the library's catalog: Newest, Title, Authors, Series, Tags and so on, with search and more pages as you scroll. Reading Now also shows the library's newest books.
- **Download & Read:** saves the EPUB (else the PDF) with its cover to this device. The EPUB is checked and unpacked there, in pure Swift (ZIP, DEFLATE, CRC-32), so a broken file fails at download, not in the reader. Other formats need converting in Calibre first.
- **Reader:**
  - EPUB is read chapter by chapter in a web view, with the book's own styles under the reader's page colours (light and dark), a serif face and a readable column.
  - Text size, contents (EPUB 3 nav or EPUB 2 NCX), and links between chapters are supported. Web links open in the browser.
  - PDF opens in PDFKit.
  - Your place is saved as you scroll. The end of the last chapter marks the book finished.
- **Shelves:** Reading Now, Collections (everything on the device) and Finished. Long-press a book to mark it finished or unread, or to remove the download. Books stay on the device after signing out of the library.

Until a library is connected or a book is downloaded, Books shows the design's sample content.

## Trakt, TheTVDB and OpenSubtitles

All three need keys that belong to whoever publishes the app. The app has slots for them; none are filled in this repository.

- **Built in:** copy `Config/Secrets.example.xcconfig` to `Config/Secrets.xcconfig` (gitignored) and fill it in. `Config/Keys.xcconfig` includes it if it exists and passes the values into Info.plist. CI writes it from the repository secrets `TRAKT_CLIENT_ID`, `TRAKT_CLIENT_SECRET`, `TVDB_API_KEY` and `OPENSUBTITLES_API_KEY` when they're set.
- **On a device:** **Settings › Sources & Integrations › API Keys**. Keys typed there are kept in the Keychain and win over built-in ones.

What each one does:

- **Trakt** signs in with a code entered at trakt.tv/activate (the device-code flow, so no web redirect is needed). Access tokens are refreshed before they expire; new Trakt sign-ins get 24-hour tokens, and a refresh token works only once.
  - What you watch is scrobbled: start, pause and stop with progress. Trakt marks an item watched past 80%. That covers Jellyfin movies and episodes (by their IMDb, TMDb or TheTVDB ids) and DVR recordings that TheTVDB matched.
  - The Trakt screen shows your account and recent history.
  - Create the Trakt app with the redirect URI `urn:ietf:wg:oauth:2.0:oob`. Its client secret ships inside the app, as with any Trakt client app.
- **TheTVDB** (API v4) matches DVR recordings by title and the day they aired. The DVR then shows series or episode artwork and "S2 E5 · Episode Name", and the match lets recordings scrobble to Trakt.
  - Matches are cached, so each recording is looked up once.
  - A user-supported key also needs the subscriber's PIN (its own slot).
- **OpenSubtitles** adds a section to the player's **Audio & Subtitles** for Jellyfin and server streams. It searches by IMDb/TMDb id when the video has one (else by title, season and episode) in the languages chosen in Settings.
  - **Use** downloads the subtitle and the player draws it over the video. A timing control shifts it by half seconds. SRT and WebVTT files from Files work the same way.
  - Downloads are limited to 5 a day without an account; signing in raises that.

## Checks without Xcode

`Checks/` is a Swift package that compiles the app's networking and model code (symlinks into `Transfuse/`) and tests it with a Linux or macOS toolchain. That includes integration tests against a real Jellyfin (`scripts/jellyfin-fixture.sh`). See `Checks/README.md`.

## Diffuse (DVR)

Connect under **Settings › Sources & Integrations › Diffuse** (or **DVR › ⋯ › Diffuse**). Servers on the same network are listed under **On Your Network** (Bonjour; the app asks for Local Network access). Tap one, or enter the address, such as `nas.local` or `192.168.1.20` (port 8000 is assumed), plus the password if the server has one. If the server's address changes later, the app finds it again by its id. Away from home, the app switches to the server's public address (`PUBLIC_URL`, or one entered under **Away From Home**) and comes back to the local address when you're home again; it checks again whenever the network changes. Under **Notifications** you can choose alerts for recordings that start, finish or fail. They come from the server through Apple's push service, so the server needs an APNs key or a push relay (see the [Diffuse README](https://github.com/Zedtel-Software/Diffuse#readme)). Tapping a "Recorded" alert plays the recording. The address is saved, and the session token is kept in the Keychain. Until a server is connected, the DVR screens show the design's demo content with a "Connect your server" note.

When connected:

- **DVR.** Recordings, including the one recording now (red REC), the scheduled list with series, conflict and failure tags, and the active target's storage meter. Pull to refresh. The screen updates live from the server's event stream.
- **Schedule Recording.** A channel from the server's M3U, start, length and optional weekly days. If the tuners are full, the server's conflict is shown, with Record Anyway.
- **Conflicts & Storage.** The server's real conflicts. Resolve cancels the recordings you drop. Manage Storage deletes the largest recordings.
- **Recording Storage.** The server's targets (Local DVR, mounted shares, rclone remotes) with free space, and you can switch which one is active.
- **Export.** The server converts to MP4 / MKV / 720p, the app downloads the file, then it goes to Files, Photos or the share sheet (AirDrop).
- **Playback.** AVPlayer streams the recording's HLS, including recordings still in progress. Comskip's commercial markers drive Smart Skip.
- **Live TV.** The Live tab, the iPad guide, Home's On Now and Search show the server's M3U channels with the XMLTV guide, laid out by time from the current half hour. Channel logos come from the playlist.
  - **Watch Live** tunes through the server. The player keeps the session alive and leaves it on close. Time Warp can pause and rewind to when you tuned in.
  - A channel that's being recorded plays from the recording and uses no extra tuner. If every tuner is busy, the app says so.
  - On the program page, **Record Series** creates a weekly rule for that slot and ● records just this airing, both on the server, with the real description and details.

Plain HTTP on your network is allowed by ATS through `NSAllowsLocalNetworking` (for `.local` hosts) and CIDR exceptions for private ranges (10/8, 172.16/12, 192.168/16, Tailscale's 100.64/10). For remote access, put the server behind HTTPS.

## Screenshots

`scripts/screenshots.sh` screenshots every screen in the iOS Simulator, and CI keeps the results as a build artifact. Debug builds accept `-TFScreen <name>` to open a screen directly (see `App/DebugScreens.swift` for the names), and `-TFServer <url> -TFServerPassword <password>` to connect to a server.

## Layout

```
Transfuse/
  App/            entry point, root tab shell, AppModel (tabs, player, sleep timer)
  DesignSystem/   Palette (Zedtel tokens → roles), Typography, Brand (marks), Components
  Models/         value types + MockData
  Services/       Diffuse (ServerAPI, ServerConnection) and Jellyfin (JellyfinAPI, JellyfinConnection) clients
  Features/       Home, Library, Live, Audio, Books, Search, Player, DVR, Settings
  Resources/      Fonts, Assets.xcassets
TransfuseTests/   API decoding + integration tests against a live server
Checks/           Swift package: networking/model checks on Linux or macOS
scripts/          screenshots, simulator picker, Diffuse and Jellyfin fixtures
```
