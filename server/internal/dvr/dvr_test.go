package dvr

import (
	"errors"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"testing"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/storage"
	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

func newEngine(t *testing.T, tuners int) (*Engine, *store.Store) {
	t.Helper()
	data := t.TempDir()
	st, err := store.Open(data)
	if err != nil {
		t.Fatal(err)
	}
	mgr := &storage.Manager{Local: storage.Target{ID: "local", Name: "Local DVR", Kind: storage.KindLocal, Path: filepath.Join(data, "recordings"), Active: true}}
	e := New(Config{
		Tuners: tuners, DataDir: data, FFmpeg: "ffmpeg", Storage: mgr,
		Log: slog.New(slog.NewTextHandler(io.Discard, nil)),
	}, st)
	return e, st
}

func source(t *testing.T) string {
	t.Helper()
	if _, err := exec.LookPath("ffmpeg"); err != nil {
		t.Skip("ffmpeg not installed")
	}
	dir := t.TempDir()
	cmd := exec.Command("ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
		"-f", "lavfi", "-i", "testsrc=size=320x180:rate=25", "-f", "lavfi", "-i", "sine=frequency=440",
		"-t", "30", "-c:v", "libx264", "-preset", "ultrafast", "-g", "50", "-c:a", "aac",
		"-f", "hls", "-hls_time", "2", "-hls_playlist_type", "vod", filepath.Join(dir, "index.m3u8"))
	if out, err := cmd.CombinedOutput(); err != nil {
		t.Fatalf("%v: %s", err, out)
	}
	srv := httptest.NewServer(http.FileServer(http.Dir(dir)))
	t.Cleanup(srv.Close)
	return srv.URL + "/index.m3u8"
}

func waitFor(t *testing.T, e *Engine, st *store.Store, id string, want store.Status, timeout time.Duration) store.Recording {
	t.Helper()
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		e.Tick()
		r, err := st.Recording(id)
		if err == nil && r.Status == want {
			return r
		}
		time.Sleep(200 * time.Millisecond)
	}
	r, _ := st.Recording(id)
	t.Fatalf("recording %s: status %s, want %s (err %q)", id, r.Status, want, r.Error)
	return r
}

func TestRecordThenExport(t *testing.T) {
	url := source(t)
	e, st := newEngine(t, 2)
	_ = st.PutChannel(store.Channel{ID: "apex", Name: "Apex One", StreamURL: url})

	r, _, err := e.Schedule(NewRecording{Title: "Midnight Frequency", ChannelID: "apex", Start: time.Now(), DurationSeconds: 5})
	if err != nil {
		t.Fatal(err)
	}
	if r.ChannelName != "Apex One" || r.StreamURL != url || r.Dir == "" {
		t.Errorf("scheduled = %+v", r)
	}
	waitFor(t, e, st, r.ID, store.StatusRecording, 5*time.Second)
	done := waitFor(t, e, st, r.ID, store.StatusCompleted, 30*time.Second)
	e.Wait()
	if done.CapturedSeconds < 2 || done.Bytes == 0 || done.EndedAt == nil {
		t.Errorf("completed = %+v", done)
	}
	if done, _ = st.Recording(r.ID); done.CommercialStatus != "disabled" {
		t.Errorf("commercial status = %q", done.CommercialStatus)
	}
	if _, err := os.Stat(filepath.Join(e.Dir(done), "index.m3u8")); err != nil {
		t.Fatal(err)
	}

	x, err := e.StartExport(r.ID, "mp4")
	if err != nil {
		t.Fatal(err)
	}
	e.Wait()
	x, _ = st.Export(x.ID)
	if x.Status != "ready" || x.Bytes == 0 {
		t.Fatalf("export = %+v", x)
	}
	probe, err := exec.Command("ffprobe", "-v", "error", "-show_entries", "format=format_name", "-of", "csv=p=0", x.Path).Output()
	if err != nil || len(probe) == 0 {
		t.Errorf("ffprobe: %v %s", err, probe)
	}
	if again, _ := e.StartExport(r.ID, "mp4"); again.ID != x.ID {
		t.Error("a ready export should be reused")
	}
	if _, err := e.StartExport(r.ID, "avi"); !errors.Is(err, ErrInvalid) {
		t.Errorf("bad format: %v", err)
	}

	if err := e.Delete(r.ID); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(e.Dir(done)); !os.IsNotExist(err) {
		t.Error("files should be removed")
	}
	if _, err := os.Stat(x.Path); !os.IsNotExist(err) {
		t.Error("exports should be removed")
	}
}

func TestStopKeepsRecording(t *testing.T) {
	url := source(t)
	e, st := newEngine(t, 2)
	r, _, err := e.Schedule(NewRecording{Title: "Long Show", StreamURL: url, Start: time.Now(), DurationSeconds: 3600})
	if err != nil {
		t.Fatal(err)
	}
	waitFor(t, e, st, r.ID, store.StatusRecording, 5*time.Second)
	time.Sleep(3 * time.Second)
	got, err := e.Stop(r.ID)
	if err != nil {
		t.Fatal(err)
	}
	if got.Status != store.StatusStopped {
		t.Errorf("status = %s", got.Status)
	}
	e.Wait()
}

func TestConflictsAndForce(t *testing.T) {
	e, _ := newEngine(t, 2)
	start := time.Now().Add(time.Hour)
	for _, title := range []string{"A", "B"} {
		if _, _, err := e.Schedule(NewRecording{Title: title, StreamURL: "http://x", Start: start, DurationSeconds: 1800}); err != nil {
			t.Fatal(err)
		}
	}
	_, conflicts, err := e.Schedule(NewRecording{Title: "C", StreamURL: "http://x", Start: start.Add(10 * time.Minute), DurationSeconds: 600})
	if !errors.Is(err, ErrConflict) || len(conflicts) != 1 || len(conflicts[0].Recordings) != 3 {
		t.Fatalf("err %v conflicts %+v", err, conflicts)
	}
	if _, _, err := e.Schedule(NewRecording{Title: "C", StreamURL: "http://x", Start: start, DurationSeconds: 600, Force: true}); err != nil {
		t.Fatalf("force: %v", err)
	}
	if len(e.Conflicts()) != 1 {
		t.Errorf("conflicts = %+v", e.Conflicts())
	}
}

func TestValidation(t *testing.T) {
	e, _ := newEngine(t, 2)
	cases := []NewRecording{
		{Title: "no url", Start: time.Now(), DurationSeconds: 60},
		{Title: "no start", StreamURL: "http://x", DurationSeconds: 60},
		{Title: "no length", StreamURL: "http://x", Start: time.Now()},
		{Title: "bad channel", ChannelID: "nope", Start: time.Now(), DurationSeconds: 60},
		{Title: "bad target", StreamURL: "http://x", Start: time.Now(), DurationSeconds: 60, Target: "mars"},
	}
	for _, c := range cases {
		if _, _, err := e.Schedule(c); !errors.Is(err, ErrInvalid) {
			t.Errorf("%s: err = %v", c.Title, err)
		}
	}
}

func TestSeriesLifecycle(t *testing.T) {
	e, st := newEngine(t, 2)
	now := time.Date(2026, 7, 6, 12, 0, 0, 0, time.UTC) // Monday
	e.now = func() time.Time { return now }

	s, err := e.ScheduleSeries(NewSeries{
		Title: "The Late Brief", StreamURL: "http://x", Weekdays: []time.Weekday{time.Monday, time.Wednesday},
		StartLocal: "20:00", DurationSeconds: 1800, TimeZone: "America/Toronto",
	})
	if err != nil {
		t.Fatal(err)
	}
	pending := func() []store.Recording {
		var out []store.Recording
		for _, r := range st.Recordings(store.StatusScheduled) {
			if r.SeriesID == s.ID {
				out = append(out, r)
			}
		}
		return out
	}
	p := pending()
	if len(p) != 1 {
		t.Fatalf("want one upcoming occurrence, got %d", len(p))
	}
	if want := time.Date(2026, 7, 7, 0, 0, 0, 0, time.UTC); !p[0].Start.Equal(want) { // Mon 20:00 EDT
		t.Errorf("first occurrence %v, want %v", p[0].Start, want)
	}
	e.Tick()
	if len(pending()) != 1 {
		t.Error("ticking must not duplicate occurrences")
	}

	// Cancelling the occurrence moves the series on to Wednesday.
	if _, err := e.Cancel(p[0].ID); err != nil {
		t.Fatal(err)
	}
	e.Tick()
	next := pending()
	if len(next) != 1 || next[0].Start.Weekday() != time.Thursday { // Wed 20:00 EDT = Thu 00:00 UTC
		t.Fatalf("next = %+v", next)
	}

	if err := e.CancelSeries(s.ID); err != nil {
		t.Fatal(err)
	}
	e.Tick()
	if len(pending()) != 0 {
		t.Error("cancelled series should have no upcoming recordings")
	}
}

func TestMissedRecording(t *testing.T) {
	e, st := newEngine(t, 2)
	r, _, _ := e.Schedule(NewRecording{Title: "Gone", StreamURL: "http://x", Start: time.Now().Add(-2 * time.Hour), DurationSeconds: 60})
	e.Tick()
	got, _ := st.Recording(r.ID)
	if got.Status != store.StatusFailed {
		t.Errorf("status = %s", got.Status)
	}
}

func TestDirName(t *testing.T) {
	got := DirName(`Harbor FC v Vale: "Final" / 2nd Half`, time.Date(2026, 7, 10, 19, 45, 0, 0, time.UTC), "abc")
	if got != "Harbor FC v Vale Final 2nd Half - 2026-07-10 1945 - abc" {
		t.Errorf("got %q", got)
	}
}

func TestScheduleFromGuide(t *testing.T) {
	e, st := newEngine(t, 2)
	_ = st.PutChannel(store.Channel{ID: "apex", Name: "Apex One", TVGID: "apex.ca", StreamURL: "http://example.invalid/apex"})
	start := time.Now().Add(2 * time.Hour).Truncate(time.Minute)
	_ = st.ReplaceGuide([]store.Programme{{ID: "p1", ChannelID: "apex", Title: "Midnight Frequency", Description: "Season premiere.",
		Start: start, Stop: start.Add(75 * time.Minute)}}, time.Now())

	r, _, err := e.Schedule(NewRecording{ProgrammeID: "p1"})
	if err != nil {
		t.Fatal(err)
	}
	if r.ProgrammeID != "p1" || r.Title != "Midnight Frequency" || r.Description != "Season premiere." ||
		!r.Start.Equal(start) || r.DurationSeconds != 75*60 || r.ChannelID != "apex" {
		t.Errorf("recording = %+v", r)
	}
	if _, _, err := e.Schedule(NewRecording{ProgrammeID: "nope"}); !errors.Is(err, ErrInvalid) {
		t.Errorf("unknown programme: %v", err)
	}
}
