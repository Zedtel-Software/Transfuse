package store

import (
	"sort"
	"time"
)

// StorageTarget is storage added from the apps or web admin. Targets from --target flags
// aren't stored; they come from the command line each start.
type StorageTarget struct {
	ID   string `json:"id"`
	Name string `json:"name"`
	Kind string `json:"kind"` // "path" or "rclone"
	Path string `json:"path"` // a folder on the server, or "remote:folder"
	// Remote is the rclone remote the server created for this target (removed with it).
	Remote    string    `json:"remote,omitempty"`
	CreatedAt time.Time `json:"createdAt"`
}

// Settings are preferences changed from the apps that outlive restarts.
type Settings struct {
	// ActiveTarget is where new recordings go ("" = the Local DVR).
	ActiveTarget string `json:"activeTarget,omitempty"`
	// ServerID identifies this server to the apps across address changes (Bonjour, push).
	ServerID string `json:"serverId,omitempty"`
}

func (s *Store) StorageTargets() []StorageTarget {
	s.mu.RLock()
	defer s.mu.RUnlock()
	out := make([]StorageTarget, 0, len(s.data.StorageTargets))
	for _, t := range s.data.StorageTargets {
		out = append(out, t)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].CreatedAt.Before(out[j].CreatedAt) })
	return out
}

func (s *Store) PutStorageTarget(t StorageTarget) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.data.StorageTargets[t.ID] = t
	return s.saveLocked()
}

// DeleteStorageTarget removes a stored target; if new recordings went there, they go to the
// Local DVR again.
func (s *Store) DeleteStorageTarget(id string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.data.StorageTargets[id]; !ok {
		return ErrNotFound
	}
	delete(s.data.StorageTargets, id)
	if s.data.Settings.ActiveTarget == id {
		s.data.Settings.ActiveTarget = ""
	}
	for k, x := range s.data.Series {
		if x.Target == id {
			x.Target = "" // record to whatever is active instead
			s.data.Series[k] = x
		}
	}
	return s.saveLocked()
}

// ServerID returns the server's id, made on first use.
func (s *Store) ServerID() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.data.Settings.ServerID == "" {
		s.data.Settings.ServerID = NewID()
		_ = s.saveLocked()
	}
	return s.data.Settings.ServerID
}

func (s *Store) Settings() Settings {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.data.Settings
}

func (s *Store) UpdateSettings(fn func(*Settings)) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	fn(&s.data.Settings)
	return s.saveLocked()
}

// RecordingsOn counts recordings whose files are (or will be) on a storage target.
// Cancelled ones and failures that captured nothing don't count.
func (s *Store) RecordingsOn(target string) int {
	s.mu.RLock()
	defer s.mu.RUnlock()
	n := 0
	for _, r := range s.data.Recordings {
		if r.Target == target && r.Status != StatusCancelled && !(r.Status == StatusFailed && r.Bytes == 0) {
			n++
		}
	}
	return n
}

// Device is an app install that gets push notifications about recordings.
type Device struct {
	// Token is the APNs device token (hex).
	Token string `json:"token"`
	// Environment is "production" (App Store, TestFlight) or "development" (Xcode builds).
	Environment string `json:"environment"`
	Name        string `json:"name,omitempty"`
	// Profile limits notifications to that profile's recordings and everyone's ("" = all).
	Profile string `json:"profile,omitempty"`
	// Events it wants: "started", "finished", "failed" (empty = all).
	Events    []string  `json:"events,omitempty"`
	CreatedAt time.Time `json:"createdAt"`
	UpdatedAt time.Time `json:"updatedAt"`
}

// Wants reports whether the device asked for an event.
func (d Device) Wants(event string) bool {
	if len(d.Events) == 0 {
		return true
	}
	for _, e := range d.Events {
		if e == event {
			return true
		}
	}
	return false
}

func (s *Store) Devices() []Device {
	s.mu.RLock()
	defer s.mu.RUnlock()
	out := make([]Device, 0, len(s.data.Devices))
	for _, d := range s.data.Devices {
		out = append(out, d)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].CreatedAt.Before(out[j].CreatedAt) })
	return out
}

func (s *Store) Device(token string) (Device, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	d, ok := s.data.Devices[token]
	if !ok {
		return Device{}, ErrNotFound
	}
	return d, nil
}

// PutDevice adds or updates a device (keyed by its token).
func (s *Store) PutDevice(d Device) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if old, ok := s.data.Devices[d.Token]; ok && d.CreatedAt.IsZero() {
		d.CreatedAt = old.CreatedAt
	}
	s.data.Devices[d.Token] = d
	return s.saveLocked()
}

func (s *Store) DeleteDevice(token string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.data.Devices[token]; !ok {
		return ErrNotFound
	}
	delete(s.data.Devices, token)
	return s.saveLocked()
}
