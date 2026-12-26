package recorder

import (
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"testing"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/hlsutil"
)

// makeSource writes a 30-second H.264/AAC HLS stream to dir with ffmpeg's test sources.
func makeSource(t *testing.T, dir string) {
	t.Helper()
	cmd := exec.Command("ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
		"-f", "lavfi", "-i", "testsrc=size=320x180:rate=25",
		"-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000",
		"-t", "30", "-c:v", "libx264", "-preset", "ultrafast", "-g", "50", "-c:a", "aac",
		"-f", "hls", "-hls_time", "2", "-hls_playlist_type", "vod",
		filepath.Join(dir, "index.m3u8"))
	if out, err := cmd.CombinedOutput(); err != nil {
		t.Fatalf("making test source: %v\n%s", err, out)
	}
}

func needFFmpeg(t *testing.T) {
	if _, err := exec.LookPath("ffmpeg"); err != nil {
		t.Skip("ffmpeg not installed")
	}
}

func newRecorder(t *testing.T) (*Recorder, chan Result) {
	r := New("ffmpeg", slog.New(slog.NewTextHandler(io.Discard, nil)))
	r.SegmentSeconds = 2
	r.ProgressEvery = 500 * time.Millisecond
	results := make(chan Result, 1)
	r.OnDone = func(res Result) { results <- res }
	return r, results
}

func TestRecordsHLSUntilEnd(t *testing.T) {
	needFFmpeg(t)
	src := t.TempDir()
	makeSource(t, src)
	srv := httptest.NewServer(http.FileServer(http.Dir(src)))
	defer srv.Close()

	r, results := newRecorder(t)
	progress := make(chan Progress, 100)
	r.OnProgress = func(p Progress) { progress <- p }
	out := filepath.Join(t.TempDir(), "rec")
	if err := r.Start(Job{ID: "r1", StreamURL: srv.URL + "/index.m3u8", Dir: out, Until: time.Now().Add(6 * time.Second)}); err != nil {
		t.Fatal(err)
	}
	if !r.Running("r1") {
		t.Error("should be running")
	}
	var res Result
	select {
	case res = <-results:
	case <-time.After(40 * time.Second):
		t.Fatal("timed out")
	}
	if res.Err != nil {
		t.Fatalf("capture failed: %v", res.Err)
	}
	info, err := hlsutil.Read(filepath.Join(out, "index.m3u8"))
	if err != nil {
		t.Fatal(err)
	}
	if !info.Ended || info.Segments == 0 || info.Seconds < 3 {
		t.Errorf("playlist = %+v", info)
	}
	if res.Bytes == 0 || r.Running("r1") {
		t.Errorf("result = %+v", res)
	}
}

func TestStopEarly(t *testing.T) {
	needFFmpeg(t)
	src := t.TempDir()
	makeSource(t, src)
	srv := httptest.NewServer(http.FileServer(http.Dir(src)))
	defer srv.Close()

	r, results := newRecorder(t)
	out := filepath.Join(t.TempDir(), "rec")
	_ = r.Start(Job{ID: "r2", StreamURL: srv.URL + "/index.m3u8", Dir: out, Until: time.Now().Add(time.Hour)})
	time.Sleep(2 * time.Second)
	r.Stop("r2")
	res := <-results
	if !res.Stopped {
		t.Errorf("result = %+v", res)
	}
	info, _ := hlsutil.Read(filepath.Join(out, "index.m3u8"))
	if !info.Ended {
		t.Error("stopped recording should still be finalised")
	}
}

func TestBadStreamFails(t *testing.T) {
	needFFmpeg(t)
	srv := httptest.NewServer(http.NotFoundHandler())
	defer srv.Close()

	r, results := newRecorder(t)
	r.MaxBackoff = 500 * time.Millisecond
	out := filepath.Join(t.TempDir(), "rec")
	_ = r.Start(Job{ID: "r3", StreamURL: srv.URL + "/missing.m3u8", Dir: out, Until: time.Now().Add(4 * time.Second)})
	res := <-results
	if res.Err == nil {
		t.Errorf("expected failure, got %+v", res)
	}
	if res.Attempts < 2 {
		t.Errorf("should retry, attempts = %d", res.Attempts)
	}
	if _, err := os.Stat(out); err != nil {
		t.Errorf("output dir should exist: %v", err)
	}
}

// A recording must be watchable while it records: index.m3u8 is kept current (no ENDLIST).
func TestPlaylistIsWatchableWhileRecording(t *testing.T) {
	needFFmpeg(t)
	src := t.TempDir()
	live := exec.Command("ffmpeg", "-hide_banner", "-loglevel", "error", "-re",
		"-f", "lavfi", "-i", "testsrc=size=320x180:rate=25", "-c:v", "libx264", "-preset", "ultrafast", "-g", "25",
		"-f", "hls", "-hls_time", "1", "-hls_list_size", "6", "-hls_flags", "delete_segments", filepath.Join(src, "live.m3u8"))
	if err := live.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() { _ = live.Process.Kill(); _ = live.Wait() }()
	srv := httptest.NewServer(http.FileServer(http.Dir(src)))
	defer srv.Close()
	for i := 0; i < 50; i++ {
		if _, err := os.Stat(filepath.Join(src, "live.m3u8")); err == nil {
			break
		}
		time.Sleep(100 * time.Millisecond)
	}

	r, results := newRecorder(t)
	r.SegmentSeconds = 1
	out := filepath.Join(t.TempDir(), "rec")
	_ = r.Start(Job{ID: "r4", StreamURL: srv.URL + "/live.m3u8", Dir: out, Until: time.Now().Add(time.Hour)})
	var info hlsutil.Info
	for i := 0; i < 80; i++ {
		info, _ = hlsutil.Read(filepath.Join(out, "index.m3u8"))
		if info.Segments >= 2 {
			break
		}
		time.Sleep(100 * time.Millisecond)
	}
	if info.Segments < 2 || info.Ended {
		t.Errorf("mid-recording playlist = %+v", info)
	}
	r.Stop("r4")
	<-results
}
