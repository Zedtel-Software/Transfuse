<p align="center">
  <img src="ios/Transfuse/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png" alt="Transfuse icon" width="128">
</p>

<h1 align="center">Transfuse</h1>

<p align="center">Live TV, DVR and your own media in one app for iPhone and iPad, by Zedtel.</p>

Transfuse is two pieces: a small **server** you run at home that records live TV, and an **app**
that brings it together with your Jellyfin library, music, podcasts, radio and books.

Transfuse includes no channels or content. You bring your own IPTV playlist, guide and libraries.

## What it does

**Live TV and DVR**
- Watch, pause and rewind live channels from your M3U playlist, with an XMLTV guide
- Record single programmes or series, with warnings when you run out of tuners
- Skip commercials (Comskip), and export recordings to MP4 or MKV
- Record to local disk, a network share or cloud storage through rclone
- Send individual channels through a VPN location (WireGuard, SOCKS5 or HTTP proxy)

**Your media**
- Jellyfin films, shows and music, with resume and watched state kept in sync
- Podcasts from any RSS feed, and internet radio
- Books from Calibre or any OPDS library, with a built-in EPUB and PDF reader
- Optional Trakt, TheTVDB and OpenSubtitles (with your own API keys)

## Status

Transfuse is in early development. Connect a Transfuse Server or Jellyfin to see your own media:
screens without a connected source show sample content. The app is not on the App Store, so you
build it yourself.

## Quick start

### 1. Run the server

With Docker, which includes ffmpeg, Comskip and rclone:

```sh
git clone https://github.com/Zedtel-Software/transfuse.git
cd transfuse/server
PASSWORD=choose-a-password docker compose up -d
```

Then open <http://localhost:8000> and add your playlist and guide.

Without Docker, download a binary from [Releases](https://github.com/Zedtel-Software/transfuse/releases)
(Linux, macOS on Apple silicon, Windows). It needs `ffmpeg` on your `PATH`.

See the [server guide](server/README.md) for settings, remote access, notifications and the API.

### 2. Build the app

You need a Mac with Xcode 26 and an iPhone or iPad on iOS 26, or the Simulator.

```sh
brew install xcodegen
cd ios
xcodegen generate
open Transfuse.xcodeproj
```

To run on a device, choose your own signing team in Xcode. You may also need your own bundle ID.

See the [app guide](ios/README.md) for connecting each source.

## Contributing

We don't accept pull requests. This repository is published as snapshots from an internal one.

## License

Copyright (C) 2026 Zedtel Software, a division of Zedtel

Licensed under the [GNU General Public License v3.0](LICENSE) or later. Bundled third-party files
(hls.js, Montserrat) and the server's dependencies keep their own licenses.
