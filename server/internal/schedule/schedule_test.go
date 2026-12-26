package schedule

import (
	"testing"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

func series(days []time.Weekday, clock, tz string, minutes int) store.Series {
	return store.Series{StreamURL: "http://x", Weekdays: days, StartLocal: clock, TimeZone: tz, DurationSeconds: minutes * 60}
}

func TestNextOccurrenceUsesLocalTimeZone(t *testing.T) {
	// 8 pm Tuesdays in Vancouver is Wednesday 03:00 UTC (PDT). A UTC-based scheduler
	// would pick the wrong day; this one must not.
	s := series([]time.Weekday{time.Tuesday}, "20:00", "America/Vancouver", 60)
	after := time.Date(2026, 7, 7, 12, 0, 0, 0, time.UTC) // Tue 05:00 local
	got, ok := NextOccurrence(s, after)
	if !ok {
		t.Fatal("no occurrence")
	}
	want := time.Date(2026, 7, 8, 3, 0, 0, 0, time.UTC)
	if !got.Equal(want) {
		t.Errorf("got %v, want %v", got.UTC(), want)
	}
}

func TestNextOccurrenceKeepsLocalTimeAcrossDST(t *testing.T) {
	s := series([]time.Weekday{time.Sunday}, "20:00", "America/Toronto", 30)
	// Before DST ends (Nov 1, 2026) 20:00 EDT = 00:00 UTC; after, 20:00 EST = 01:00 UTC.
	before, _ := NextOccurrence(s, time.Date(2026, 10, 25, 12, 0, 0, 0, time.UTC))
	after, _ := NextOccurrence(s, time.Date(2026, 11, 8, 12, 0, 0, 0, time.UTC))
	if before.UTC().Hour() != 0 || after.UTC().Hour() != 1 {
		t.Errorf("before %v after %v; local time should stay 20:00", before.UTC(), after.UTC())
	}
	loc, _ := time.LoadLocation("America/Toronto")
	if before.In(loc).Hour() != 20 || after.In(loc).Hour() != 20 {
		t.Error("local hour drifted")
	}
}

func TestNextOccurrenceReturnsInProgress(t *testing.T) {
	s := series([]time.Weekday{time.Friday}, "20:00", "UTC", 120)
	now := time.Date(2026, 7, 10, 21, 0, 0, 0, time.UTC) // Friday, mid-show
	got, _ := NextOccurrence(s, now)
	if want := time.Date(2026, 7, 10, 20, 0, 0, 0, time.UTC); !got.Equal(want) {
		t.Errorf("got %v, want the in-progress %v", got, want)
	}
}

func TestValidate(t *testing.T) {
	good := series([]time.Weekday{time.Monday}, "07:30", "Europe/London", 30)
	if err := Validate(good); err != nil {
		t.Fatal(err)
	}
	bad := []store.Series{
		series(nil, "07:30", "UTC", 30),
		series([]time.Weekday{1}, "7:3x", "UTC", 30),
		series([]time.Weekday{1}, "07:30", "Mars/Olympus", 30),
		series([]time.Weekday{1}, "07:30", "UTC", 0),
	}
	for i, s := range bad {
		if Validate(s) == nil {
			t.Errorf("case %d should fail", i)
		}
	}
}

func rec(id string, start time.Time, minutes int) store.Recording {
	return store.Recording{ID: id, Start: start, DurationSeconds: minutes * 60, Status: store.StatusScheduled}
}

func TestConflicts(t *testing.T) {
	base := time.Date(2026, 7, 10, 20, 0, 0, 0, time.UTC)
	recs := []store.Recording{
		rec("midnight", base, 75),                     // 8:00–9:15
		rec("harbor", base.Add(-15*time.Minute), 135), // 7:45–10:00
		rec("brief", base, 30),                        // 8:00–8:30
		rec("later", base.Add(75*time.Minute), 30),    // 9:15–9:45, back-to-back with midnight
	}
	got := Conflicts(recs, 2)
	if len(got) != 1 {
		t.Fatalf("got %d conflicts, want 1: %+v", len(got), got)
	}
	c := got[0]
	if !c.Start.Equal(base) || !c.End.Equal(base.Add(30*time.Minute)) {
		t.Errorf("window %v–%v", c.Start, c.End)
	}
	if len(c.Recordings) != 3 {
		t.Errorf("recordings = %v", c.Recordings)
	}
	if Conflicts(recs, 3) != nil {
		t.Error("three tuners should be enough")
	}
	recs[2].Status = store.StatusCancelled
	if Conflicts(recs, 2) != nil {
		t.Error("cancelled recordings don't use tuners")
	}
}
