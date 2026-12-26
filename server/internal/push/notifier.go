package push

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

// Events the apps can choose.
const (
	EventStarted  = "started"
	EventFinished = "finished"
	EventFailed   = "failed"
)

// Notifier turns recording changes into notifications for the registered devices and
// webhooks. Sending happens on its own goroutine, so recording never waits on the network.
type Notifier struct {
	Store      *store.Store
	Sender     Sender   // nil: no push (only webhooks)
	Webhooks   []string // POSTed JSON for every event
	ServerName string
	Log        *slog.Logger
	Client     *http.Client
	now        func() time.Time

	mu    sync.Mutex
	last  map[string]store.Status
	queue chan delivery
	once  sync.Once
}

type delivery struct {
	event string
	rec   store.Recording
	alert Alert
}

// Enabled reports whether anything will be sent.
func (n *Notifier) Enabled() bool { return n != nil && (n.Sender != nil || len(n.Webhooks) > 0) }

func (n *Notifier) start() {
	n.once.Do(func() {
		if n.now == nil {
			n.now = time.Now
		}
		if n.Client == nil {
			n.Client = &http.Client{Timeout: 15 * time.Second}
		}
		if n.Log == nil {
			n.Log = slog.Default()
		}
		n.last = map[string]store.Status{}
		n.queue = make(chan delivery, 256)
		go func() {
			for d := range n.queue {
				n.deliver(d)
			}
		}()
	})
}

// RecordingChanged is called for every recording update; only real transitions (started,
// finished, failed) are sent, once each.
func (n *Notifier) RecordingChanged(r store.Recording) {
	if !n.Enabled() {
		return
	}
	n.start()
	n.mu.Lock()
	prev, known := n.last[r.ID]
	n.last[r.ID] = r.Status
	n.mu.Unlock()
	if known && prev == r.Status {
		return
	}
	event, alert := n.describe(r)
	if event == "" {
		return
	}
	// Without a previous state (after a restart), only send what just happened.
	if !known {
		at := r.StartedAt
		if event != EventStarted {
			at = r.EndedAt
		}
		if event == EventFailed && at == nil {
			at = &r.Start
		}
		if at == nil || n.now().Sub(*at) > 2*time.Minute {
			return
		}
	}
	select {
	case n.queue <- delivery{event: event, rec: r, alert: alert}:
	default:
		n.Log.Warn("notification queue full; dropping one", "recording", r.ID)
	}
}

func (n *Notifier) describe(r store.Recording) (string, Alert) {
	alert := Alert{Thread: "recording-" + r.ID, Data: map[string]string{"recordingId": r.ID}}
	where := r.ChannelName
	switch r.Status {
	case store.StatusRecording:
		alert.Title = "Recording"
		alert.Body = r.Title
		if where != "" {
			alert.Body += " on " + where
		}
		alert.Data["event"] = EventStarted
		return EventStarted, alert
	case store.StatusCompleted, store.StatusStopped:
		alert.Title = "Recorded"
		alert.Body = fmt.Sprintf("%s · %s", r.Title, minutes(r.CapturedSeconds))
		if r.Status == store.StatusStopped {
			alert.Body += " (stopped early)"
		}
		alert.Collapse = "rec-" + r.ID
		alert.Data["event"] = EventFinished
		return EventFinished, alert
	case store.StatusFailed:
		alert.Title = "Recording failed"
		alert.Body = r.Title
		if r.Error != "" {
			alert.Body += ": " + r.Error
		}
		alert.Collapse = "rec-" + r.ID
		alert.Data["event"] = EventFailed
		return EventFailed, alert
	}
	return "", alert
}

func minutes(seconds float64) string {
	m := int(seconds/60 + 0.5)
	if m < 60 {
		return fmt.Sprintf("%d min", m)
	}
	return fmt.Sprintf("%d h %02d min", m/60, m%60)
}

func (n *Notifier) deliver(d delivery) {
	if n.Sender != nil {
		for _, dev := range n.Store.Devices() {
			if !dev.Wants(d.event) || !forProfile(d.rec.Profile, dev.Profile) {
				continue
			}
			n.sendTo(dev, d.alert)
		}
	}
	for _, hook := range n.Webhooks {
		n.webhook(hook, d)
	}
}

func (n *Notifier) sendTo(dev store.Device, alert Alert) {
	err := n.Sender.Send(dev.Token, dev.Environment, alert)
	switch {
	case errors.Is(err, ErrUnregistered):
		_ = n.Store.DeleteDevice(dev.Token)
		n.Log.Info("removed a device that no longer takes notifications", "device", dev.Name)
	case err != nil:
		n.Log.Warn("notification not sent", "device", dev.Name, "err", err.Error())
	}
}

// Test sends a notification to one device now, returning APNs' answer.
func (n *Notifier) Test(token string) error {
	if n == nil || n.Sender == nil {
		return errors.New("this server isn't set up to send push notifications")
	}
	n.start()
	dev, err := n.Store.Device(token)
	if err != nil {
		return err
	}
	err = n.Sender.Send(dev.Token, dev.Environment, Alert{Title: n.ServerName, Body: "Notifications from this server are working.",
		Thread: "test", Data: map[string]string{"event": "test"}})
	if errors.Is(err, ErrUnregistered) {
		_ = n.Store.DeleteDevice(token)
	}
	return err
}

func (n *Notifier) webhook(url string, d delivery) {
	body, _ := json.Marshal(map[string]any{
		"event": d.event, "title": d.alert.Title, "message": d.alert.Body, "server": n.ServerName,
		"recording": map[string]any{"id": d.rec.ID, "title": d.rec.Title, "channel": d.rec.ChannelName, "status": d.rec.Status,
			"start": d.rec.Start, "durationSeconds": d.rec.DurationSeconds, "error": d.rec.Error, "profile": d.rec.Profile},
	})
	resp, err := n.Client.Post(url, "application/json", bytes.NewReader(body))
	if err != nil {
		n.Log.Warn("webhook failed", "err", err.Error())
		return
	}
	resp.Body.Close()
	if resp.StatusCode/100 != 2 {
		n.Log.Warn("webhook refused the event", "status", resp.Status)
	}
}

// forProfile: a device for one profile hears about that profile's recordings and everyone's.
func forProfile(owner, device string) bool {
	return owner == "" || device == "" || strings.EqualFold(owner, device)
}
