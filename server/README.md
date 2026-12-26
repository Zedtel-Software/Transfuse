# Transfuse Server

The DVR behind **Transfuse by Zedtel**. It records live TV from your IPTV provider with ffmpeg, marks commercial breaks with Comskip, and serves recordings to the Transfuse apps over HLS. It also has a web admin in the Zedtel identity.

- **Single static Go binary.** Standard library only. The web admin is embedded, and hls.js is bundled, so it works without internet access.
- **Recording.** ffmpeg captures to HLS segments (`-c copy`, no re-encoding). You can watch a recording while it is still being made.
- **Resilient.**
  - Dropped streams reconnect with backoff, and each reconnect becomes a new part joined with an `EXT-X-DISCONTINUITY`.
  - Recordings interrupted by a restart resume when the server comes back.
  - Recordings missed while the server was off are marked failed, with a reason.
- **Scheduling.**
  - One-off recordings, from the guide or by time.
  - Series rules (weekdays + local time in an IANA time zone, DST-safe).
  - Optional padding.
  - Tuner-conflict warnings (`409` with the overlapping recordings; `force` to schedule anyway).
  - Series can be edited after they're set up (channel, days, time, length, storage), and can keep only the latest episodes.
  - Recordings and series can belong to an app profile, so each person sees their own plus everyone's.
- **Commercials.** Comskip runs after each recording, and its EDL becomes skip markers in the apps' Smart Skip and the web player.
- **Exports.** MP4 / MKV / 720p MP4 for offline viewing. Downloads support `Range`, so they resume.
- **Storage targets.**
  - Local DVR.
  - Mounted network shares (NAS, SMB, NFS), written to directly.
  - Cloud and network services via rclone (SMB, SFTP, WebDAV/Nextcloud, S3-compatible, Backblaze B2, FTP, or any remote in `rclone.conf`): recorded locally, then uploaded.
  - Add and remove them from the apps or the web admin. The server writes a test file before keeping one. Flags work too.
  - If a target is offline, recording falls back to the Local DVR.
- **Security.** Optional password with 30-day sessions. Five failed sign-ins per minute pauses sign-in for a minute. Tokens and passwords are redacted from logs. Without a password, the server only answers private networks.
- **Remote access.** HTTPS with your own certificate files (such as `tailscale cert`) or Let's Encrypt. The apps switch between the home and away addresses by themselves.
- **Live TV.** Watch any channel through the server. Viewers share one tuner per channel, can pause and rewind to when the channel was tuned, and a scheduled recording takes priority over live TV for tuners.
- **Live logs.** A ring buffer with SSE streaming, viewable in the web admin.
- **Notifications.** Push notifications to the apps when recordings start, finish or fail (APNs or a relay), plus webhooks.

## Run it

### Docker (recommended: includes ffmpeg, Comskip and rclone)

```sh
cd server
PASSWORD=choose-one docker compose up -d
open http://localhost:8000
```

### Binary

Requires `ffmpeg` on `PATH`. `comskip` and `rclone` are optional.

```sh
go build -o transfuse-server ./cmd/transfuse-server
./transfuse-server --password choose-one --tuners 2 --recordings-dir ~/Transfuse
```

CI builds binaries for linux/amd64, linux/arm64, darwin/arm64 and windows/amd64 (see the releases page).

## Configuration

Every flag has an environment variable. Flags win.

| Flag | Env | Default | |
|---|---|---|---|
| `--port` | `PORT` | `8000` | HTTP port |
| `--bind` | `BIND` | all interfaces | Listen address |
| `--password` | `PASSWORD` | none | Require sign-in (empty = open on your network) |
| `--tuners` | `TUNERS` | `2` | Simultaneous recordings (your provider's stream limit) |
| `--recordings-dir` | `RECORDINGS_DIR` | `./recordings` | The Local DVR |
| `--data-dir` | `DATA_DIR` | `./data` | Database (`db.json`) and exports |
| `--target` (repeatable) | `TARGETS` (`;`-separated) | | Extra storage: `NAS=/mnt/nas/dvr` or `Google Drive=rclone:gdrive:Transfuse` |
| `--enable-commercial-detection` | `COMMERCIAL_DETECTION` | `false` (`true` in Docker) | Run Comskip on finished recordings |
| `--comskip` / `--comskip-ini` | `COMSKIP` / `COMSKIP_INI` | `comskip` | Comskip binary and optional settings. `output_edl=1` is always applied. |
| `--ffmpeg` / `--rclone` | `FFMPEG` / `RCLONE` | on `PATH` | Tool paths |
| `--padding-before` / `--padding-after` | | `0` | e.g. `1m`, `2m` |
| `--name` | `SERVER_NAME` | hostname | Name shown in the apps |
| `--bonjour` | `BONJOUR` | `true` | Advertise the server on the local network (see below) |
| `--public-url` | `PUBLIC_URL` | | Where the apps reach the server away from home, e.g. `https://dvr.example.com` |
| `--tls-cert` / `--tls-key` | `TLS_CERT` / `TLS_KEY` | | Serve HTTPS with these files (reloaded when renewed) |
| `--acme-domain` / `--acme-email` | `ACME_DOMAIN` / `ACME_EMAIL` | | Serve HTTPS with a Let's Encrypt certificate for this domain |
| `--https-port` | `HTTPS_PORT` | `8443` | HTTPS port, when a certificate is configured |
| `--apns-key` / `--apns-key-id` / `--apns-team-id` / `--apns-topic` | `APNS_KEY` / `APNS_KEY_ID` / `APNS_TEAM_ID` / `APNS_TOPIC` | topic `ca.zedtel.transfuse` | Push notifications to the apps (see below) |
| `--push-relay` / `--push-relay-key` | `PUSH_RELAY` / `PUSH_RELAY_KEY` | the built-in official relay, if any | Send push notifications through this relay (`off` = none) |
| `--webhook` (repeatable) | `WEBHOOKS` (`;`-separated) | | POST recording events as JSON |
| `--debug` | `DEBUG` | `false` | Debug logging |

`transfuse-server healthcheck` exits 0 when the local server answers. The Docker image uses it as its `HEALTHCHECK`.

## Remote access

At home the apps use the local address. Away from home they switch to the server's public address, and back again when you get home. The apps learn that address from `--public-url`, or you can enter one in the app. Set a password first: a server without one only answers requests from private networks (LAN, Tailscale's `100.64.0.0/10`, loopback), and refuses the rest with `403`.

Pick one way in:

1. **Tailscale (easiest, no port forwarding).** Install Tailscale on the server and on your devices.
   - The apps can use the server's Tailscale IP (`http://100.x.y.z:8000`).
   - For HTTPS with its MagicDNS name, turn on HTTPS Certificates in the Tailscale admin console. Then run `tailscale cert --cert-file /data/tls.crt --key-file /data/tls.key nas.tailnet-name.ts.net` and start the server with `TLS_CERT=/data/tls.crt TLS_KEY=/data/tls.key PUBLIC_URL=https://nas.tailnet-name.ts.net:8443`.
   - Tailscale certificates last 90 days and you renew them yourself; rerun `tailscale cert` from a monthly cron job. The server picks up the new files within a minute.
2. **Your own domain with Let's Encrypt.** Point the domain at your home address and forward port 443 on your router to the server's `--https-port`. Then set `ACME_DOMAIN=dvr.example.com` (and optionally `ACME_EMAIL`). Certificates are fetched and renewed automatically (TLS-ALPN-01, cached in `DATA_DIR/acme`), and `PUBLIC_URL` defaults to `https://dvr.example.com`.
3. **A reverse proxy you already run** (Caddy, nginx, Traefik) in front of port 8000. Set `PUBLIC_URL` to its address. The server reads the client's address from `X-Forwarded-For` only when the proxy itself is on a private address.

The apps need HTTPS for public addresses (iOS App Transport Security). Plain HTTP works for private and Tailscale IPs. The session cookie is marked `Secure` over HTTPS.

## Notifications

The apps can be told when a recording starts, finishes or fails, even when they're closed. Each device picks its events under **Transfuse Server › Notifications** and only hears about its profile's recordings and everyone's. Tapping a "Recorded" notification plays the recording.

Push notifications go through Apple (APNs), which needs a key from the Apple Developer account that publishes the app:

- **Direct.** Create an APNs key under Certificates, Identifiers & Profiles › Keys, and download the `.p8` file. Then set `APNS_KEY=/data/AuthKey_XXXXXXXXXX.p8 APNS_KEY_ID=XXXXXXXXXX APNS_TEAM_ID=YYYYYYYYYY`. Set `APNS_TOPIC` too if you build the app under your own bundle ID.
  - The server signs ES256 provider tokens and reuses each for 40 minutes; Apple refuses tokens older than an hour or renewed more often than every 20 minutes.
  - It sends over HTTP/2 to the production or sandbox host, matching each app build (App Store and TestFlight, or Xcode).
  - Devices that APNs reports as unregistered (`410`) are removed.
- **Relay.** Servers without the key send through a push relay that holds it (see below). Official builds have the publisher's relay built in, so their servers send notifications with no setup. `PUSH_RELAY=https://…/send` (with `PUSH_RELAY_KEY` if that relay wants one) uses a different relay, and `PUSH_RELAY=off` turns notifications off.

**Webhooks** work without Apple: `WEBHOOKS=https://ha.local/api/webhook/transfuse` POSTs `{event, title, message, server, recording}` for every event. That covers Home Assistant, n8n and your own scripts.

## Push relay

The push relay is the service that holds the app's APNs key and sends notifications for Transfuse Servers. It's the same binary: `transfuse-server push-relay`. Whoever publishes the app runs one. Self-hosted servers then use it without ever seeing the key.

```sh
transfuse-server push-relay --apns-key AuthKey_XXXXXXXXXX.p8 --apns-key-id XXXXXXXXXX --apns-team-id YYYYYYYYYY \
  --acme-domain push.example.com     # or --tls-cert/--tls-key, or run it behind a reverse proxy (--trust-proxy)
```

- **API.** `POST /send` takes `{token, environment, topic, pushType, collapseId, payload}`, which is what servers send.
  - It answers `200`, `410` when the device is gone (the server forgets it), `400`, `401` or `429`.
  - `GET /health` lists the apps it sends for.
- **Open or keyed.** Without `RELAY_KEYS` any server may send, limited by rate, which is how an official relay for everyone works. With `RELAY_KEYS="alex-nas:long-random-key,…"`, only servers that send a matching key are accepted.
- **Limits.** By default, 300 notifications per caller per minute (`--per-caller-per-minute`) and 120 per device per hour (`--per-device-per-hour`).
- **What it checks.** It relays only alert notifications for its own apps, with a JSON payload that has `aps`, and APNs' 4 KB limit. Logs show only the last characters of tokens and keys.
- **Several apps or callers.** Use `--config relay.json` (`RELAY_CONFIG`) instead of the flags. Each app has its own bundle ID and APNs key; each caller can be limited to some apps:
  ```json
  {"apps": [{"topic": "ca.zedtel.transfuse", "keyFile": "/keys/AuthKey_A.p8", "keyId": "AAAAAAAAAA", "teamId": "TTTTTTTTTT"},
            {"topic": "com.example.transfuse-beta", "keyFile": "/keys/AuthKey_B.p8", "keyId": "BBBBBBBBBB", "teamId": "TTTTTTTTTT"}],
   "callers": [{"name": "alex-nas", "key": "long-random-key"},
               {"name": "beta-testers", "key": "another-key", "topics": ["com.example.transfuse-beta"]}],
   "limits": {"perCallerPerMinute": 300, "perDevicePerHour": 120},
   "trustProxy": true}
  ```
- **Making it the default.** Build servers with `-ldflags "-X github.com/Zedtel-Software/transfuse/server/internal/push.OfficialRelay=https://push.example.com/send"`. For Docker, use `--build-arg PUSH_RELAY_URL=…`. CI uses the repository variable `PUSH_RELAY_URL`.

## Finding the server (Bonjour)

The server advertises itself on the local network as `_transfuse._tcp` with multicast DNS, so the apps list it under **On Your Network** without typing an address. If its address changes (a new DHCP lease), the apps find it again by its id.

- Its TXT record has `id`, `version`, `auth` (`password` or `open`) and `path`.
- It answers on each network interface with that interface's own addresses, and says goodbye when it stops.
- It shares port 5353 with Avahi or mDNSResponder if the machine runs one.
- In Docker, multicast only reaches your network with `network_mode: host` (see `docker-compose.yml`). With a port mapping, add the server in the apps by its address.
- `--bonjour=false` turns it off.

## VPN exits (per-stream routing)

Each channel, recording or app stream can leave through a different VPN location, so one channel can play through the US while another plays through the UK, at the same time. Add locations under **VPN Exits** in the web admin, then pick one per channel under **Channels**. The apps can pick one per radio station or podcast.

| Kind | What you add | How it runs |
|---|---|---|
| WireGuard | The `.conf` file from your VPN provider (Mullvad, Proton VPN, IVPN, Surfshark, AirVPN…) | Inside the server ([wireguard-go](https://git.zx2c4.com/wireguard-go) on a userspace network stack). It needs no root, kernel module or extra container. DNS lookups go through the tunnel to the config's `DNS`, so services see the VPN's country. |
| OpenVPN | A [Gluetun](https://github.com/qdm12/gluetun) container per location (see `docker-compose.yml`), added as an HTTP proxy: `http://gluetun-uk:8888` | Gluetun runs the real OpenVPN client. Its proxy resolves names at the exit. |
| SOCKS5 / HTTP proxy | `socks5://user:pass@host:1080` or `http://host:port` | Names are resolved by the proxy |

How streams are routed:
- **Recordings and live TV:** ffmpeg reads routed channels from a loopback-only relay, which fetches the stream through the exit. HLS playlists are rewritten so every variant, segment, key and rendition goes through the exit too.
- **The apps:** use the same relay at `GET /relay`.

Changing a channel's exit applies to live TV started afterwards and to recordings when they start. Deleting an exit sends its channels back to direct.

Private keys and proxy passwords stay in `db.json`, which is written owner-only (`0600`). The API only returns names, countries and endpoints. `POST /exits/{id}/check` reports the public address and country seen through the exit. It uses Cloudflare's `/cdn-cgi/trace`.

The relay refuses LAN and loopback addresses. A tuner on your network can't be routed through a VPN anyway.

## API

JSON under `/api/v1`. Unless the server is open (no password), send the session token as `Authorization: Bearer <token>`. You can also use `X-Transfuse-Token`, the `transfuse_session` cookie, or `?token=`, which is for players. HLS playlists carry `?token=` onto their segment URLs, so AVPlayer and hls.js only need the playlist URL.

| Method & path | |
|---|---|
| `GET /status` | Name, `id`, version, `passwordRequired`, `signedIn`. Once signed in, also tuners, storage, export formats, `publicUrl`, `httpsPort` and `pushNotifications`. Public. |
| `POST /login` `{password, client}` → `{token, expiresAt}` | `401` wrong password, `429` too many tries. Public. |
| `POST /logout` | |
| `GET /channels` · `POST /channels` · `DELETE /channels/{id}` | Manual channels: `{name, streamUrl, number?, logo?}` |
| `POST /channels/import` | M3U as the body, or `{"url": "…"}`. Replaces previously imported channels. |
| `GET /guide?channel=&from=&to=` · `POST /guide/import` | XMLTV, as a body or `{"url"}`. Programmes match channels by `tvg-id`. |
| `GET /recordings?status=scheduled,recording&profile=` | Each has `playlistUrl` once there is video. With `profile`, only that profile's recordings and everyone's (no profile). |
| `POST /recordings` | `{title, channelId \| streamUrl, programmeId?, start, durationSeconds, target?, exit?, profile?, force?}`; `409` `{conflicts, tuners}`. `exit` routes a channel-less stream; channels use their own exit. |
| `GET` · `PATCH` `{title?, start?, durationSeconds?, profile?}` · `DELETE /recordings/{id}` | Delete removes the files. `profile` can be changed on any recording (`""` = everyone's). |
| `POST /recordings/{id}/stop` · `/cancel` · `/commercials` | Stop early (keeps the video), cancel a scheduled one, re-run Comskip |
| `GET /recordings/{id}/hls/index.m3u8` | EVENT playlist that grows while recording, plus `ENDLIST` when done |
| `POST /recordings/{id}/exports` `{format: mp4\|mkv\|720p}` · `GET /recordings/{id}/exports` | Reuses a finished export of the same format |
| `GET /exports/{id}` · `GET /exports/{id}/download` | `downloadUrl` when `status` is `ready`. Supports `Range`. |
| `GET /series?profile=` · `POST /series` · `PATCH /series/{id}` · `DELETE /series/{id}` | `{title, channelId \| streamUrl, weekdays: [0-6], startLocal: "HH:MM", durationSeconds, timeZone, target?, exit?, profile?, keepLatest?}`. `PATCH` changes only the fields sent (`""` clears `target`, `exit` and `profile`) and reschedules the next episode. `keepLatest` deletes the oldest finished episodes beyond that number, including ones already recorded. |
| `POST /live` `{channelId}` → `{id, viewer, playlistUrl, startedAt, recordingId?}` | Watch live TV. Joins the channel's session or starts one, and answers once video is ready. The playlist is an EVENT playlist, so players can pause and rewind to when the channel was tuned (Time Warp). If the channel is being recorded, it shares the recording and uses no tuner. Errors: `409` all tuners busy, `504` the channel didn't start. |
| `GET /live/{id}?viewer=` · `DELETE /live/{id}?viewer=` | Keepalive (every 30 s) and leave. A session ends when its last viewer leaves or stops keeping it alive (2 min). A due recording takes back the tuner. Ended sessions answer `410` with the reason. |
| `GET /live` · `GET /live/{id}/hls/index.m3u8` | Active sessions; the session's playlist |
| `GET /conflicts` | Overlaps that need more tuners than you have |
| `GET /storage` · `PUT /storage/active` `{id}` | Targets with free space and reachability. The active target is kept across restarts. |
| `POST /storage` | `{name, kind: "path", path}` (a folder on the server), `{name, kind: "rclone", path: "remote:folder"}` (an existing remote), or `{name, kind: "rclone", backend, settings, folder}` (a new remote). `400` with the reason when the server can't write there. |
| `GET /storage/rclone` | `{available, version, remotes, backends}`: each backend lists the settings its form needs. Only those settings are accepted, and passwords are stored obscured. |
| `POST /storage/{id}/check` · `DELETE /storage/{id}` | Check contacts the storage (free space where the service reports it). Delete works for storage added from the apps, once no recordings are stored there; a remote the server created is removed from `rclone.conf`. |
| `GET /logs?level=&q=&limit=` · `GET /logs/stream` | Recent logs; live as server-sent events |
| `GET /events` | Server-sent `recording` events whenever a recording changes |
| `GET /devices` · `POST /devices` · `DELETE /devices/{token}` | Push registrations: `{token, environment: production\|development, name?, profile?, events?: [started, finished, failed]}`. Posting the same token again updates it. |
| `POST /devices/{token}/test` | Sends a test notification. `502` with APNs' reason when it fails, `410` when the device is gone. |
| `GET /exits` · `POST /exits` · `PATCH /exits/{id}` · `DELETE /exits/{id}` | VPN exits: `{name, country?, kind: wireguard\|socks5\|http, wireguard? \| proxyUrl?}`. Responses never include keys or passwords. On `PATCH`, omitted secrets are kept. |
| `POST /exits/{id}/check` → `{ip, country, latencyMs}` | Where traffic through the exit appears to come from |
| `PUT /channels/exit` `{channelIds, exit}` | Route channels through an exit (`""` = direct). Kept across M3U re-imports. |
| `GET /relay?exit=&url=&token=` | Streams `url` through the exit for players. Playlists come back rewritten, with the token carried onto every link. `Range` and ICY metadata pass through. |

Recording `status` is one of: `scheduled`, `recording`, `completed`, `stopped` (ended early by you), `failed` (with `error`), `cancelled`. `commercialStatus` is one of `pending`, `running`, `done`, `failed`, `disabled`, `unavailable`. Commercials are `[{kind, start, end}]` in seconds from the start of the recording.

## Layout

```
cmd/transfuse-server  flags, wiring, graceful shutdown
internal/api          HTTP API, SSE, HLS serving
internal/dvr          engine: scheduling, series, conflicts, post-processing, exports
internal/recorder     ffmpeg capture with reconnects
internal/hlsutil      playlist parts → index.m3u8
internal/comskip      Comskip runner + EDL parsing
internal/export       ffmpeg export presets
internal/storage      local / mounted / rclone targets
internal/auth         sessions, rate limiting
internal/store        JSON-file database (atomic, owner-only writes)
internal/egress       VPN exits: WireGuard (userspace), SOCKS5, HTTP proxies
internal/relay        stream relay through exits, HLS playlist rewriting
internal/m3u, xmltv   playlist and guide parsers
internal/schedule     time-zone-aware series rules, tuner conflicts
internal/logs         ring buffer, redaction, slog handler
internal/discovery    Bonjour (mDNS / DNS-SD) responder
internal/certs        TLS certificate files, reloaded when renewed
internal/push         APNs (ES256 provider tokens, HTTP/2), push relay client, webhooks
internal/pushrelay    the push relay service (transfuse-server push-relay)
web/dist              web admin (embedded)
```

`go test ./...` runs the unit tests, plus integration tests that record a real ffmpeg-generated stream when `ffmpeg` is installed. The VPN tests bring up a second in-process WireGuard peer, with its own web and DNS servers inside the tunnel, plus SOCKS5 and HTTP proxies. They also run live TV through an exit with real ffmpeg.

## Licences

Transfuse Server's Go dependencies are [wireguard-go](https://git.zx2c4.com/wireguard-go) (MIT), [gVisor](https://gvisor.dev) (Apache-2.0, for the userspace network stack) and the `golang.org/x` libraries (BSD-3-Clause; `x/net/dns/dnsmessage` also builds the Bonjour packets). The Docker image also contains [ffmpeg](https://ffmpeg.org) and [rclone](https://rclone.org) from Debian, and [Comskip](https://github.com/erikkaashoek/Comskip) (GPL-2.0) built from source at the commit pinned in the `Dockerfile`. These are run as separate programs. The web admin bundles [hls.js](https://github.com/video-dev/hls.js) 1.7.3 (Apache-2.0; licence in `web/dist/vendor`).
