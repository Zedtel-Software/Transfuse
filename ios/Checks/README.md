# Checks

Compiles and tests the app's Foundation-only networking code with a Swift toolchain on Linux or macOS. Use it when no Mac with Xcode is at hand. `Sources/TransfuseAPI` contains symlinks to files in `../Transfuse/Services` and `../Transfuse/Models`, so the checks always cover the exact code the app builds. SwiftUI and UIKit code still needs Xcode.

```sh
# From the repository root, with Docker:
docker run --rm --network host -v "$PWD:/w" -w /w/ios/Checks swift:6.2 swift test

# Against a test Jellyfin (ios/scripts/jellyfin-fixture.sh) and/or Transfuse Server (ios/scripts/server-fixture.sh):
docker run --rm --network host -v "$PWD:/w" -w /w/ios/Checks \
  -e JELLYFIN_TEST_SERVER=http://127.0.0.1:8096 -e JELLYFIN_TEST_USER=alex -e JELLYFIN_TEST_PASSWORD=jelly-secret \
  swift:6.2 swift test
```

With `TRANSFUSE_TEST_SERVER`, `TRANSFUSE_TEST_PASSWORD` and `TRANSFUSE_TEST_PROXY` set, the client is also tested against a running Transfuse Server. `TRANSFUSE_TEST_PROXY` is a forward proxy that can reach `tv.example.com`, and the server needs a "Geo TV" channel at `http://tv.example.com/live.m3u8`. The test covers VPN exits, channel routing and the relay.

With `CALIBRE_TEST_SERVER`, `CALIBRE_TEST_USER` and `CALIBRE_TEST_PASSWORD` set, the Calibre client is tested against a running `calibre-server` (`--enable-auth`). The library needs three books: "The Slow Tides" and "Paper Cities" by Marah Vane, and "Northern Static" by The Lanterns. Add `CALIBRE_TEST_AUTH=digest` when the server uses `--auth-mode digest`. A wrong password is only checked then, because Linux URLSession stalls on a rejected Basic credential.

Optionally, set `PODCAST_SAMPLE_FEED` to a downloaded copy of the Podcasting 2.0 [example feed](https://github.com/Podcastindex-org/podcast-namespace/blob/main/example.xml) so the feed parser also runs against a third-party feed.

Files in `Sources` must stay Foundation-only. On Linux, networking types come from `FoundationNetworking` (`#if canImport(FoundationNetworking)`) and XMLParser comes from `FoundationXML`.
