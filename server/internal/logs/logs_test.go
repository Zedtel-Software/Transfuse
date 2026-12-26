package logs

import (
	"io"
	"log/slog"
	"testing"
	"time"
)

func TestBufferQueryAndRedaction(t *testing.T) {
	buf := NewBuffer(3)
	log := slog.New(NewHandler(io.Discard, buf, slog.LevelDebug))
	log.Debug("noise")
	log.Info("GET /api/v1/recordings/x/hls/index.m3u8?token=abcdef123&x=1")
	log.Warn("ffmpeg exited", "recording", "r1")
	log.Error("disk full")

	all := buf.Query("debug", "", 0)
	if len(all) != 3 {
		t.Fatalf("ring should keep 3, got %d", len(all))
	}
	if all[0].Message != "GET /api/v1/recordings/x/hls/index.m3u8?token=•••&x=1" {
		t.Errorf("token not redacted: %q", all[0].Message)
	}
	if got := buf.Query("warn", "", 0); len(got) != 2 {
		t.Errorf("warn filter: %d", len(got))
	}
	if got := buf.Query("info", "FFMPEG", 0); len(got) != 1 || got[0].Message != "ffmpeg exited recording=r1" {
		t.Errorf("text filter: %+v", got)
	}
}

func TestSubscribe(t *testing.T) {
	buf := NewBuffer(10)
	ch, cancel := buf.Subscribe()
	defer cancel()
	slog.New(NewHandler(io.Discard, buf, slog.LevelInfo)).Info("hello")
	select {
	case e := <-ch:
		if e.Message != "hello" {
			t.Errorf("got %q", e.Message)
		}
	case <-time.After(time.Second):
		t.Fatal("no entry")
	}
}
