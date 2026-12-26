package api

import (
	"context"
	"encoding/base64"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os/exec"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"

	"github.com/Zedtel-Software/transfuse/server/internal/egress"
	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

// fakeProvider is an HTTP forward proxy standing in for a VPN location (e.g. Gluetun in front
// of OpenVPN). Only it can reach *.example.com, which it maps to `origin`.
func fakeProvider(t *testing.T, origin *httptest.Server) (*httptest.Server, *atomic.Int32) {
	t.Helper()
	var hits atomic.Int32
	p := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !r.URL.IsAbs() || !strings.HasSuffix(r.URL.Hostname(), ".example.com") {
			http.Error(w, "unreachable", http.StatusBadGateway)
			return
		}
		hits.Add(1)
		target := origin.URL + r.URL.RequestURI()
		req, _ := http.NewRequest(r.Method, target, nil)
		req.Header = r.Header.Clone()
		req.Host = r.URL.Host
		resp, err := http.DefaultTransport.RoundTrip(req)
		if err != nil {
			http.Error(w, err.Error(), http.StatusBadGateway)
			return
		}
		defer resp.Body.Close()
		for k, v := range resp.Header {
			w.Header()[k] = v
		}
		w.WriteHeader(resp.StatusCode)
		io.Copy(w, resp.Body)
	}))
	t.Cleanup(p.Close)
	return p, &hits
}

func TestExitsLifecycleKeepsSecretsOnTheServer(t *testing.T) {
	h := newHarness(t, "pw", 2)
	h.login("pw")

	key := base64.StdEncoding.EncodeToString(make([]byte, 32))
	wg := fmt.Sprintf("[Interface]\nPrivateKey = %s\nAddress = 10.64.0.2/32\n[Peer]\nPublicKey = %s\nEndpoint = us1.vpn.example:51820\n", key, key)
	var created egress.Summary
	resp := h.do("POST", "/api/v1/exits", fmt.Sprintf(`{"name":"New York","country":"us","kind":"wireguard","wireguard":%q}`, wg), &created)
	if resp.StatusCode != http.StatusCreated || created.Country != "US" || created.Endpoint != "us1.vpn.example:51820" {
		t.Fatalf("create: %d %+v", resp.StatusCode, created)
	}
	resp = h.do("POST", "/api/v1/exits", `{"name":"London","kind":"socks5","proxyUrl":"socks5://alex:hunter2@uk.proxy.example:1080"}`, nil)
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("socks: %d", resp.StatusCode)
	}
	if resp := h.do("POST", "/api/v1/exits", `{"name":"Bad","kind":"wireguard","wireguard":"[Interface]"}`, nil); resp.StatusCode != http.StatusBadRequest {
		t.Fatalf("invalid config accepted: %d", resp.StatusCode)
	}

	resp = h.do("GET", "/api/v1/exits", "", nil)
	raw, _ := io.ReadAll(resp.Body)
	if strings.Contains(string(raw), key) || strings.Contains(string(raw), "hunter2") || strings.Contains(string(raw), "PrivateKey") {
		t.Fatalf("secrets leaked: %s", raw)
	}
	if !strings.Contains(string(raw), "uk.proxy.example:1080") {
		t.Fatalf("list: %s", raw)
	}

	// Renaming keeps the config (secrets aren't resent).
	var renamed egress.Summary
	if resp := h.do("PATCH", "/api/v1/exits/"+created.ID, `{"name":"NYC"}`, &renamed); resp.StatusCode != 200 || renamed.Name != "NYC" || renamed.Endpoint == "" {
		t.Fatalf("rename: %d %+v", resp.StatusCode, renamed)
	}
	x, _ := h.store.Exit(created.ID)
	if x.WireGuard != wg {
		t.Fatal("the config was lost on rename")
	}

	// Routing channels, surviving a re-import, and going direct when the exit is deleted.
	if err := h.store.ReplaceChannels("m3u", []store.Channel{{ID: "c1", Name: "CBS", StreamURL: "http://tv.example.com/cbs.m3u8"}}); err != nil {
		t.Fatal(err)
	}
	if resp := h.do("PUT", "/api/v1/channels/exit", fmt.Sprintf(`{"channelIds":["c1"],"exit":%q}`, created.ID), nil); resp.StatusCode != http.StatusNoContent {
		t.Fatalf("set exit: %d", resp.StatusCode)
	}
	if resp := h.do("PUT", "/api/v1/channels/exit", `{"channelIds":["c1"],"exit":"nope"}`, nil); resp.StatusCode != http.StatusNotFound {
		t.Fatalf("unknown exit: %d", resp.StatusCode)
	}
	_ = h.store.ReplaceChannels("m3u", []store.Channel{{ID: "c1", Name: "CBS HD", StreamURL: "http://tv.example.com/cbs.m3u8"}})
	if c, _ := h.store.Channel("c1"); c.Exit != created.ID || c.Name != "CBS HD" {
		t.Fatalf("after re-import: %+v", c)
	}
	var channels []store.Channel
	h.do("GET", "/api/v1/channels", "", &channels)
	if len(channels) != 1 || channels[0].Exit != created.ID {
		t.Fatalf("channels list shows the exit: %+v", channels)
	}
	if resp := h.do("DELETE", "/api/v1/exits/"+created.ID, "", nil); resp.StatusCode != http.StatusNoContent {
		t.Fatalf("delete: %d", resp.StatusCode)
	}
	if c, _ := h.store.Channel("c1"); c.Exit != "" {
		t.Fatal("the channel still points at a deleted exit")
	}
	var status map[string]any
	h.do("GET", "/api/v1/status", "", &status)
	if status["exits"] != float64(1) || status["vpnExits"] != true {
		t.Fatalf("status: %v", status)
	}
}

func TestRelayThroughAnExit(t *testing.T) {
	origin := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/ch/master.m3u8":
			w.Header().Set("Content-Type", "application/vnd.apple.mpegurl")
			fmt.Fprint(w, "#EXTM3U\n#EXTINF:6,\nseg1.ts\n")
		case "/ch/seg1.ts":
			w.Header().Set("Content-Type", "video/mp2t")
			fmt.Fprint(w, "TSDATA")
		default:
			http.NotFound(w, r)
		}
	}))
	defer origin.Close()
	provider, hits := fakeProvider(t, origin)

	h := newHarness(t, "pw", 2)
	h.login("pw")
	var exit egress.Summary
	h.do("POST", "/api/v1/exits", fmt.Sprintf(`{"name":"Frankfurt","country":"DE","kind":"http","proxyUrl":%q}`, provider.URL), &exit)

	// Without the token: refused.
	q := url.Values{"exit": {exit.ID}, "url": {"http://tv.example.com/ch/master.m3u8"}}
	anon, _ := http.Get(h.srv.URL + "/api/v1/relay?" + q.Encode())
	if anon.StatusCode != http.StatusUnauthorized {
		t.Fatalf("anonymous relay: %d", anon.StatusCode)
	}
	anon.Body.Close()

	// The player's view: a token in the URL, carried onto the segments.
	q.Set("token", h.token)
	resp, err := http.Get(h.srv.URL + "/api/v1/relay?" + q.Encode())
	if err != nil {
		t.Fatal(err)
	}
	playlist, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	segment := ""
	for _, line := range strings.Split(string(playlist), "\n") {
		if strings.HasPrefix(line, "relay?") {
			segment = "/api/v1/" + line // as a player resolves it against the playlist's URL
		}
	}
	if segment == "" || !strings.Contains(segment, "token="+h.token) || !strings.Contains(segment, url.QueryEscape("http://tv.example.com/ch/seg1.ts")) {
		t.Fatalf("playlist: %s", playlist)
	}
	resp, err = http.Get(h.srv.URL + segment)
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if string(body) != "TSDATA" || hits.Load() != 2 {
		t.Fatalf("segment %q, provider hits %d", body, hits.Load())
	}

	if resp := h.do("GET", "/api/v1/relay?url=http://tv.example.com/x", "", nil); resp.StatusCode != http.StatusBadRequest {
		t.Fatalf("no exit: %d", resp.StatusCode)
	}
	if resp := h.do("GET", "/api/v1/relay?exit=nope&url=http://tv.example.com/x", "", nil); resp.StatusCode != http.StatusNotFound {
		t.Fatalf("unknown exit: %d", resp.StatusCode)
	}
}

// Live TV from a channel only reachable through the exit: ffmpeg reads it via the loopback
// relay, and the provider sees the playlist and every segment.
func TestLiveTVThroughAnExit(t *testing.T) {
	if _, err := exec.LookPath("ffmpeg"); err != nil {
		t.Skip("ffmpeg not installed")
	}
	src := t.TempDir()
	ctx, cancel := context.WithCancel(context.Background())
	live := exec.CommandContext(ctx, "ffmpeg", "-hide_banner", "-loglevel", "error", "-re",
		"-f", "lavfi", "-i", "testsrc=size=320x180:rate=25", "-c:v", "libx264", "-preset", "ultrafast", "-g", "25",
		"-f", "hls", "-hls_time", "1", "-hls_list_size", "6", "-hls_flags", "delete_segments", filepath.Join(src, "live.m3u8"))
	if err := live.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() { cancel(); _ = live.Wait() }()
	origin := httptest.NewServer(http.FileServer(http.Dir(src)))
	defer origin.Close()
	provider, hits := fakeProvider(t, origin)

	h := newHarness(t, "pw", 1)
	h.login("pw")
	var exit egress.Summary
	h.do("POST", "/api/v1/exits", fmt.Sprintf(`{"name":"Chicago","country":"US","kind":"http","proxyUrl":%q}`, provider.URL), &exit)
	_ = h.store.PutChannel(store.Channel{ID: "geo", Name: "Geo TV", StreamURL: "http://tv.example.com/live.m3u8"})
	h.do("PUT", "/api/v1/channels/exit", fmt.Sprintf(`{"channelIds":["geo"],"exit":%q}`, exit.ID), nil)

	var session struct{ ID, Viewer, PlaylistURL string }
	if resp := h.do("POST", "/api/v1/live", `{"channelId":"geo"}`, &session); resp.StatusCode != 200 {
		raw, _ := io.ReadAll(resp.Body)
		t.Fatalf("watch: %d %s", resp.StatusCode, raw)
	}
	resp, err := http.Get(h.srv.URL + session.PlaylistURL + "?token=" + h.token)
	if err != nil {
		t.Fatal(err)
	}
	playlist, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if !strings.Contains(string(playlist), ".ts?token=") {
		t.Fatalf("playlist:\n%s", playlist)
	}
	if hits.Load() < 2 {
		t.Fatalf("the provider saw %d requests (playlist and segments expected)", hits.Load())
	}
	h.do("DELETE", "/api/v1/live/"+session.ID+"?viewer="+session.Viewer, "", nil)
}
