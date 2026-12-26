package dvr

import (
	"errors"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/storage"
	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

func ptr[T any](v T) *T { return &v }

func TestEditSeries(t *testing.T) {
	e, st := newEngine(t, 2)
	now := time.Date(2026, 7, 6, 12, 0, 0, 0, time.UTC) // Monday
	e.now = func() time.Time { return now }
	_ = st.PutChannel(store.Channel{ID: "c1", Name: "Apex One", StreamURL: "http://apex/1"})
	_ = st.PutChannel(store.Channel{ID: "c2", Name: "Harbor", StreamURL: "http://harbor/1"})
	nas := t.TempDir()
	if err := e.cfg.Storage.Add(storage.Target{ID: "nas", Name: "NAS", Kind: storage.KindPath, Path: nas}); err != nil {
		t.Fatal(err)
	}

	s, err := e.ScheduleSeries(NewSeries{ChannelID: "c1", Weekdays: []time.Weekday{time.Monday}, StartLocal: "20:00",
		DurationSeconds: 1800, TimeZone: "UTC", Profile: "Alex"})
	if err != nil {
		t.Fatal(err)
	}
	upcoming := func() store.Recording {
		t.Helper()
		for _, r := range st.Recordings(store.StatusScheduled) {
			if r.SeriesID == s.ID {
				return r
			}
		}
		t.Fatal("no upcoming episode")
		return store.Recording{}
	}
	if r := upcoming(); r.Profile != "Alex" || r.ChannelName != "Apex One" || r.Title != "Apex One" {
		t.Fatalf("first episode = %+v", r)
	}

	// Change everything but the time zone: the pending episode is replaced.
	got, err := e.UpdateSeries(s.ID, SeriesPatch{Title: ptr("Harbor Nights"), ChannelID: ptr("c2"), Weekdays: &[]time.Weekday{time.Tuesday},
		StartLocal: ptr("21:30"), DurationSeconds: ptr(3600), Target: ptr("nas"), Profile: ptr(""), KeepLatest: ptr(2)})
	if err != nil {
		t.Fatal(err)
	}
	if got.StreamURL != "http://harbor/1" || got.Profile != "" || got.KeepLatest != 2 || got.Target != "nas" {
		t.Fatalf("series = %+v", got)
	}
	r := upcoming()
	if r.Title != "Harbor Nights" || r.ChannelID != "c2" || r.Target != "nas" || r.DurationSeconds != 3600 || r.Profile != "" ||
		!r.Start.Equal(time.Date(2026, 7, 7, 21, 30, 0, 0, time.UTC)) {
		t.Fatalf("rescheduled = %+v", r)
	}
	if len(st.Recordings(store.StatusScheduled)) != 1 {
		t.Fatal("the old episode should be gone")
	}

	// Bad edits are refused and change nothing.
	for name, p := range map[string]SeriesPatch{
		"channel": {ChannelID: ptr("nope")}, "target": {Target: ptr("gone")}, "exit": {Exit: ptr("gone")},
		"time": {StartLocal: ptr("25:00")}, "keep": {KeepLatest: ptr(-1)},
	} {
		if _, err := e.UpdateSeries(s.ID, p); !errors.Is(err, ErrInvalid) {
			t.Errorf("%s: err = %v", name, err)
		}
	}
	if upcoming().ID != r.ID {
		t.Error("a refused edit rescheduled the episode")
	}
	// Clearing the target records to whatever storage is active.
	if got, _ := e.UpdateSeries(s.ID, SeriesPatch{Target: ptr("")}); got.Target != "" || upcoming().Target != "local" {
		t.Errorf("cleared target: series %q, episode %q", got.Target, upcoming().Target)
	}
}

func TestKeepLatestEpisodes(t *testing.T) {
	e, st := newEngine(t, 2)
	now := time.Date(2026, 7, 6, 12, 0, 0, 0, time.UTC)
	e.now = func() time.Time { return now }
	s, err := e.ScheduleSeries(NewSeries{Title: "News", StreamURL: "http://x", Weekdays: []time.Weekday{time.Monday},
		StartLocal: "20:00", DurationSeconds: 600, TimeZone: "UTC"})
	if err != nil {
		t.Fatal(err)
	}
	// Five finished episodes with files, one failed.
	local := e.cfg.Storage.Active().Path
	for i := 1; i <= 5; i++ {
		r := store.Recording{ID: "ep" + string(rune('0'+i)), Title: "News", SeriesID: s.ID, Status: store.StatusCompleted,
			Start: now.AddDate(0, 0, -7*i), DurationSeconds: 600, Target: "local", Dir: "News " + string(rune('0'+i))}
		_ = os.MkdirAll(filepath.Join(local, r.Dir), 0o755)
		_ = st.PutRecording(r)
	}
	_ = st.PutRecording(store.Recording{ID: "bad", SeriesID: s.ID, Status: store.StatusFailed, Start: now.AddDate(0, 0, -50), Target: "local"})

	if _, err := e.UpdateSeries(s.ID, SeriesPatch{KeepLatest: ptr(2)}); err != nil {
		t.Fatal(err)
	}
	for _, id := range []string{"ep1", "ep2", "bad"} {
		if _, err := st.Recording(id); err != nil {
			t.Errorf("%s should be kept", id)
		}
	}
	for i, id := range []string{"ep3", "ep4", "ep5"} {
		if _, err := st.Recording(id); err == nil {
			t.Errorf("%s should be deleted", id)
		}
		if _, err := os.Stat(filepath.Join(local, "News "+string(rune('3'+i)))); err == nil {
			t.Errorf("%s's files should be deleted", id)
		}
	}

	// Moving a series to a profile moves its episodes.
	if _, err := e.UpdateSeries(s.ID, SeriesPatch{Profile: ptr("Sam")}); err != nil {
		t.Fatal(err)
	}
	for _, r := range st.Recordings() {
		if r.SeriesID == s.ID && r.Profile != "Sam" {
			t.Errorf("%s profile = %q", r.ID, r.Profile)
		}
	}
}
