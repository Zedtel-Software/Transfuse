// Package recorder captures live streams to HLS with ffmpeg, reconnecting on failure.
package recorder

import (
	"context"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/hlsutil"
)

// Job describes one capture.
type Job struct {
	ID        string
	StreamURL string
	Dir       string // absolute output directory
	Until     time.Time
}

// Result is reported when a capture ends.
type Result struct {
	ID       string
	Seconds  float64
	Bytes    int64
	Stopped  bool // stopped by a user before Until
	Err      error
	Attempts int
}

// Progress is reported periodically while recording.
type Progress struct {
	ID      string
	Seconds float64
	Bytes   int64
}

// Recorder runs ffmpeg captures.
type Recorder struct {
	FFmpeg         string
	SegmentSeconds int
	MaxBackoff     time.Duration
	ProgressEvery  time.Duration
	Log            *slog.Logger
	OnProgress     func(Progress)
	OnDone         func(Result)
	mu             sync.Mutex
	running        map[string]*capture
}

type capture struct {
	job     Job
	stop    chan struct{}
	done    chan struct{}
	stopped bool
}

func New(ffmpeg string, log *slog.Logger) *Recorder {
	return &Recorder{
		FFmpeg:         ffmpeg,
		SegmentSeconds: 6,
		MaxBackoff:     30 * time.Second,
		ProgressEvery:  3 * time.Second,
		Log:            log,
		running:        map[string]*capture{},
	}
}

// Running reports whether a capture is active.
func (r *Recorder) Running(id string) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	_, ok := r.running[id]
	return ok
}

// ActiveCount returns the number of running captures.
func (r *Recorder) ActiveCount() int {
	r.mu.Lock()
	defer r.mu.Unlock()
	return len(r.running)
}

// Start begins a capture in the background. It is a no-op if already running.
func (r *Recorder) Start(job Job) error {
	if err := os.MkdirAll(job.Dir, 0o755); err != nil {
		return err
	}
	r.mu.Lock()
	if _, ok := r.running[job.ID]; ok {
		r.mu.Unlock()
		return nil
	}
	c := &capture{job: job, stop: make(chan struct{}), done: make(chan struct{})}
	r.running[job.ID] = c
	r.mu.Unlock()
	go r.run(c)
	return nil
}

// Stop ends a capture early and waits for ffmpeg to finish writing.
func (r *Recorder) Stop(id string) {
	r.mu.Lock()
	c, ok := r.running[id]
	if ok && !c.stopped {
		c.stopped = true
		close(c.stop)
	}
	r.mu.Unlock()
	if ok {
		<-c.done
	}
}

// StopAll stops every capture (server shutdown).
func (r *Recorder) StopAll() {
	r.mu.Lock()
	ids := make([]string, 0, len(r.running))
	for id := range r.running {
		ids = append(ids, id)
	}
	r.mu.Unlock()
	var wg sync.WaitGroup
	for _, id := range ids {
		wg.Add(1)
		go func(id string) { defer wg.Done(); r.Stop(id) }(id)
	}
	wg.Wait()
}

func (r *Recorder) run(c *capture) {
	defer close(c.done)
	job := c.job
	log := r.Log.With("recording", job.ID)
	playlist := filepath.Join(job.Dir, "index.m3u8")
	backoff := 2 * time.Second
	attempts := 0
	var lastErr error

	progressCtx, cancelProgress := context.WithCancel(context.Background())
	go r.reportProgress(progressCtx, job, playlist)

loop:
	for time.Now().Before(job.Until) {
		select {
		case <-c.stop:
			break loop
		default:
		}
		attempts++
		part := len(hlsutil.Parts(job.Dir))
		started := time.Now()
		err := r.runOnce(job, part, c.stop, log)
		_ = hlsutil.Merge(job.Dir, false)
		if err == nil {
			break // stopped cleanly (time reached or user stop)
		}
		lastErr = err
		if time.Now().After(job.Until) {
			break
		}
		if time.Since(started) > 2*time.Minute {
			backoff = 2 * time.Second // it was healthy for a while; retry quickly
		}
		log.Warn("stream interrupted, reconnecting", "attempt", attempts, "in", backoff.String(), "err", err.Error())
		select {
		case <-c.stop:
			break loop
		case <-time.After(backoff):
		}
		backoff = min(backoff*2, r.MaxBackoff)
	}
	cancelProgress()

	_ = hlsutil.Merge(job.Dir, true)
	_ = hlsutil.Finalise(playlist)
	info, readErr := hlsutil.Read(playlist)
	res := Result{ID: job.ID, Seconds: info.Seconds, Bytes: hlsutil.DirSize(job.Dir), Stopped: c.stopped, Attempts: attempts}
	switch {
	case info.Segments == 0 && lastErr != nil:
		res.Err = lastErr
	case info.Segments == 0 && readErr != nil:
		res.Err = fmt.Errorf("no video was captured: %w", readErr)
	}

	r.mu.Lock()
	delete(r.running, job.ID)
	r.mu.Unlock()
	log.Info("capture finished", "seconds", int(res.Seconds), "attempts", attempts, "stopped", res.Stopped)
	if r.OnDone != nil {
		r.OnDone(res)
	}
}

// runOnce runs ffmpeg into part playlist `part` until Until, a stop request, or a failure.
// It returns nil when ffmpeg was asked to stop and exited, or an error when the stream failed.
//
// The end is enforced by wall-clock time, not ffmpeg's -t: a live HLS input starts a few
// segments behind the live edge and reads that backlog faster than real time, so -t (media
// time) would end early. -t is only a ceiling in case ffmpeg ignores "q".
func (r *Recorder) runOnce(job Job, part int, stop <-chan struct{}, log *slog.Logger) error {
	remaining := time.Until(job.Until)
	if remaining <= 0 {
		return nil
	}
	args := r.args(job, part, remaining+2*time.Minute)
	cmd := exec.Command(r.FFmpeg, args...)
	stdin, err := cmd.StdinPipe()
	if err != nil {
		return err
	}
	stderr := &tailBuffer{max: 4096}
	cmd.Stderr = stderr
	if err := cmd.Start(); err != nil {
		return fmt.Errorf("starting ffmpeg: %w", err)
	}
	exited := make(chan error, 1)
	go func() { exited <- cmd.Wait() }()

	timer := time.NewTimer(remaining)
	defer timer.Stop()
	select {
	case err := <-exited:
		if time.Now().Add(time.Second).After(job.Until) {
			return nil // reached the end (-t elapsed)
		}
		if err == nil {
			return errors.New("stream ended early")
		}
		return fmt.Errorf("ffmpeg: %v: %s", err, stderr.String())
	case <-stop:
	case <-timer.C:
	}
	// Ask ffmpeg to finish cleanly so it writes #EXT-X-ENDLIST; kill if it won't.
	_, _ = io.WriteString(stdin, "q\n")
	_ = stdin.Close()
	select {
	case <-exited:
	case <-time.After(10 * time.Second):
		_ = cmd.Process.Kill()
		<-exited
	}
	return nil
}

func (r *Recorder) args(job Job, part int, ceiling time.Duration) []string {
	args := []string{"-hide_banner", "-loglevel", "error", "-y"}
	lower := strings.ToLower(job.StreamURL)
	if strings.HasPrefix(lower, "http://") || strings.HasPrefix(lower, "https://") {
		args = append(args,
			"-reconnect", "1", "-reconnect_streamed", "1", "-reconnect_on_network_error", "1",
			"-reconnect_delay_max", "5", "-rw_timeout", "15000000",
			"-user_agent", "TransfuseServer/1.0")
	}
	segment := r.SegmentSeconds
	if segment <= 0 {
		segment = 6
	}
	args = append(args,
		"-i", job.StreamURL,
		"-t", strconv.FormatFloat(ceiling.Seconds(), 'f', 0, 64),
		"-map", "0:v?", "-map", "0:a?",
		"-c", "copy",
		"-f", "hls",
		"-hls_time", strconv.Itoa(segment),
		"-hls_list_size", "0",
		"-hls_playlist_type", "event",
		"-hls_flags", "independent_segments+program_date_time",
		"-start_number", strconv.Itoa(hlsutil.NextSegmentNumber(job.Dir)),
		"-hls_segment_filename", filepath.Join(job.Dir, "seg_%05d.ts"),
		filepath.Join(job.Dir, hlsutil.PartName(part)),
	)
	return args
}

func (r *Recorder) reportProgress(ctx context.Context, job Job, playlist string) {
	every := r.ProgressEvery
	if every <= 0 {
		every = 5 * time.Second
	}
	t := time.NewTicker(every)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			// Keep index.m3u8 current so the recording can be watched while it records.
			_ = hlsutil.Merge(job.Dir, false)
			if info, err := hlsutil.Read(playlist); err == nil && r.OnProgress != nil {
				r.OnProgress(Progress{ID: job.ID, Seconds: info.Seconds, Bytes: hlsutil.DirSize(job.Dir)})
			}
		}
	}
}

// tailBuffer keeps the last `max` bytes written (ffmpeg's error output).
type tailBuffer struct {
	mu  sync.Mutex
	buf []byte
	max int
}

func (t *tailBuffer) Write(p []byte) (int, error) {
	t.mu.Lock()
	defer t.mu.Unlock()
	t.buf = append(t.buf, p...)
	if len(t.buf) > t.max {
		t.buf = t.buf[len(t.buf)-t.max:]
	}
	return len(p), nil
}

func (t *tailBuffer) String() string {
	t.mu.Lock()
	defer t.mu.Unlock()
	return strings.TrimSpace(string(t.buf))
}
