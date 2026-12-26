package dvr

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/hlsutil"
	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

// liveSource serves a real-time HLS channel (sliding window, like an IPTV provider).
func liveSource(t *testing.T) string {
	t.Helper()
	if _, err := exec.LookPath("ffmpeg"); err != nil {
		t.Skip("ffmpeg not installed")
	}
	dir := t.TempDir()
	ctx, cancel := context.WithCancel(context.Background())
	cmd := exec.CommandContext(ctx, "ffmpeg", "-hide_banner", "-loglevel", "error", "-re",
		"-f", "lavfi", "-i", "testsrc=size=320x180:rate=25", "-f", "lavfi", "-i", "sine=frequency=440",
		"-c:v", "libx264", "-preset", "ultrafast", "-g", "25", "-c:a", "aac",
		"-f", "hls", "-hls_time", "1", "-hls_list_size", "6", "-hls_flags", "delete_segments", filepath.Join(dir, "live.m3u8"))
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { cancel(); _ = cmd.Wait() })
	srv := httptest.NewServer(http.FileServer(http.Dir(dir)))
	t.Cleanup(srv.Close)
	for i := 0; i < 100; i++ {
		if info, err := hlsutil.Read(filepath.Join(dir, "live.m3u8")); err == nil && info.Segments >= 2 {
			return srv.URL + "/live.m3u8"
		}
		time.Sleep(100 * time.Millisecond)
	}
	t.Fatal("live source did not start")
	return ""
}

func TestWatchLiveSharesAndStops(t *testing.T) {
	url := liveSource(t)
	e, st := newEngine(t, 1)
	_ = st.PutChannel(store.Channel{ID: "apex", Name: "Apex One", StreamURL: url})
	_ = st.PutChannel(store.Channel{ID: "meridian", Name: "Meridian", StreamURL: url})
	ctx := context.Background()

	s, viewer, err := e.WatchLive(ctx, "apex")
	if err != nil {
		t.Fatal(err)
	}
	if s.ChannelName != "Apex One" || s.RecordingID != "" || s.Viewers != 1 || viewer == "" {
		t.Errorf("session = %+v", s)
	}
	info, err := hlsutil.Read(filepath.Join(e.LiveDir(s), "index.m3u8"))
	if err != nil || info.Segments < 2 || info.Ended {
		t.Fatalf("playlist not ready: %+v %v", info, err)
	}
	raw, _ := os.ReadFile(filepath.Join(e.LiveDir(s), "index.m3u8"))
	if !strings.Contains(string(raw), "#EXT-X-PLAYLIST-TYPE:EVENT") {
		t.Errorf("live playlist should be EVENT (rewindable):\n%s", raw)
	}

	again, viewer2, err := e.WatchLive(ctx, "apex")
	if err != nil || again.ID != s.ID || again.Viewers != 2 || viewer2 == viewer {
		t.Errorf("second viewer should share the session: %v %+v", err, again)
	}
	if e.BusyTuners() != 1 {
		t.Errorf("busy = %d", e.BusyTuners())
	}
	if _, _, err := e.WatchLive(ctx, "meridian"); !errors.Is(err, ErrNoTuner) {
		t.Errorf("second channel with one tuner: %v", err)
	}
	if _, _, err := e.Schedule(NewRecording{Title: "X", ChannelID: "meridian", Start: time.Now().Add(time.Hour), DurationSeconds: 60}); err != nil {
		t.Errorf("live TV must not block scheduling: %v", err)
	}

	// The first viewer leaving keeps the session for the second.
	if err := e.LeaveLive(s.ID, viewer); err != nil {
		t.Fatal(err)
	}
	if left, err := e.LiveSessionInfo(s.ID, viewer2); err != nil || left.Viewers != 1 {
		t.Fatalf("after one viewer left: %+v %v", left, err)
	}
	if err := e.LeaveLive(s.ID, viewer2); err != nil {
		t.Fatal(err)
	}
	if e.BusyTuners() != 0 {
		t.Errorf("busy after stop = %d", e.BusyTuners())
	}
	if _, err := os.Stat(e.LiveDir(s)); !os.IsNotExist(err) {
		t.Error("session files should be removed")
	}
	if _, err := e.LiveSessionInfo(s.ID, ""); !errors.Is(err, ErrLiveEnded) {
		t.Errorf("ended session: %v", err)
	}
}

func TestRecordingTakesTunerFromLive(t *testing.T) {
	url := liveSource(t)
	e, st := newEngine(t, 1)
	_ = st.PutChannel(store.Channel{ID: "apex", Name: "Apex One", StreamURL: url})
	_ = st.PutChannel(store.Channel{ID: "lumen", Name: "Lumen Sports", StreamURL: url})

	s, _, err := e.WatchLive(context.Background(), "apex")
	if err != nil {
		t.Fatal(err)
	}
	r, _, err := e.Schedule(NewRecording{Title: "Harbor FC v Vale", ChannelID: "lumen", Start: time.Now(), DurationSeconds: 4})
	if err != nil {
		t.Fatal(err)
	}
	waitFor(t, e, st, r.ID, store.StatusRecording, 10*time.Second)
	_, err = e.LiveSessionInfo(s.ID, "")
	if !errors.Is(err, ErrLiveEnded) || !strings.Contains(err.Error(), "scheduled recording") {
		t.Errorf("live session should yield its tuner: %v", err)
	}
	waitFor(t, e, st, r.ID, store.StatusCompleted, 20*time.Second)
	e.Wait()
}

func TestWatchingARecordedChannelSharesTheRecording(t *testing.T) {
	url := liveSource(t)
	e, st := newEngine(t, 1)
	_ = st.PutChannel(store.Channel{ID: "apex", Name: "Apex One", StreamURL: url})
	r, _, err := e.Schedule(NewRecording{Title: "Midnight Frequency", ChannelID: "apex", Start: time.Now(), DurationSeconds: 6})
	if err != nil {
		t.Fatal(err)
	}
	waitFor(t, e, st, r.ID, store.StatusRecording, 10*time.Second)

	s, _, err := e.WatchLive(context.Background(), "apex")
	if err != nil {
		t.Fatal(err)
	}
	if s.RecordingID != r.ID || e.BusyTuners() != 1 {
		t.Errorf("session = %+v, busy = %d", s, e.BusyTuners())
	}
	rec, _ := st.Recording(r.ID)
	if e.LiveDir(s) != e.Dir(rec) {
		t.Errorf("shared session should serve the recording's files")
	}
	waitFor(t, e, st, r.ID, store.StatusCompleted, 20*time.Second)
	e.Tick()
	if _, err := e.LiveSessionInfo(s.ID, ""); !errors.Is(err, ErrLiveEnded) {
		t.Errorf("session should end with the recording: %v", err)
	}
	e.Wait()
}

func TestIdleLiveSessionEnds(t *testing.T) {
	url := liveSource(t)
	e, st := newEngine(t, 2)
	_ = st.PutChannel(store.Channel{ID: "apex", Name: "Apex One", StreamURL: url})
	old := LiveIdle
	LiveIdle = 500 * time.Millisecond
	defer func() { LiveIdle = old }()

	s, _, err := e.WatchLive(context.Background(), "apex")
	if err != nil {
		t.Fatal(err)
	}
	time.Sleep(700 * time.Millisecond)
	e.Tick()
	if _, err := e.LiveSessionInfo(s.ID, ""); !errors.Is(err, ErrLiveEnded) || !strings.Contains(err.Error(), "nobody") {
		t.Errorf("idle session: %v", err)
	}
	if e.BusyTuners() != 0 {
		t.Errorf("busy = %d", e.BusyTuners())
	}
}

func TestWatchLiveUnknownChannel(t *testing.T) {
	e, _ := newEngine(t, 1)
	if _, _, err := e.WatchLive(context.Background(), "nope"); !errors.Is(err, store.ErrNotFound) {
		t.Errorf("unknown channel: %v", err)
	}
}
