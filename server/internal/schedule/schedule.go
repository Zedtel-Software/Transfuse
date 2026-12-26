// Package schedule computes series occurrences and tuner conflicts.
package schedule

import (
	"fmt"
	"slices"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

// ParseClock reads "HH:MM" (24-hour).
func ParseClock(s string) (hour, minute int, err error) {
	parts := strings.Split(strings.TrimSpace(s), ":")
	if len(parts) != 2 {
		return 0, 0, fmt.Errorf("time %q must be HH:MM", s)
	}
	hour, err1 := strconv.Atoi(parts[0])
	minute, err2 := strconv.Atoi(parts[1])
	if err1 != nil || err2 != nil || hour < 0 || hour > 23 || minute < 0 || minute > 59 {
		return 0, 0, fmt.Errorf("time %q must be HH:MM", s)
	}
	return hour, minute, nil
}

// Validate checks a series rule.
func Validate(s store.Series) error {
	if strings.TrimSpace(s.StreamURL) == "" {
		return fmt.Errorf("streamUrl is required")
	}
	if len(s.Weekdays) == 0 {
		return fmt.Errorf("weekdays must not be empty")
	}
	for _, d := range s.Weekdays {
		if d < time.Sunday || d > time.Saturday {
			return fmt.Errorf("weekday %d out of range (0 = Sunday)", d)
		}
	}
	if s.DurationSeconds <= 0 || s.DurationSeconds > 24*3600 {
		return fmt.Errorf("durationSeconds must be between 1 and 86400")
	}
	if _, _, err := ParseClock(s.StartLocal); err != nil {
		return err
	}
	if _, err := location(s.TimeZone); err != nil {
		return err
	}
	return nil
}

func location(name string) (*time.Location, error) {
	if name == "" {
		return time.UTC, nil
	}
	loc, err := time.LoadLocation(name)
	if err != nil {
		return nil, fmt.Errorf("unknown time zone %q", name)
	}
	return loc, nil
}

// NextOccurrence returns the first start of series s that ends after `after`.
// Weekdays and the start time are interpreted in the series' own time zone,
// so a series keeps its local time across daylight-saving changes.
func NextOccurrence(s store.Series, after time.Time) (time.Time, bool) {
	loc, err := location(s.TimeZone)
	if err != nil {
		return time.Time{}, false
	}
	hour, minute, err := ParseClock(s.StartLocal)
	if err != nil {
		return time.Time{}, false
	}
	duration := time.Duration(s.DurationSeconds) * time.Second
	local := after.In(loc)
	// Look back one day so an occurrence that is in progress is still returned.
	day := time.Date(local.Year(), local.Month(), local.Day(), 0, 0, 0, 0, loc).AddDate(0, 0, -1)
	for i := 0; i < 9; i++ {
		d := day.AddDate(0, 0, i)
		if !slices.Contains(s.Weekdays, d.Weekday()) {
			continue
		}
		start := time.Date(d.Year(), d.Month(), d.Day(), hour, minute, 0, 0, loc)
		if start.Add(duration).After(after) {
			return start, true
		}
	}
	return time.Time{}, false
}

// Conflict is a moment where more recordings overlap than there are tuners.
type Conflict struct {
	Start      time.Time `json:"start"`
	End        time.Time `json:"end"`
	Recordings []string  `json:"recordings"`
	Tuners     int       `json:"tuners"`
}

type interval struct {
	id         string
	start, end time.Time
}

// Conflicts finds every window where more than `tuners` active recordings overlap.
// Each conflict lists all recordings involved in that window.
func Conflicts(recordings []store.Recording, tuners int) []Conflict {
	if tuners <= 0 {
		return nil
	}
	var items []interval
	for _, r := range recordings {
		if r.Status != store.StatusScheduled && r.Status != store.StatusRecording {
			continue
		}
		items = append(items, interval{r.ID, r.Start, r.End()})
	}
	type event struct {
		at    time.Time
		delta int
		id    string
	}
	var events []event
	for _, it := range items {
		events = append(events, event{it.start, +1, it.id}, event{it.end, -1, it.id})
	}
	// Ends sort before starts at the same instant, so back-to-back shows don't conflict.
	sort.Slice(events, func(i, j int) bool {
		if !events[i].at.Equal(events[j].at) {
			return events[i].at.Before(events[j].at)
		}
		return events[i].delta < events[j].delta
	})

	var (
		out    []Conflict
		active = map[string]bool{}
		cur    *Conflict
	)
	for i, e := range events {
		if e.delta > 0 {
			active[e.id] = true
		} else {
			delete(active, e.id)
		}
		// Only evaluate once all events at this instant are applied.
		if i+1 < len(events) && events[i+1].at.Equal(e.at) {
			continue
		}
		if len(active) > tuners {
			if cur == nil {
				cur = &Conflict{Start: e.at, Tuners: tuners}
			}
			for id := range active {
				if !slices.Contains(cur.Recordings, id) {
					cur.Recordings = append(cur.Recordings, id)
				}
			}
		} else if cur != nil {
			cur.End = e.at
			sort.Strings(cur.Recordings)
			out = append(out, *cur)
			cur = nil
		}
	}
	return out
}
