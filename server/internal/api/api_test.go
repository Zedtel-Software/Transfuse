package api

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"testing/fstest"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/auth"
	"github.com/Zedtel-Software/transfuse/server/internal/dvr"
	"github.com/Zedtel-Software/transfuse/server/internal/egress"
	"github.com/Zedtel-Software/transfuse/server/internal/logs"
	"github.com/Zedtel-Software/transfuse/server/internal/relay"
	"github.com/Zedtel-Software/transfuse/server/internal/storage"
	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

type harness struct {
	t     *testing.T
	srv   *httptest.Server
	store *store.Store
	local string
	token string
	api   *Server
}

func newHarness(t *testing.T, password string, tuners int) *harness {
	t.Helper()
	data := t.TempDir()
	st, err := store.Open(data)
	if err != nil {
		t.Fatal(err)
	}
	local := filepath.Join(data, "recordings")
	mgr := &storage.Manager{Local: storage.Target{ID: "local", Name: "Local DVR", Kind: storage.KindLocal, Path: local, Active: true}}
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	s := &Server{
		Name: "Test", Store: st, Storage: mgr, Logs: logs.NewBuffer(100), Log: log,
		Auth: auth.New(password, st),
		Web:  fstest.MapFS{"index.html": {Data: []byte("<title>Transfuse Server</title>")}},
	}
	exits := &egress.Manager{Lookup: st.Exit, Log: log}
	t.Cleanup(exits.Close)
	s.Egress, s.Relay = exits, &relay.Relay{Client: exits.Client, Log: log}
	loopback, err := relay.StartLocal(s.Relay, store.NewToken())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = loopback.Close(context.Background()) })
	route := func(exit, streamURL string) (string, error) {
		if _, err := st.Exit(exit); err != nil {
			return "", err
		}
		return loopback.URL(exit, streamURL), nil
	}
	s.Engine = dvr.New(dvr.Config{Tuners: tuners, DataDir: data, FFmpeg: "ffmpeg", Storage: mgr, Log: log, OnRecordingEvent: s.RecordingChanged, Route: route}, st)
	h := &harness{t: t, srv: httptest.NewServer(s.Handler()), store: st, local: local, api: s}
	t.Cleanup(h.srv.Close)
	return h
}

// do sends a request with the harness token and decodes a JSON response into out.
func (h *harness) do(method, path, body string, out any, headers ...string) *http.Response {
	h.t.Helper()
	req, _ := http.NewRequest(method, h.srv.URL+path, strings.NewReader(body))
	if body != "" && strings.HasPrefix(strings.TrimSpace(body), "{") {
		req.Header.Set("Content-Type", "application/json")
	}
	if h.token != "" {
		req.Header.Set("Authorization", "Bearer "+h.token)
	}
	for i := 0; i+1 < len(headers); i += 2 {
		req.Header.Set(headers[i], headers[i+1])
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		h.t.Fatal(err)
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(resp.Body)
	if out != nil {
		if err := json.Unmarshal(raw, out); err != nil {
			h.t.Fatalf("%s %s: decoding %q: %v", method, path, raw, err)
		}
	}
	resp.Body = io.NopCloser(strings.NewReader(string(raw)))
	return resp
}

func (h *harness) login(password string) {
	h.t.Helper()
	var out struct{ Token string }
	if resp := h.do("POST", "/api/v1/login", fmt.Sprintf(`{"password":%q,"client":"test"}`, password), &out); resp.StatusCode != 200 {
		h.t.Fatalf("login: %d", resp.StatusCode)
	}
	h.token = out.Token
}

func TestStatusAndLogin(t *testing.T) {
	h := newHarness(t, "hunter2", 2)

	var status map[string]any
	h.do("GET", "/api/v1/status", "", &status)
	if status["passwordRequired"] != true || status["signedIn"] != false || status["tuners"] != nil {
		t.Errorf("anonymous status = %v", status)
	}
	if resp := h.do("GET", "/api/v1/recordings", "", nil); resp.StatusCode != http.StatusUnauthorized {
		t.Errorf("recordings without token: %d", resp.StatusCode)
	}
	if resp := h.do("POST", "/api/v1/login", `{"password":"wrong"}`, nil); resp.StatusCode != http.StatusUnauthorized {
		t.Errorf("wrong password: %d", resp.StatusCode)
	}

	h.login("hunter2")
	h.do("GET", "/api/v1/status", "", &status)
	if status["signedIn"] != true || status["tuners"] != float64(2) {
		t.Errorf("signed-in status = %v", status)
	}
	// The cookie and ?token= work too (browsers, AVPlayer).
	req, _ := http.NewRequest("GET", h.srv.URL+"/api/v1/channels", nil)
	req.AddCookie(&http.Cookie{Name: "transfuse_session", Value: h.token})
	if resp, _ := http.DefaultClient.Do(req); resp.StatusCode != 200 {
		t.Errorf("cookie auth: %d", resp.StatusCode)
	}
	if resp, _ := http.Get(h.srv.URL + "/api/v1/channels?token=" + h.token); resp.StatusCode != 200 {
		t.Errorf("query auth: %d", resp.StatusCode)
	}

	if resp := h.do("POST", "/api/v1/logout", "", nil); resp.StatusCode != http.StatusNoContent {
		t.Errorf("logout: %d", resp.StatusCode)
	}
	if resp := h.do("GET", "/api/v1/channels", "", nil); resp.StatusCode != http.StatusUnauthorized {
		t.Errorf("token still valid after logout: %d", resp.StatusCode)
	}
}

func TestLoginRateLimit(t *testing.T) {
	h := newHarness(t, "hunter2", 2)
	codes := []int{}
	for i := 0; i < 6; i++ {
		codes = append(codes, h.do("POST", "/api/v1/login", `{"password":"nope"}`, nil).StatusCode)
	}
	if codes[4] != http.StatusUnauthorized || codes[5] != http.StatusTooManyRequests {
		t.Errorf("codes = %v, want five 401s then 429", codes)
	}
	// Even the right password is refused while paused.
	resp := h.do("POST", "/api/v1/login", `{"password":"hunter2"}`, nil)
	if resp.StatusCode != http.StatusTooManyRequests || resp.Header.Get("Retry-After") == "" {
		t.Errorf("right password while limited: %d", resp.StatusCode)
	}
}

func TestOpenServerNeedsNoLogin(t *testing.T) {
	h := newHarness(t, "", 2)
	if resp := h.do("GET", "/api/v1/recordings", "", nil); resp.StatusCode != 200 {
		t.Errorf("open server: %d", resp.StatusCode)
	}
}

func TestImportScheduleAndConflicts(t *testing.T) {
	h := newHarness(t, "", 1)
	m3u := "#EXTM3U\n#EXTINF:-1 tvg-id=\"apex.ca\" group-title=\"News\",Apex One\nhttp://example.invalid/apex.m3u8\n"
	var imported struct {
		Imported int
		Channels []store.Channel
	}
	h.do("POST", "/api/v1/channels/import", m3u, &imported)
	if imported.Imported != 1 || imported.Channels[0].Name != "Apex One" {
		t.Fatalf("import = %+v", imported)
	}
	ch := imported.Channels[0].ID

	start := time.Now().Add(time.Hour).UTC().Format(time.RFC3339)
	var rec map[string]any
	resp := h.do("POST", "/api/v1/recordings", fmt.Sprintf(`{"title":"Evening News","channelId":%q,"start":%q,"durationSeconds":1800}`, ch, start), &rec)
	if resp.StatusCode != http.StatusCreated || rec["status"] != "scheduled" || rec["channelName"] != "Apex One" {
		t.Fatalf("schedule: %d %v", resp.StatusCode, rec)
	}
	if _, ok := rec["playlistUrl"]; ok {
		t.Error("a scheduled recording has no playlist yet")
	}

	var conflict struct {
		Error     string
		Conflicts []json.RawMessage
		Tuners    int
	}
	body := fmt.Sprintf(`{"title":"Overlap","channelId":%q,"start":%q,"durationSeconds":600}`, ch, start)
	if resp := h.do("POST", "/api/v1/recordings", body, &conflict); resp.StatusCode != http.StatusConflict || len(conflict.Conflicts) == 0 || conflict.Tuners != 1 {
		t.Errorf("overlap: %d %+v", resp.StatusCode, conflict)
	}
	forced := strings.Replace(body, `}`, `,"force":true}`, 1)
	if resp := h.do("POST", "/api/v1/recordings", forced, nil); resp.StatusCode != http.StatusCreated {
		t.Errorf("forced: %d", resp.StatusCode)
	}
	var list struct {
		Tuners    int
		Conflicts []json.RawMessage
	}
	h.do("GET", "/api/v1/conflicts", "", &list)
	if len(list.Conflicts) != 1 {
		t.Errorf("conflicts = %+v", list)
	}

	if resp := h.do("POST", "/api/v1/recordings", `{"title":"Bad","start":"2026-01-01T00:00:00Z","durationSeconds":60}`, nil); resp.StatusCode != http.StatusBadRequest {
		t.Errorf("no channel or stream: %d", resp.StatusCode)
	}
	if resp := h.do("POST", "/api/v1/recordings", `{"title":"x","bogus":1}`, nil); resp.StatusCode != http.StatusBadRequest {
		t.Errorf("unknown field: %d", resp.StatusCode)
	}

	id := rec["id"].(string)
	var patched map[string]any
	h.do("PATCH", "/api/v1/recordings/"+id, `{"title":"Late News"}`, &patched)
	if patched["title"] != "Late News" {
		t.Errorf("patch = %v", patched)
	}
	var cancelled map[string]any
	h.do("POST", "/api/v1/recordings/"+id+"/cancel", "", &cancelled)
	if cancelled["status"] != "cancelled" {
		t.Errorf("cancel = %v", cancelled)
	}
	if resp := h.do("POST", "/api/v1/recordings/"+id+"/stop", "", nil); resp.StatusCode != http.StatusConflict {
		t.Errorf("stop a cancelled recording: %d", resp.StatusCode)
	}
	if resp := h.do("GET", "/api/v1/recordings/nope", "", nil); resp.StatusCode != http.StatusNotFound {
		t.Errorf("missing recording: %d", resp.StatusCode)
	}
}

// finished puts a completed recording with a two-segment playlist on disk.
func (h *harness) finished() store.Recording {
	h.t.Helper()
	r := store.Recording{
		ID: "rec1", Title: "Finale", StreamURL: "http://example.invalid/x", Start: time.Now().Add(-time.Hour),
		DurationSeconds: 12, Status: store.StatusCompleted, Target: "local", Dir: "Finale - rec1",
	}
	if err := h.store.PutRecording(r); err != nil {
		h.t.Fatal(err)
	}
	dir := filepath.Join(h.local, r.Dir)
	os.MkdirAll(dir, 0o755)
	os.WriteFile(filepath.Join(dir, "index.m3u8"), []byte("#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6.0,\nseg_00000.ts\n#EXTINF:6.0,\nseg_00001.ts\n#EXT-X-ENDLIST\n"), 0o644)
	os.WriteFile(filepath.Join(dir, "seg_00000.ts"), []byte("segment-zero"), 0o644)
	os.WriteFile(filepath.Join(h.local, "secret.txt"), []byte("outside"), 0o644)
	return r
}

func TestHLSCarriesTokenOntoSegments(t *testing.T) {
	h := newHarness(t, "hunter2", 2)
	h.login("hunter2")
	r := h.finished()

	var got map[string]any
	h.do("GET", "/api/v1/recordings/"+r.ID, "", &got)
	if got["playlistUrl"] != "/api/v1/recordings/rec1/hls/index.m3u8" {
		t.Errorf("playlistUrl = %v", got["playlistUrl"])
	}

	resp, err := http.Get(h.srv.URL + "/api/v1/recordings/rec1/hls/index.m3u8?token=" + h.token)
	if err != nil {
		t.Fatal(err)
	}
	raw, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if ct := resp.Header.Get("Content-Type"); ct != "application/vnd.apple.mpegurl" {
		t.Errorf("content type %q", ct)
	}
	if !strings.Contains(string(raw), "seg_00000.ts?token="+h.token+"\n") || !strings.Contains(string(raw), "#EXT-X-ENDLIST") {
		t.Errorf("playlist:\n%s", raw)
	}

	seg, _ := http.Get(h.srv.URL + "/api/v1/recordings/rec1/hls/seg_00000.ts?token=" + h.token)
	body, _ := io.ReadAll(seg.Body)
	seg.Body.Close()
	if seg.StatusCode != 200 || string(body) != "segment-zero" || seg.Header.Get("Content-Type") != "video/mp2t" {
		t.Errorf("segment: %d %q %s", seg.StatusCode, body, seg.Header.Get("Content-Type"))
	}
	for _, bad := range []string{"..%2Fsecret.txt", "seg_..%2F..%2Fsecret.ts", "other.m3u8"} {
		if resp := h.do("GET", "/api/v1/recordings/rec1/hls/"+bad, "", nil); resp.StatusCode == 200 {
			t.Errorf("%s served", bad)
		}
	}
	if resp, _ := http.Get(h.srv.URL + "/api/v1/recordings/rec1/hls/seg_00000.ts"); resp.StatusCode != http.StatusUnauthorized {
		t.Errorf("segment without token: %d", resp.StatusCode)
	}
}

func TestExportDownloadSupportsRange(t *testing.T) {
	h := newHarness(t, "", 2)
	r := h.finished()
	file := filepath.Join(t.TempDir(), "x.mp4")
	os.WriteFile(file, []byte("0123456789abcdef"), 0o644)
	_ = h.store.PutExport(store.Export{ID: "exp1", RecordingID: r.ID, Format: "mp4", Status: "ready", Path: file, Bytes: 16, CreatedAt: time.Now()})
	_ = h.store.PutExport(store.Export{ID: "exp2", RecordingID: r.ID, Format: "mkv", Status: "running", CreatedAt: time.Now()})

	var x map[string]any
	h.do("GET", "/api/v1/exports/exp1", "", &x)
	if x["downloadUrl"] != "/api/v1/exports/exp1/download" {
		t.Errorf("export = %v", x)
	}
	if _, leaked := x["path"]; leaked {
		t.Error("export path should stay private")
	}
	resp := h.do("GET", "/api/v1/exports/exp1/download", "", nil, "Range", "bytes=10-")
	body, _ := io.ReadAll(resp.Body)
	if resp.StatusCode != http.StatusPartialContent || string(body) != "abcdef" || resp.Header.Get("Content-Range") != "bytes 10-15/16" {
		t.Errorf("range: %d %q %q", resp.StatusCode, body, resp.Header.Get("Content-Range"))
	}
	if cd := resp.Header.Get("Content-Disposition"); !strings.Contains(cd, `"Finale - rec1.mp4"`) {
		t.Errorf("disposition %q", cd)
	}
	if resp := h.do("GET", "/api/v1/exports/exp2/download", "", nil); resp.StatusCode != http.StatusConflict {
		t.Errorf("unfinished export: %d", resp.StatusCode)
	}
	var list []map[string]any
	h.do("GET", "/api/v1/recordings/rec1/exports", "", &list)
	if len(list) != 2 {
		t.Errorf("exports = %v", list)
	}
	if resp := h.do("POST", "/api/v1/recordings/rec1/exports", `{"format":"avi"}`, nil); resp.StatusCode != http.StatusBadRequest {
		t.Errorf("unknown format: %d", resp.StatusCode)
	}
}

func TestStorageAndWebAdmin(t *testing.T) {
	h := newHarness(t, "", 2)
	var targets []map[string]any
	h.do("GET", "/api/v1/storage", "", &targets)
	if len(targets) != 1 || targets[0]["id"] != "local" || targets[0]["active"] != true {
		t.Errorf("storage = %v", targets)
	}
	if resp := h.do("PUT", "/api/v1/storage/active", `{"id":"nas"}`, nil); resp.StatusCode != http.StatusBadRequest {
		t.Errorf("unknown target: %d", resp.StatusCode)
	}
	resp := h.do("GET", "/", "", nil)
	body, _ := io.ReadAll(resp.Body)
	if resp.StatusCode != 200 || !strings.Contains(string(body), "Transfuse Server") {
		t.Errorf("web admin: %d %q", resp.StatusCode, body)
	}
}

func TestSeriesLifecycle(t *testing.T) {
	h := newHarness(t, "", 2)
	var x map[string]any
	resp := h.do("POST", "/api/v1/series", `{"title":"Morning Show","streamUrl":"http://example.invalid/m.m3u8","weekdays":[1,2,3,4,5],"startLocal":"07:00","durationSeconds":3600,"timeZone":"America/Toronto"}`, &x)
	if resp.StatusCode != http.StatusCreated {
		t.Fatalf("series: %d %v", resp.StatusCode, x)
	}
	var recs []map[string]any
	h.do("GET", "/api/v1/recordings?status=scheduled", "", &recs)
	if len(recs) != 1 || recs[0]["seriesId"] != x["id"] {
		t.Errorf("first occurrence = %v", recs)
	}
	if resp := h.do("POST", "/api/v1/series", `{"title":"Bad","streamUrl":"http://x","weekdays":[1],"startLocal":"25:00","durationSeconds":60,"timeZone":"Mars/Base"}`, nil); resp.StatusCode != http.StatusBadRequest {
		t.Errorf("invalid series: %d", resp.StatusCode)
	}
	if resp := h.do("DELETE", "/api/v1/series/"+x["id"].(string), "", nil); resp.StatusCode != http.StatusNoContent {
		t.Errorf("cancel series: %d", resp.StatusCode)
	}
	h.do("GET", "/api/v1/recordings?status=scheduled", "", &recs)
	if len(recs) != 0 {
		t.Errorf("scheduled after cancelling the series: %v", recs)
	}
}

func TestLiveTVSessions(t *testing.T) {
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
	source := httptest.NewServer(http.FileServer(http.Dir(src)))
	defer source.Close()

	h := newHarness(t, "hunter2", 1)
	h.login("hunter2")
	_ = h.store.PutChannel(store.Channel{ID: "apex", Name: "Apex One", StreamURL: source.URL + "/live.m3u8"})
	_ = h.store.PutChannel(store.Channel{ID: "meridian", Name: "Meridian", StreamURL: source.URL + "/live.m3u8"})

	var session struct {
		ID, ChannelName, Viewer, PlaylistURL string
		Viewers                              int
	}
	if resp := h.do("POST", "/api/v1/live", `{"channelId":"apex"}`, &session); resp.StatusCode != 200 {
		t.Fatalf("watch: %d", resp.StatusCode)
	}
	if session.ChannelName != "Apex One" || session.Viewer == "" || session.Viewers != 1 || session.PlaylistURL != "/api/v1/live/"+session.ID+"/hls/index.m3u8" {
		t.Errorf("session = %+v", session)
	}

	resp, err := http.Get(h.srv.URL + session.PlaylistURL + "?token=" + h.token)
	if err != nil {
		t.Fatal(err)
	}
	playlist, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if !strings.Contains(string(playlist), "#EXT-X-PLAYLIST-TYPE:EVENT") || !strings.Contains(string(playlist), ".ts?token="+h.token) || strings.Contains(string(playlist), "ENDLIST") {
		t.Errorf("live playlist:\n%s", playlist)
	}
	seg, _ := http.Get(h.srv.URL + "/api/v1/live/" + session.ID + "/hls/seg_00000.ts?token=" + h.token)
	if seg.StatusCode != 200 || seg.Header.Get("Content-Type") != "video/mp2t" {
		t.Errorf("segment: %d", seg.StatusCode)
	}
	seg.Body.Close()

	var busy struct {
		Error  string
		Tuners int
		Live   []json.RawMessage
	}
	if resp := h.do("POST", "/api/v1/live", `{"channelId":"meridian"}`, &busy); resp.StatusCode != http.StatusConflict || len(busy.Live) != 1 {
		t.Errorf("second channel with one tuner: %d %+v", resp.StatusCode, busy)
	}
	var status map[string]any
	h.do("GET", "/api/v1/status", "", &status)
	if status["busyTuners"] != float64(1) || status["liveNow"] != float64(1) {
		t.Errorf("status = %v", status)
	}

	if resp := h.do("GET", "/api/v1/live/"+session.ID+"?viewer="+session.Viewer, "", nil); resp.StatusCode != 200 {
		t.Errorf("keepalive: %d", resp.StatusCode)
	}
	if resp := h.do("DELETE", "/api/v1/live/"+session.ID+"?viewer="+session.Viewer, "", nil); resp.StatusCode != http.StatusNoContent {
		t.Errorf("leave: %d", resp.StatusCode)
	}
	var gone map[string]string
	if resp := h.do("GET", "/api/v1/live/"+session.ID, "", &gone); resp.StatusCode != http.StatusGone || !strings.Contains(gone["error"], "stopped by the viewer") {
		t.Errorf("after leaving: %d %v", resp.StatusCode, gone)
	}
	if resp := h.do("POST", "/api/v1/live", `{"channelId":"nope"}`, nil); resp.StatusCode != http.StatusNotFound {
		t.Errorf("unknown channel: %d", resp.StatusCode)
	}
}
