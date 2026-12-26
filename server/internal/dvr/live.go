package dvr

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/hlsutil"
	"github.com/Zedtel-Software/transfuse/server/internal/recorder"
	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

// Live TV: a session remuxes a channel to HLS (an EVENT playlist that keeps everything since
// tune-in, so players can pause and rewind: Time Warp). Viewers of the same channel share a
// session; it ends when nobody has kept it alive for LiveIdle. Sessions use tuners, and a
// recording that is due takes its tuner back from the oldest session.

// Live errors.
var (
	ErrNoTuner     = errors.New("all tuners are busy")
	ErrLiveStart   = errors.New("the channel did not start")
	ErrLiveEnded   = errors.New("the live session has ended")
	LiveIdle       = 2 * time.Minute
	LiveStartWait  = 25 * time.Second
	LiveMaxHours   = 12
	liveSegmentSec = 2
)

// LiveSession is one channel being watched. Viewers keep it alive with keepalives.
type LiveSession struct {
	ID          string    `json:"id"`
	ChannelID   string    `json:"channelId"`
	ChannelName string    `json:"channelName"`
	StartedAt   time.Time `json:"startedAt"`
	// RecordingID is set when the channel is being recorded: viewers watch the recording's
	// growing playlist and no extra tuner is used.
	RecordingID string `json:"recordingId,omitempty"`
	Viewers     int    `json:"viewers"`

	dir     string
	viewers map[string]time.Time // viewer id → last keepalive
}

func (s *LiveSession) snapshot() LiveSession {
	out := *s
	out.Viewers = len(s.viewers)
	out.viewers = nil
	return out
}

// liveState is kept on the Engine.
type liveState struct {
	rec      *recorder.Recorder
	sessions map[string]*LiveSession // by session id
	ended    map[string]string       // recently ended session id → reason
}

func (e *Engine) liveInit() {
	e.live = liveState{
		rec:      recorder.New(e.cfg.FFmpeg, e.cfg.Log.With("live", true)),
		sessions: map[string]*LiveSession{},
		ended:    map[string]string{},
	}
	e.live.rec.SegmentSeconds = liveSegmentSec
	e.live.rec.ProgressEvery = time.Second
	e.live.rec.MaxBackoff = 10 * time.Second
	_ = os.RemoveAll(e.liveRoot()) // sessions don't survive a restart
}

func (e *Engine) liveRoot() string { return filepath.Join(e.cfg.DataDir, "live") }

// BusyTuners counts recordings capturing plus live sessions that hold a tuner.
func (e *Engine) BusyTuners() int {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.busyLocked()
}

func (e *Engine) busyLocked() int {
	n := e.rec.ActiveCount()
	for _, s := range e.live.sessions {
		if s.RecordingID == "" {
			n++
		}
	}
	return n
}

// WatchLive joins (or starts) the channel's session and returns it with a new viewer id for
// keepalives. It waits until the playlist has video (up to LiveStartWait).
func (e *Engine) WatchLive(ctx context.Context, channelID string) (LiveSession, string, error) {
	ch, err := e.store.Channel(channelID)
	if err != nil {
		return LiveSession{}, "", err
	}
	now := e.now()
	viewer := store.NewID()

	// Already being recorded: share the recording.
	for _, r := range e.store.Recordings(store.StatusRecording) {
		if r.ChannelID == channelID || (r.ChannelID == "" && r.StreamURL == ch.StreamURL) {
			return e.shareRecording(ch, r, viewer, now), viewer, nil
		}
	}

	e.mu.Lock()
	for _, s := range e.live.sessions {
		if s.ChannelID == channelID && s.RecordingID == "" {
			s.viewers[viewer] = now
			out := s.snapshot()
			e.mu.Unlock()
			return out, viewer, e.waitForVideo(ctx, out)
		}
	}
	if e.busyLocked() >= e.cfg.Tuners {
		e.mu.Unlock()
		return LiveSession{}, "", fmt.Errorf("%w (%d of %d)", ErrNoTuner, e.cfg.Tuners, e.cfg.Tuners)
	}
	s := &LiveSession{ID: store.NewID(), ChannelID: ch.ID, ChannelName: ch.Name, StartedAt: now, viewers: map[string]time.Time{viewer: now}}
	s.dir = filepath.Join(e.liveRoot(), s.ID)
	e.live.sessions[s.ID] = s
	out := s.snapshot()
	e.mu.Unlock()

	input, err := e.input(ch.ID, ch.StreamURL, "")
	if err == nil {
		job := recorder.Job{ID: s.ID, StreamURL: input, Dir: s.dir, Until: now.Add(time.Duration(LiveMaxHours) * time.Hour)}
		err = e.live.rec.Start(job)
	}
	if err != nil {
		e.endLive(s.ID, "could not start: "+err.Error())
		return LiveSession{}, "", err
	}
	e.log.Info("live session started", "session", s.ID, "channel", ch.Name, "exit", ch.Exit)
	if err := e.waitForVideo(ctx, out); err != nil {
		e.endLive(s.ID, err.Error())
		return LiveSession{}, "", err
	}
	return out, viewer, nil
}

func (e *Engine) shareRecording(ch store.Channel, r store.Recording, viewer string, now time.Time) LiveSession {
	e.mu.Lock()
	defer e.mu.Unlock()
	for _, s := range e.live.sessions {
		if s.RecordingID == r.ID {
			s.viewers[viewer] = now
			return s.snapshot()
		}
	}
	started := now
	if r.StartedAt != nil {
		started = *r.StartedAt
	}
	s := &LiveSession{ID: store.NewID(), ChannelID: ch.ID, ChannelName: ch.Name, StartedAt: started, RecordingID: r.ID,
		viewers: map[string]time.Time{viewer: now}}
	e.live.sessions[s.ID] = s
	return s.snapshot()
}

// waitForVideo blocks until the session's playlist lists at least two segments.
func (e *Engine) waitForVideo(ctx context.Context, s LiveSession) error {
	if s.RecordingID != "" {
		return nil
	}
	deadline := time.Now().Add(LiveStartWait)
	for {
		if info, err := hlsutil.Read(filepath.Join(s.dir, "index.m3u8")); err == nil && info.Segments >= 2 {
			return nil
		}
		if why := e.liveEnded(s.ID); why != "" {
			return fmt.Errorf("%w: %s", ErrLiveEnded, why)
		}
		if time.Now().After(deadline) {
			return fmt.Errorf("%w within %s", ErrLiveStart, LiveStartWait)
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(250 * time.Millisecond):
		}
	}
}

// LiveSessionInfo returns a session, or ErrLiveEnded with the reason. With a viewer id it is
// that viewer's keepalive.
func (e *Engine) LiveSessionInfo(id, viewer string) (LiveSession, error) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if s, ok := e.live.sessions[id]; ok {
		if viewer != "" {
			s.viewers[viewer] = e.now()
		}
		return s.snapshot(), nil
	}
	if why, ok := e.live.ended[id]; ok {
		return LiveSession{}, fmt.Errorf("%w: %s", ErrLiveEnded, why)
	}
	return LiveSession{}, store.ErrNotFound
}

// LiveSessions lists active sessions.
func (e *Engine) LiveSessions() []LiveSession {
	e.mu.Lock()
	defer e.mu.Unlock()
	out := make([]LiveSession, 0, len(e.live.sessions))
	for _, s := range e.live.sessions {
		out = append(out, s.snapshot())
	}
	sort.Slice(out, func(i, j int) bool { return out[i].StartedAt.Before(out[j].StartedAt) })
	return out
}

// LiveDir is where a session's playlist and segments are (the recording's for shared sessions).
func (e *Engine) LiveDir(s LiveSession) string {
	if s.RecordingID != "" {
		if r, err := e.store.Recording(s.RecordingID); err == nil {
			return e.Dir(r)
		}
	}
	return s.dir
}

// LeaveLive removes a viewer; the session ends when its last viewer leaves. An empty viewer
// ends the session for everyone (web admin).
func (e *Engine) LeaveLive(id, viewer string) error {
	e.mu.Lock()
	s, ok := e.live.sessions[id]
	if ok && viewer != "" {
		delete(s.viewers, viewer)
	}
	last := ok && (viewer == "" || len(s.viewers) == 0)
	e.mu.Unlock()
	if !ok {
		return store.ErrNotFound
	}
	if last {
		e.endLive(id, "stopped by the viewer")
	}
	return nil
}

func (e *Engine) liveEnded(id string) string {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.live.ended[id]
}

func (e *Engine) endLive(id, why string) {
	e.mu.Lock()
	s, ok := e.live.sessions[id]
	if ok {
		delete(e.live.sessions, id)
		e.live.ended[id] = why
		if len(e.live.ended) > 200 {
			e.live.ended = map[string]string{id: why}
		}
	}
	e.mu.Unlock()
	if !ok {
		return
	}
	if s.RecordingID == "" {
		e.live.rec.Stop(id)
		_ = os.RemoveAll(s.dir)
	}
	e.log.Info("live session ended", "session", id, "channel", s.ChannelName, "reason", why)
}

// tickLive ends idle sessions, sessions whose shared recording finished, and frees a tuner for a
// recording that is due.
func (e *Engine) tickLive(now time.Time, needTuner bool) {
	var idle, done []string
	var oldest *LiveSession
	e.mu.Lock()
	for id, s := range e.live.sessions {
		for v, seen := range s.viewers {
			if now.Sub(seen) > LiveIdle {
				delete(s.viewers, v)
			}
		}
		switch {
		case len(s.viewers) == 0:
			idle = append(idle, id)
		case s.RecordingID != "":
			if r, err := e.store.Recording(s.RecordingID); err != nil || r.Status != store.StatusRecording {
				done = append(done, id)
			}
		default:
			if oldest == nil || s.StartedAt.Before(oldest.StartedAt) {
				oldest = s
			}
		}
	}
	free := e.cfg.Tuners - e.busyLocked()
	e.mu.Unlock()
	for _, id := range idle {
		e.endLive(id, "nobody was watching")
	}
	for _, id := range done {
		e.endLive(id, "the recording it was watching finished")
	}
	if needTuner && free <= 0 && oldest != nil {
		e.endLive(oldest.ID, "a scheduled recording needed the tuner")
	}
}

func (e *Engine) stopAllLive() {
	for _, s := range e.LiveSessions() {
		e.endLive(s.ID, "the server is shutting down")
	}
}
