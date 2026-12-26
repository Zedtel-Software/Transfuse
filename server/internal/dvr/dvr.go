// Package dvr is the recording engine: it turns schedules into ffmpeg captures and
// post-processes finished recordings (commercial markers, uploads, exports).
package dvr

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/comskip"
	"github.com/Zedtel-Software/transfuse/server/internal/export"
	"github.com/Zedtel-Software/transfuse/server/internal/hlsutil"
	"github.com/Zedtel-Software/transfuse/server/internal/recorder"
	"github.com/Zedtel-Software/transfuse/server/internal/schedule"
	"github.com/Zedtel-Software/transfuse/server/internal/storage"
	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

// Errors returned to API callers.
var (
	ErrInvalid  = errors.New("invalid request")
	ErrConflict = errors.New("not enough tuners")
	ErrState    = errors.New("not allowed in the recording's current state")
)

// Config for the engine.
type Config struct {
	Tuners           int
	DataDir          string
	FFmpeg           string
	Commercials      bool
	Detector         comskip.Detector
	Storage          *storage.Manager
	Log              *slog.Logger
	PaddingBefore    time.Duration
	PaddingAfter     time.Duration
	OnRecordingEvent func(store.Recording) // e.g. push notifications
	// Route returns the URL ffmpeg should open to read streamURL through a VPN exit (the
	// loopback relay). Nil: exits aren't available.
	Route func(exit, streamURL string) (string, error)
}

// Engine runs the DVR.
type Engine struct {
	cfg   Config
	store *store.Store
	rec   *recorder.Recorder
	log   *slog.Logger
	now   func() time.Time

	mu         sync.Mutex
	processing map[string]bool
	wg         sync.WaitGroup
	shutdown   atomic.Bool // captures stopped by shutdown resume on the next start
	live       liveState   // live TV sessions (live.go), guarded by mu
}

func New(cfg Config, st *store.Store) *Engine {
	if cfg.Tuners <= 0 {
		cfg.Tuners = 2
	}
	e := &Engine{cfg: cfg, store: st, log: cfg.Log, now: time.Now, processing: map[string]bool{}}
	e.rec = recorder.New(cfg.FFmpeg, cfg.Log)
	e.rec.OnProgress = e.onProgress
	e.rec.OnDone = e.onDone
	e.liveInit()
	e.live.rec.OnDone = func(res recorder.Result) { e.endLive(res.ID, "the stream ended") }
	return e
}

// Tuners is the configured number of simultaneous recordings.
func (e *Engine) Tuners() int { return e.cfg.Tuners }

// Active is the number of recordings capturing right now.
func (e *Engine) Active() int { return e.rec.ActiveCount() }

// Run ticks the scheduler until ctx ends, then stops captures cleanly.
func (e *Engine) Run(ctx context.Context) {
	e.recover()
	t := time.NewTicker(time.Second)
	defer t.Stop()
	for {
		e.Tick()
		select {
		case <-ctx.Done():
			e.log.Info("stopping captures; they resume when the server starts again")
			e.shutdown.Store(true)
			e.stopAllLive()
			e.rec.StopAll()
			e.wg.Wait()
			return
		case <-t.C:
		}
	}
}

// recover handles recordings left "recording" by a crash or restart.
func (e *Engine) recover() {
	now := e.now()
	for _, r := range e.store.Recordings(store.StatusRecording) {
		if now.Before(r.End()) {
			e.log.Info("resuming interrupted recording", "recording", r.ID, "title", r.Title)
			e.start(r)
			continue
		}
		dir := e.Dir(r)
		_ = hlsutil.Merge(dir, true)
		_ = hlsutil.Finalise(filepath.Join(dir, "index.m3u8"))
		e.onDone(recorder.Result{ID: r.ID, Seconds: r.CapturedSeconds, Bytes: r.Bytes})
	}
}

// Tick materialises series and starts due recordings. Safe to call repeatedly.
func (e *Engine) Tick() {
	now := e.now()
	e.materialiseSeries(now)
	needTuner := false
	defer func() { e.tickLive(now, needTuner) }()
	for _, r := range e.store.Recordings(store.StatusScheduled) {
		startAt := r.Start.Add(-e.cfg.PaddingBefore)
		endAt := r.End().Add(e.cfg.PaddingAfter)
		switch {
		case !now.Before(endAt):
			_, _ = e.store.UpdateRecording(r.ID, func(x *store.Recording) {
				x.Status = store.StatusFailed
				x.Error = "missed: the server was not running or no tuner was free"
			})
			e.log.Warn("missed recording", "recording", r.ID, "title", r.Title)
		case !now.Before(startAt):
			if e.BusyTuners() >= e.cfg.Tuners {
				needTuner = true // live TV gives a tuner back; otherwise the conflict API warned ahead of time
				continue
			}
			e.start(r)
		}
	}
}

func (e *Engine) start(r store.Recording) {
	target, _ := e.cfg.Storage.Get(r.Target)
	target, abs := e.cfg.Storage.RecordDir(target, r.Dir)
	now := e.now()
	updated, err := e.store.UpdateRecording(r.ID, func(x *store.Recording) {
		x.Status = store.StatusRecording
		x.Target = target.ID
		if x.StartedAt == nil {
			x.StartedAt = &now
		}
		x.Error = ""
	})
	if err != nil {
		return
	}
	input, err := e.input(r.ChannelID, r.StreamURL, r.Exit)
	if err == nil {
		job := recorder.Job{ID: r.ID, StreamURL: input, Dir: abs, Until: r.End().Add(e.cfg.PaddingAfter)}
		err = e.rec.Start(job)
	}
	if err != nil {
		failed, _ := e.store.UpdateRecording(r.ID, func(x *store.Recording) {
			x.Status = store.StatusFailed
			x.Error = err.Error()
		})
		e.log.Error("could not start recording", "recording", r.ID, "err", err.Error())
		e.notify(failed)
		return
	}
	e.log.Info("recording started", "recording", r.ID, "title", r.Title, "target", target.ID, "exit", e.exitFor(r.ChannelID, r.Exit))
	e.notify(updated)
}

func (e *Engine) onProgress(p recorder.Progress) {
	_, _ = e.store.UpdateRecording(p.ID, func(x *store.Recording) {
		x.CapturedSeconds = p.Seconds
		x.Bytes = p.Bytes
	})
}

func (e *Engine) onDone(res recorder.Result) {
	// Registered before the recording reads as finished, so Wait also covers what follows.
	e.wg.Add(1)
	defer e.wg.Done()
	now := e.now()
	if e.shutdown.Load() && res.Stopped && res.Err == nil {
		r, err := e.store.UpdateRecording(res.ID, func(x *store.Recording) {
			x.CapturedSeconds, x.Bytes = res.Seconds, res.Bytes
		})
		if err == nil && r.Status == store.StatusRecording && now.Before(r.End()) {
			return // left "recording": recover() resumes it on the next start
		}
	}
	r, err := e.store.UpdateRecording(res.ID, func(x *store.Recording) {
		if x.Status == store.StatusCancelled {
			return
		}
		x.EndedAt = &now
		if res.Seconds > 0 {
			x.CapturedSeconds = res.Seconds
		}
		if res.Bytes > 0 {
			x.Bytes = res.Bytes
		}
		switch {
		case res.Err != nil:
			x.Status = store.StatusFailed
			x.Error = res.Err.Error()
		case res.Stopped && now.Before(x.End()):
			x.Status = store.StatusStopped
		default:
			x.Status = store.StatusCompleted
		}
	})
	if err != nil {
		return
	}
	e.log.Info("recording finished", "recording", r.ID, "status", string(r.Status), "seconds", int(r.CapturedSeconds))
	e.notify(r)
	if r.Status == store.StatusCompleted || r.Status == store.StatusStopped {
		if r.SeriesID != "" {
			e.pruneSeries(r.SeriesID)
		}
		e.wg.Add(1)
		go func() {
			defer e.wg.Done()
			e.postProcess(r.ID)
		}()
	}
}

// postProcess runs commercial detection and uploads for a finished recording.
func (e *Engine) postProcess(id string) {
	e.mu.Lock()
	if e.processing[id] {
		e.mu.Unlock()
		return
	}
	e.processing[id] = true
	e.mu.Unlock()
	defer func() {
		e.mu.Lock()
		delete(e.processing, id)
		e.mu.Unlock()
	}()

	r, err := e.store.Recording(id)
	if err != nil {
		return
	}
	dir := e.cfg.Storage.Abs(r.Target, r.Dir)
	ctx := context.Background()

	switch {
	case !e.cfg.Commercials:
		e.setCommercialStatus(id, "disabled", nil)
	case !e.cfg.Detector.Available():
		e.setCommercialStatus(id, "unavailable", nil)
		e.log.Warn("commercial detection is on but comskip was not found", "path", e.cfg.Detector.Comskip)
	default:
		e.setCommercialStatus(id, "running", nil)
		segments, err := e.cfg.Detector.Detect(ctx, dir)
		if err != nil {
			e.setCommercialStatus(id, "failed", nil)
			e.log.Error("commercial detection failed", "recording", id, "err", err.Error())
		} else {
			e.setCommercialStatus(id, "done", segments)
			e.log.Info("commercial detection finished", "recording", id, "breaks", len(segments))
			if r2, err := e.store.Recording(id); err == nil {
				e.notify(r2)
			}
		}
	}

	target, ok := e.cfg.Storage.Get(r.Target)
	if ok && target.Kind == storage.KindRclone {
		_, _ = e.store.UpdateRecording(id, func(x *store.Recording) { x.UploadStatus = "uploading" })
		err := e.cfg.Storage.Upload(ctx, target, dir, r.Dir)
		status := "uploaded"
		if err != nil {
			status = "failed: " + err.Error()
			e.log.Error("upload failed", "recording", id, "target", target.ID, "err", err.Error())
		}
		_, _ = e.store.UpdateRecording(id, func(x *store.Recording) { x.UploadStatus = status })
	}
}

func (e *Engine) setCommercialStatus(id, status string, segments []store.Segment) {
	_, _ = e.store.UpdateRecording(id, func(x *store.Recording) {
		x.CommercialStatus = status
		if segments != nil || status == "done" {
			x.Commercials = segments
		}
	})
}

func (e *Engine) notify(r store.Recording) {
	if e.cfg.OnRecordingEvent != nil {
		e.cfg.OnRecordingEvent(r)
	}
}

// MARK: Scheduling

// exitFor is the VPN exit a stream uses when it starts: the channel's (so changing a
// channel's exit applies to recordings already scheduled), else the recording's own.
func (e *Engine) exitFor(channelID, fallback string) string {
	if channelID != "" {
		if c, err := e.store.Channel(channelID); err == nil {
			return c.Exit
		}
	}
	return fallback
}

// input is what ffmpeg opens: the stream itself, or the relay through its VPN exit.
func (e *Engine) input(channelID, streamURL, fallbackExit string) (string, error) {
	exit := e.exitFor(channelID, fallbackExit)
	if exit == "" {
		return streamURL, nil
	}
	if e.cfg.Route == nil {
		return "", errors.New("this stream uses a VPN exit, but exits aren't available on this server")
	}
	return e.cfg.Route(exit, streamURL)
}

// NewRecording is a one-off schedule request.
type NewRecording struct {
	Title           string    `json:"title"`
	ChannelID       string    `json:"channelId,omitempty"`
	StreamURL       string    `json:"streamUrl,omitempty"`
	ProgrammeID     string    `json:"programmeId,omitempty"`
	Start           time.Time `json:"start"`
	DurationSeconds int       `json:"durationSeconds"`
	Target          string    `json:"target,omitempty"`
	Exit            string    `json:"exit,omitempty"`  // VPN exit for a stream URL without a channel
	Force           bool      `json:"force,omitempty"` // schedule even if tuners conflict
	Profile         string    `json:"profile,omitempty"`
}

// Schedule creates a one-off recording. Returns ErrConflict (with the conflicts) when tuners
// would be oversubscribed, unless Force is set.
func (e *Engine) Schedule(req NewRecording) (store.Recording, []schedule.Conflict, error) {
	description := ""
	if req.ProgrammeID != "" {
		p, err := e.store.Programme(req.ProgrammeID)
		if err != nil {
			return store.Recording{}, nil, fmt.Errorf("%w: unknown programme", ErrInvalid)
		}
		if req.Title == "" {
			req.Title = p.Title
		}
		req.Start = p.Start
		req.DurationSeconds = int(p.Stop.Sub(p.Start).Seconds())
		description = p.Description
		if req.ChannelID == "" {
			req.ChannelID = e.channelForGuide(p.ChannelID)
		}
	}
	r, err := e.build(req.Title, req.ChannelID, req.StreamURL, req.Start, req.DurationSeconds, req.Target, "", req.Exit)
	if err != nil {
		return store.Recording{}, nil, err
	}
	r.ProgrammeID, r.Description, r.Profile = req.ProgrammeID, description, strings.TrimSpace(req.Profile)
	if !req.Force {
		if conflicts := e.conflictsWith(r); len(conflicts) > 0 {
			return r, conflicts, ErrConflict
		}
	}
	if err := e.store.PutRecording(r); err != nil {
		return store.Recording{}, nil, err
	}
	e.log.Info("recording scheduled", "recording", r.ID, "title", r.Title, "start", r.Start.Format(time.RFC3339))
	return r, nil, nil
}

// channelForGuide maps an XMLTV channel id to our channel id via tvg-id.
func (e *Engine) channelForGuide(tvgID string) string {
	for _, c := range e.store.Channels() {
		if c.TVGID == tvgID || c.ID == tvgID {
			return c.ID
		}
	}
	return ""
}

func (e *Engine) build(title, channelID, streamURL string, start time.Time, duration int, target, seriesID, exit string) (store.Recording, error) {
	if exit != "" {
		if _, err := e.store.Exit(exit); err != nil {
			return store.Recording{}, fmt.Errorf("%w: unknown VPN exit %q", ErrInvalid, exit)
		}
	}
	channelName := ""
	if channelID != "" {
		c, err := e.store.Channel(channelID)
		if err != nil {
			return store.Recording{}, fmt.Errorf("%w: unknown channel %q", ErrInvalid, channelID)
		}
		channelName = c.Name
		if streamURL == "" {
			streamURL = c.StreamURL
		}
	}
	switch {
	case strings.TrimSpace(streamURL) == "":
		return store.Recording{}, fmt.Errorf("%w: channelId or streamUrl is required", ErrInvalid)
	case start.IsZero():
		return store.Recording{}, fmt.Errorf("%w: start is required", ErrInvalid)
	case duration <= 0 || duration > 24*3600:
		return store.Recording{}, fmt.Errorf("%w: durationSeconds must be between 1 and 86400", ErrInvalid)
	}
	if title = strings.TrimSpace(title); title == "" {
		title = channelName
		if title == "" {
			title = "Recording"
		}
	}
	if target == "" {
		target = e.cfg.Storage.Active().ID
	} else if _, ok := e.cfg.Storage.Get(target); !ok {
		return store.Recording{}, fmt.Errorf("%w: unknown storage target %q", ErrInvalid, target)
	}
	id := store.NewID()
	return store.Recording{
		ID:               id,
		Title:            title,
		ChannelID:        channelID,
		ChannelName:      channelName,
		StreamURL:        streamURL,
		Exit:             exit,
		SeriesID:         seriesID,
		Start:            start.UTC(),
		DurationSeconds:  duration,
		Status:           store.StatusScheduled,
		Target:           target,
		Dir:              DirName(title, start, id),
		CommercialStatus: "pending",
		CreatedAt:        e.now(),
	}, nil
}

var unsafeChars = regexp.MustCompile(`[^A-Za-z0-9 ._()&'-]+`)

// DirName is "Title - 2026-07-10 2000 - id" (program name and date, like the files people browse).
func DirName(title string, start time.Time, id string) string {
	clean := strings.TrimSpace(unsafeChars.ReplaceAllString(title, " "))
	clean = strings.Join(strings.Fields(clean), " ")
	if len(clean) > 80 {
		clean = clean[:80]
	}
	if clean == "" {
		clean = "Recording"
	}
	return fmt.Sprintf("%s - %s - %s", clean, start.UTC().Format("2006-01-02 1504"), id)
}

func (e *Engine) conflictsWith(r store.Recording) []schedule.Conflict {
	all := append(e.store.Recordings(store.StatusScheduled, store.StatusRecording), r)
	var mine []schedule.Conflict
	for _, c := range schedule.Conflicts(all, e.cfg.Tuners) {
		for _, id := range c.Recordings {
			if id == r.ID {
				mine = append(mine, c)
				break
			}
		}
	}
	return mine
}

// Conflicts lists every upcoming tuner conflict.
func (e *Engine) Conflicts() []schedule.Conflict {
	return schedule.Conflicts(e.store.Recordings(store.StatusScheduled, store.StatusRecording), e.cfg.Tuners)
}

// NewSeries is a recurring schedule request.
type NewSeries struct {
	Title           string         `json:"title"`
	ChannelID       string         `json:"channelId,omitempty"`
	StreamURL       string         `json:"streamUrl,omitempty"`
	Weekdays        []time.Weekday `json:"weekdays"`
	StartLocal      string         `json:"startLocal"`
	DurationSeconds int            `json:"durationSeconds"`
	TimeZone        string         `json:"timeZone"`
	Target          string         `json:"target,omitempty"`
	Exit            string         `json:"exit,omitempty"`
	Profile         string         `json:"profile,omitempty"`
	KeepLatest      int            `json:"keepLatest,omitempty"`
}

// ScheduleSeries creates a recurring rule and its first occurrence.
func (e *Engine) ScheduleSeries(req NewSeries) (store.Series, error) {
	if req.ChannelID != "" {
		c, err := e.store.Channel(req.ChannelID)
		if err != nil {
			return store.Series{}, fmt.Errorf("%w: unknown channel", ErrInvalid)
		}
		if req.StreamURL == "" {
			req.StreamURL = c.StreamURL
		}
		if req.Title == "" {
			req.Title = c.Name
		}
	}
	s := store.Series{
		ID: store.NewID(), Title: strings.TrimSpace(req.Title), ChannelID: req.ChannelID, StreamURL: req.StreamURL,
		Weekdays: req.Weekdays, StartLocal: req.StartLocal, DurationSeconds: req.DurationSeconds,
		TimeZone: req.TimeZone, Target: req.Target, Exit: req.Exit, Profile: strings.TrimSpace(req.Profile),
		KeepLatest: req.KeepLatest, CreatedAt: e.now(),
	}
	if s.Target != "" {
		if _, ok := e.cfg.Storage.Get(s.Target); !ok {
			return store.Series{}, fmt.Errorf("%w: unknown storage target", ErrInvalid)
		}
	}
	if s.Exit != "" {
		if _, err := e.store.Exit(s.Exit); err != nil {
			return store.Series{}, fmt.Errorf("%w: unknown VPN exit", ErrInvalid)
		}
	}
	if err := schedule.Validate(s); err != nil {
		return store.Series{}, fmt.Errorf("%w: %v", ErrInvalid, err)
	}
	if err := e.store.PutSeries(s); err != nil {
		return store.Series{}, err
	}
	e.materialiseSeries(e.now())
	e.log.Info("series scheduled", "series", s.ID, "title", s.Title)
	return s, nil
}

// materialiseSeries keeps exactly one upcoming recording per active series.
func (e *Engine) materialiseSeries(now time.Time) {
	recordings := e.store.Recordings()
	for _, s := range e.store.Series() {
		if s.Cancelled {
			continue
		}
		hasUpcoming := false
		var lastStart time.Time
		for _, r := range recordings {
			if r.SeriesID != s.ID {
				continue
			}
			if r.Start.After(lastStart) {
				lastStart = r.Start
			}
			if !r.Status.Finished() && r.End().After(now) {
				hasUpcoming = true
			}
		}
		if hasUpcoming {
			continue
		}
		after := now
		if !lastStart.IsZero() && !lastStart.Before(now.Add(-24*time.Hour)) {
			// Don't recreate the occurrence that just finished or was cancelled.
			after = maxTime(now, lastStart.Add(time.Duration(s.DurationSeconds)*time.Second))
		}
		start, ok := schedule.NextOccurrence(s, after)
		if !ok || start.Equal(lastStart) {
			continue
		}
		r, err := e.build(s.Title, s.ChannelID, s.StreamURL, start, s.DurationSeconds, s.Target, s.ID, s.Exit)
		if err != nil {
			e.log.Error("could not schedule series occurrence", "series", s.ID, "err", err.Error())
			continue
		}
		r.Profile = s.Profile
		_ = e.store.PutRecording(r)
	}
}

func maxTime(a, b time.Time) time.Time {
	if a.After(b) {
		return a
	}
	return b
}

// CancelSeries stops a series. A recording in progress finishes; the next one is removed.
func (e *Engine) CancelSeries(id string) error {
	s, err := e.store.GetSeries(id)
	if err != nil {
		return err
	}
	s.Cancelled = true
	if err := e.store.PutSeries(s); err != nil {
		return err
	}
	for _, r := range e.store.Recordings(store.StatusScheduled) {
		if r.SeriesID == id {
			_ = e.store.DeleteRecording(r.ID)
		}
	}
	e.log.Info("series cancelled", "series", id)
	return nil
}

// SeriesPatch edits a series; omitted fields stay as they are. "" clears Target, Exit and
// Profile (record to the active storage, go direct, everyone's).
type SeriesPatch struct {
	Title           *string         `json:"title,omitempty"`
	ChannelID       *string         `json:"channelId,omitempty"`
	StreamURL       *string         `json:"streamUrl,omitempty"`
	Weekdays        *[]time.Weekday `json:"weekdays,omitempty"`
	StartLocal      *string         `json:"startLocal,omitempty"`
	DurationSeconds *int            `json:"durationSeconds,omitempty"`
	TimeZone        *string         `json:"timeZone,omitempty"`
	Target          *string         `json:"target,omitempty"`
	Exit            *string         `json:"exit,omitempty"`
	Profile         *string         `json:"profile,omitempty"`
	KeepLatest      *int            `json:"keepLatest,omitempty"`
}

// UpdateSeries edits a series rule and reschedules its pending occurrence. A recording in
// progress isn't changed; episodes already recorded keep their settings, except that a
// lower KeepLatest applies to them straight away.
func (e *Engine) UpdateSeries(id string, p SeriesPatch) (store.Series, error) {
	s, err := e.store.GetSeries(id)
	if err != nil {
		return store.Series{}, err
	}
	if s.Cancelled {
		return store.Series{}, fmt.Errorf("%w: the series was cancelled", ErrState)
	}
	if p.Title != nil && strings.TrimSpace(*p.Title) != "" {
		s.Title = strings.TrimSpace(*p.Title)
	}
	if p.ChannelID != nil && *p.ChannelID != s.ChannelID {
		if *p.ChannelID == "" {
			s.ChannelID = ""
		} else {
			c, err := e.store.Channel(*p.ChannelID)
			if err != nil {
				return store.Series{}, fmt.Errorf("%w: unknown channel", ErrInvalid)
			}
			s.ChannelID, s.StreamURL = c.ID, c.StreamURL
		}
	}
	if p.StreamURL != nil && strings.TrimSpace(*p.StreamURL) != "" {
		s.StreamURL = strings.TrimSpace(*p.StreamURL)
	}
	if p.Weekdays != nil {
		s.Weekdays = *p.Weekdays
	}
	if p.StartLocal != nil {
		s.StartLocal = *p.StartLocal
	}
	if p.DurationSeconds != nil {
		s.DurationSeconds = *p.DurationSeconds
	}
	if p.TimeZone != nil && *p.TimeZone != "" {
		s.TimeZone = *p.TimeZone
	}
	if p.Target != nil {
		if *p.Target != "" {
			if _, ok := e.cfg.Storage.Get(*p.Target); !ok {
				return store.Series{}, fmt.Errorf("%w: unknown storage target", ErrInvalid)
			}
		}
		s.Target = *p.Target
	}
	if p.Exit != nil {
		if *p.Exit != "" {
			if _, err := e.store.Exit(*p.Exit); err != nil {
				return store.Series{}, fmt.Errorf("%w: unknown VPN exit", ErrInvalid)
			}
		}
		s.Exit = *p.Exit
	}
	if p.Profile != nil {
		s.Profile = strings.TrimSpace(*p.Profile)
	}
	if p.KeepLatest != nil {
		if *p.KeepLatest < 0 {
			return store.Series{}, fmt.Errorf("%w: keepLatest can't be negative", ErrInvalid)
		}
		s.KeepLatest = *p.KeepLatest
	}
	if strings.TrimSpace(s.StreamURL) == "" {
		return store.Series{}, fmt.Errorf("%w: channelId or streamUrl is required", ErrInvalid)
	}
	if err := schedule.Validate(s); err != nil {
		return store.Series{}, fmt.Errorf("%w: %v", ErrInvalid, err)
	}
	if err := e.store.PutSeries(s); err != nil {
		return store.Series{}, err
	}
	for _, r := range e.store.Recordings(store.StatusScheduled) {
		if r.SeriesID == id {
			_ = e.store.DeleteRecording(r.ID)
		}
	}
	e.materialiseSeries(e.now())
	if p.Profile != nil {
		// Episodes already recorded move with the series.
		for _, r := range e.store.Recordings() {
			if r.SeriesID == id && r.Profile != s.Profile {
				_, _ = e.store.UpdateRecording(r.ID, func(x *store.Recording) { x.Profile = s.Profile })
			}
		}
	}
	e.pruneSeries(id)
	e.log.Info("series updated", "series", id, "title", s.Title)
	return s, nil
}

// pruneSeries deletes a series' oldest finished episodes beyond its KeepLatest.
func (e *Engine) pruneSeries(id string) {
	s, err := e.store.GetSeries(id)
	if err != nil || s.KeepLatest <= 0 {
		return
	}
	var done []store.Recording
	for _, r := range e.store.Recordings(store.StatusCompleted, store.StatusStopped) {
		if r.SeriesID == id {
			done = append(done, r)
		}
	}
	sort.Slice(done, func(i, j int) bool { return done[i].Start.After(done[j].Start) })
	for _, r := range done[min(len(done), s.KeepLatest):] {
		if err := e.Delete(r.ID); err != nil {
			e.log.Error("couldn't delete an old episode", "recording", r.ID, "err", err.Error())
			continue
		}
		e.log.Info("deleted an old episode", "series", id, "recording", r.ID, "keep", s.KeepLatest)
	}
}

// Patch edits a scheduled recording (name, start time, duration), or moves any recording
// to a profile ("" = everyone's).
type Patch struct {
	Title           *string    `json:"title,omitempty"`
	Start           *time.Time `json:"start,omitempty"`
	DurationSeconds *int       `json:"durationSeconds,omitempty"`
	Profile         *string    `json:"profile,omitempty"`
}

func (e *Engine) Update(id string, p Patch) (store.Recording, error) {
	r, err := e.store.Recording(id)
	if err != nil {
		return store.Recording{}, err
	}
	onlyProfile := p.Title == nil && p.Start == nil && p.DurationSeconds == nil
	if r.Status != store.StatusScheduled && !(r.Status == store.StatusRecording && p.Start == nil) && !onlyProfile {
		return store.Recording{}, ErrState
	}
	if p.DurationSeconds != nil && (*p.DurationSeconds <= 0 || *p.DurationSeconds > 24*3600) {
		return store.Recording{}, fmt.Errorf("%w: durationSeconds must be between 1 and 86400", ErrInvalid)
	}
	return e.store.UpdateRecording(id, func(x *store.Recording) {
		if p.Title != nil && strings.TrimSpace(*p.Title) != "" {
			x.Title = strings.TrimSpace(*p.Title)
		}
		if p.Start != nil {
			x.Start = p.Start.UTC()
		}
		if p.DurationSeconds != nil {
			x.DurationSeconds = *p.DurationSeconds
		}
		if p.Profile != nil {
			x.Profile = strings.TrimSpace(*p.Profile)
		}
	})
}

// Stop ends a recording in progress early (it is kept, as "stopped").
func (e *Engine) Stop(id string) (store.Recording, error) {
	r, err := e.store.Recording(id)
	if err != nil {
		return store.Recording{}, err
	}
	if r.Status != store.StatusRecording {
		return store.Recording{}, ErrState
	}
	e.rec.Stop(id)
	return e.store.Recording(id)
}

// Cancel removes a recording that hasn't started yet (kept as "cancelled" so series don't recreate it).
func (e *Engine) Cancel(id string) (store.Recording, error) {
	r, err := e.store.Recording(id)
	if err != nil {
		return store.Recording{}, err
	}
	if r.Status != store.StatusScheduled {
		return store.Recording{}, ErrState
	}
	return e.store.UpdateRecording(id, func(x *store.Recording) { x.Status = store.StatusCancelled })
}

// Delete removes a recording and its files.
func (e *Engine) Delete(id string) error {
	r, err := e.store.Recording(id)
	if err != nil {
		return err
	}
	if r.Status == store.StatusRecording {
		e.rec.Stop(id)
	}
	if r.Dir != "" {
		dir := e.cfg.Storage.Abs(r.Target, r.Dir)
		if err := os.RemoveAll(dir); err != nil {
			return err
		}
	}
	for _, x := range e.store.Exports(id) {
		_ = os.Remove(x.Path)
	}
	e.log.Info("recording deleted", "recording", id, "title", r.Title)
	return e.store.DeleteRecording(id)
}

// Dir is the on-disk directory of a recording.
func (e *Engine) Dir(r store.Recording) string { return e.cfg.Storage.Abs(r.Target, r.Dir) }

// RerunCommercials re-detects commercials for a finished recording.
func (e *Engine) RerunCommercials(id string) error {
	r, err := e.store.Recording(id)
	if err != nil {
		return err
	}
	if r.Status != store.StatusCompleted && r.Status != store.StatusStopped {
		return ErrState
	}
	e.wg.Add(1)
	go func() {
		defer e.wg.Done()
		e.postProcess(id)
	}()
	return nil
}

// MARK: Exports

// StartExport makes (or reuses) a single-file copy of a finished recording.
func (e *Engine) StartExport(recordingID, format string) (store.Export, error) {
	if _, ok := export.Formats[format]; !ok {
		return store.Export{}, fmt.Errorf("%w: format must be mp4, mkv or 720p", ErrInvalid)
	}
	r, err := e.store.Recording(recordingID)
	if err != nil {
		return store.Export{}, err
	}
	if r.Status != store.StatusCompleted && r.Status != store.StatusStopped {
		return store.Export{}, fmt.Errorf("%w: only finished recordings can be exported", ErrState)
	}
	for _, x := range e.store.Exports(recordingID) {
		if x.Format == format && (x.Status == "ready" || x.Status == "running" || x.Status == "queued") {
			if x.Status != "ready" {
				return x, nil
			}
			if _, err := os.Stat(x.Path); err == nil {
				return x, nil
			}
		}
	}
	id := store.NewID()
	x := store.Export{
		ID: id, RecordingID: recordingID, Format: format, Status: "running", CreatedAt: e.now(),
		Path: filepath.Join(e.cfg.DataDir, "exports", id+export.Extension(format)),
	}
	if err := e.store.PutExport(x); err != nil {
		return store.Export{}, err
	}
	e.wg.Add(1)
	go func(job store.Export) { // its own copy: x is returned to the caller
		defer e.wg.Done()
		err := export.Run(context.Background(), e.cfg.FFmpeg, e.Dir(r), job.Path, format)
		if err != nil {
			job.Status, job.Error = "failed", err.Error()
			e.log.Error("export failed", "recording", recordingID, "format", format, "err", err.Error())
		} else {
			job.Status = "ready"
			if info, err := os.Stat(job.Path); err == nil {
				job.Bytes = info.Size()
			}
			e.log.Info("export ready", "recording", recordingID, "format", format)
		}
		_ = e.store.PutExport(job)
	}(x)
	return x, nil
}

// Wait blocks until background jobs (post-processing, exports) finish. Used by tests.
func (e *Engine) Wait() { e.wg.Wait() }
