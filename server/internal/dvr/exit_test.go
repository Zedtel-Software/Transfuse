package dvr

import (
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

func TestInputFollowsTheChannelsExit(t *testing.T) {
	e, st := newEngine(t, 1)
	_ = st.PutExit(store.Exit{ID: "us", Name: "US", Kind: store.ExitSOCKS5, ProxyURL: "socks5://p:1080"})
	_ = st.PutExit(store.Exit{ID: "uk", Name: "UK", Kind: store.ExitSOCKS5, ProxyURL: "socks5://p:1081"})
	_ = st.PutChannel(store.Channel{ID: "c", Name: "C", StreamURL: "http://tv.example.com/c.m3u8"})

	if got, err := e.input("c", "http://tv.example.com/c.m3u8", "uk"); err != nil || got != "http://tv.example.com/c.m3u8" {
		t.Fatalf("a channel without an exit plays directly (the recording's own exit is only for channel-less streams): %q %v", got, err)
	}
	_ = st.SetChannelExit([]string{"c"}, "us")
	if _, err := e.input("c", "http://tv.example.com/c.m3u8", ""); err == nil || !strings.Contains(err.Error(), "aren't available") {
		t.Fatalf("no Route configured: %v", err)
	}
	e.cfg.Route = func(exit, u string) (string, error) { return "relay:" + exit + ":" + u, nil }
	if got, _ := e.input("c", "http://tv.example.com/c.m3u8", "uk"); got != "relay:us:http://tv.example.com/c.m3u8" {
		t.Fatalf("channel exit: %q", got)
	}
	if got, _ := e.input("", "http://radio.example.com/live", "uk"); got != "relay:uk:http://radio.example.com/live" {
		t.Fatalf("channel-less recording: %q", got)
	}

	// Scheduling validates the exit; a channel-less recording keeps it.
	r, _, err := e.Schedule(NewRecording{Title: "Show", StreamURL: "http://radio.example.com/live", Start: time.Now().Add(time.Hour), DurationSeconds: 60, Exit: "uk"})
	if err != nil || r.Exit != "uk" {
		t.Fatalf("schedule: %+v %v", r, err)
	}
	if _, _, err := e.Schedule(NewRecording{Title: "Show", StreamURL: "http://radio.example.com/live", Start: time.Now().Add(2 * time.Hour), DurationSeconds: 60, Exit: "nope"}); !errors.Is(err, ErrInvalid) {
		t.Fatalf("unknown exit: %v", err)
	}
}
