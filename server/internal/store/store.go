package store

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"sort"
	"strings"
	"sync"
	"time"
)

// ErrNotFound is returned when an id does not exist.
var ErrNotFound = errors.New("not found")

type snapshot struct {
	Version    int                  `json:"version"`
	Channels   map[string]Channel   `json:"channels"`
	Programmes map[string]Programme `json:"programmes"`
	Series     map[string]Series    `json:"series"`
	Recordings map[string]Recording `json:"recordings"`
	Sessions   map[string]Session   `json:"sessions"`
	Exports    map[string]Export    `json:"exports"`
	Exits      map[string]Exit      `json:"exits"`
	// Storage targets added from the apps or web admin, and server settings.
	StorageTargets map[string]StorageTarget `json:"storageTargets"`
	Settings       Settings                 `json:"settings"`
	// Devices get push notifications (keyed by APNs token).
	Devices map[string]Device `json:"devices"`
}

// Store is an in-memory database persisted as one JSON file with atomic writes.
// It is small by design: a home DVR holds thousands of rows, not millions.
type Store struct {
	mu   sync.RWMutex
	path string
	data snapshot
}

// Open loads (or creates) the database at dir/db.json.
func Open(dir string) (*Store, error) {
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return nil, err
	}
	s := &Store{path: filepath.Join(dir, "db.json")}
	s.data = snapshot{
		Version:    1,
		Channels:   map[string]Channel{},
		Programmes: map[string]Programme{},
		Series:     map[string]Series{},
		Recordings: map[string]Recording{},
		Sessions:   map[string]Session{},
		Exports:    map[string]Export{},
		Exits:      map[string]Exit{},

		StorageTargets: map[string]StorageTarget{},
		Devices:        map[string]Device{},
	}
	raw, err := os.ReadFile(s.path)
	switch {
	case errors.Is(err, os.ErrNotExist):
		return s, s.saveLocked()
	case err != nil:
		return nil, err
	}
	if err := json.Unmarshal(raw, &s.data); err != nil {
		return nil, fmt.Errorf("reading %s: %w", s.path, err)
	}
	ensure(&s.data.Channels)
	ensure(&s.data.Programmes)
	ensure(&s.data.Series)
	ensure(&s.data.Recordings)
	ensure(&s.data.Sessions)
	ensure(&s.data.Exports)
	ensure(&s.data.Exits)
	ensure(&s.data.StorageTargets)
	ensure(&s.data.Devices)
	return s, nil
}

func ensure[V any](m *map[string]V) {
	if *m == nil {
		*m = map[string]V{}
	}
}

func (s *Store) saveLocked() error {
	raw, err := json.MarshalIndent(s.data, "", " ")
	if err != nil {
		return err
	}
	tmp := s.path + ".tmp"
	// Owner-only: the database holds session tokens and WireGuard private keys.
	f, err := os.OpenFile(tmp, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, 0o600)
	if err != nil {
		return err
	}
	if _, err := f.Write(raw); err != nil {
		f.Close()
		return err
	}
	if err := f.Sync(); err != nil {
		f.Close()
		return err
	}
	if err := f.Close(); err != nil {
		return err
	}
	return os.Rename(tmp, s.path)
}

// NewID returns a random 16-hex-character id.
func NewID() string {
	var b [8]byte
	_, _ = rand.Read(b[:])
	return hex.EncodeToString(b[:])
}

// NewToken returns a random 64-hex-character session token.
func NewToken() string {
	var b [32]byte
	_, _ = rand.Read(b[:])
	return hex.EncodeToString(b[:])
}

// MARK: Channels

func (s *Store) Channels() []Channel {
	s.mu.RLock()
	defer s.mu.RUnlock()
	out := make([]Channel, 0, len(s.data.Channels))
	for _, c := range s.data.Channels {
		out = append(out, c)
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].Number != out[j].Number {
			return naturalLess(out[i].Number, out[j].Number)
		}
		return out[i].Name < out[j].Name
	})
	return out
}

func (s *Store) Channel(id string) (Channel, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	c, ok := s.data.Channels[id]
	if !ok {
		return Channel{}, ErrNotFound
	}
	return c, nil
}

// ReplaceChannels swaps every channel from one source (e.g. an M3U import) at once.
func (s *Store) ReplaceChannels(source string, channels []Channel) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	// A re-import keeps each channel's VPN exit.
	exits := map[string]string{}
	for id, c := range s.data.Channels {
		if c.Source == source {
			if c.Exit != "" {
				exits[id] = c.Exit
			}
			delete(s.data.Channels, id)
		}
	}
	for _, c := range channels {
		c.Source = source
		if c.Exit == "" {
			c.Exit = exits[c.ID]
		}
		s.data.Channels[c.ID] = c
	}
	return s.saveLocked()
}

// SetChannelExit routes channels through an exit ("" = directly).
func (s *Store) SetChannelExit(ids []string, exit string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if exit != "" {
		if _, ok := s.data.Exits[exit]; !ok {
			return ErrNotFound
		}
	}
	for _, id := range ids {
		c, ok := s.data.Channels[id]
		if !ok {
			return ErrNotFound
		}
		c.Exit = exit
		s.data.Channels[id] = c
	}
	return s.saveLocked()
}

// MARK: Exits

func (s *Store) Exits() []Exit {
	s.mu.RLock()
	defer s.mu.RUnlock()
	out := make([]Exit, 0, len(s.data.Exits))
	for _, x := range s.data.Exits {
		out = append(out, x)
	}
	sort.Slice(out, func(i, j int) bool { return strings.ToLower(out[i].Name) < strings.ToLower(out[j].Name) })
	return out
}

func (s *Store) Exit(id string) (Exit, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	x, ok := s.data.Exits[id]
	if !ok {
		return Exit{}, ErrNotFound
	}
	return x, nil
}

func (s *Store) PutExit(x Exit) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.data.Exits[x.ID] = x
	return s.saveLocked()
}

// DeleteExit removes an exit; channels, series and recordings that used it go direct.
func (s *Store) DeleteExit(id string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.data.Exits[id]; !ok {
		return ErrNotFound
	}
	delete(s.data.Exits, id)
	for k, c := range s.data.Channels {
		if c.Exit == id {
			c.Exit = ""
			s.data.Channels[k] = c
		}
	}
	for k, x := range s.data.Series {
		if x.Exit == id {
			x.Exit = ""
			s.data.Series[k] = x
		}
	}
	for k, r := range s.data.Recordings {
		if r.Exit == id {
			r.Exit = ""
			s.data.Recordings[k] = r
		}
	}
	return s.saveLocked()
}

func (s *Store) PutChannel(c Channel) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.data.Channels[c.ID] = c
	return s.saveLocked()
}

func (s *Store) DeleteChannel(id string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.data.Channels[id]; !ok {
		return ErrNotFound
	}
	delete(s.data.Channels, id)
	return s.saveLocked()
}

// MARK: Guide

// ReplaceGuide replaces all programmes, dropping anything that ended before `keepAfter`.
func (s *Store) ReplaceGuide(programmes []Programme, keepAfter time.Time) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.data.Programmes = make(map[string]Programme, len(programmes))
	for _, p := range programmes {
		if p.Stop.After(keepAfter) {
			s.data.Programmes[p.ID] = p
		}
	}
	return s.saveLocked()
}

// Guide returns programmes overlapping [from, to), optionally for one channel.
func (s *Store) Guide(channelID string, from, to time.Time) []Programme {
	s.mu.RLock()
	defer s.mu.RUnlock()
	var out []Programme
	for _, p := range s.data.Programmes {
		if channelID != "" && p.ChannelID != channelID {
			continue
		}
		if p.Stop.After(from) && p.Start.Before(to) {
			out = append(out, p)
		}
	}
	sort.Slice(out, func(i, j int) bool {
		if !out[i].Start.Equal(out[j].Start) {
			return out[i].Start.Before(out[j].Start)
		}
		return out[i].ChannelID < out[j].ChannelID
	})
	return out
}

func (s *Store) Programme(id string) (Programme, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	p, ok := s.data.Programmes[id]
	if !ok {
		return Programme{}, ErrNotFound
	}
	return p, nil
}

// MARK: Series

func (s *Store) Series() []Series {
	s.mu.RLock()
	defer s.mu.RUnlock()
	out := make([]Series, 0, len(s.data.Series))
	for _, x := range s.data.Series {
		out = append(out, x)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].CreatedAt.Before(out[j].CreatedAt) })
	return out
}

func (s *Store) GetSeries(id string) (Series, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	x, ok := s.data.Series[id]
	if !ok {
		return Series{}, ErrNotFound
	}
	return x, nil
}

func (s *Store) PutSeries(x Series) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.data.Series[x.ID] = x
	return s.saveLocked()
}

// MARK: Recordings

// Recordings returns recordings sorted by start time, filtered by status when given.
func (s *Store) Recordings(statuses ...Status) []Recording {
	s.mu.RLock()
	defer s.mu.RUnlock()
	out := make([]Recording, 0, len(s.data.Recordings))
	for _, r := range s.data.Recordings {
		if len(statuses) == 0 || slices.Contains(statuses, r.Status) {
			out = append(out, r)
		}
	}
	sort.Slice(out, func(i, j int) bool {
		if !out[i].Start.Equal(out[j].Start) {
			return out[i].Start.Before(out[j].Start)
		}
		return out[i].ID < out[j].ID
	})
	return out
}

func (s *Store) Recording(id string) (Recording, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	r, ok := s.data.Recordings[id]
	if !ok {
		return Recording{}, ErrNotFound
	}
	return r, nil
}

func (s *Store) PutRecording(r Recording) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.data.Recordings[r.ID] = r
	return s.saveLocked()
}

// UpdateRecording applies fn to a recording under the write lock and saves.
func (s *Store) UpdateRecording(id string, fn func(*Recording)) (Recording, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	r, ok := s.data.Recordings[id]
	if !ok {
		return Recording{}, ErrNotFound
	}
	fn(&r)
	s.data.Recordings[id] = r
	return r, s.saveLocked()
}

func (s *Store) DeleteRecording(id string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.data.Recordings[id]; !ok {
		return ErrNotFound
	}
	delete(s.data.Recordings, id)
	for eid, e := range s.data.Exports {
		if e.RecordingID == id {
			delete(s.data.Exports, eid)
		}
	}
	return s.saveLocked()
}

// MARK: Sessions

func (s *Store) PutSession(x Session) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.data.Sessions[x.Token] = x
	return s.saveLocked()
}

func (s *Store) Session(token string) (Session, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	x, ok := s.data.Sessions[token]
	return x, ok
}

// PruneSessions removes expired sessions and sessions from an old password.
func (s *Store) PruneSessions(maxAge time.Duration, passwordTag string, now time.Time) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	changed := false
	for t, x := range s.data.Sessions {
		if now.Sub(x.CreatedAt) > maxAge || x.PasswordTag != passwordTag {
			delete(s.data.Sessions, t)
			changed = true
		}
	}
	if !changed {
		return nil
	}
	return s.saveLocked()
}

func (s *Store) DeleteSession(token string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	delete(s.data.Sessions, token)
	return s.saveLocked()
}

// MARK: Exports

func (s *Store) PutExport(e Export) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.data.Exports[e.ID] = e
	return s.saveLocked()
}

func (s *Store) Export(id string) (Export, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	e, ok := s.data.Exports[id]
	if !ok {
		return Export{}, ErrNotFound
	}
	return e, nil
}

func (s *Store) Exports(recordingID string) []Export {
	s.mu.RLock()
	defer s.mu.RUnlock()
	var out []Export
	for _, e := range s.data.Exports {
		if recordingID == "" || e.RecordingID == recordingID {
			out = append(out, e)
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].CreatedAt.Before(out[j].CreatedAt) })
	return out
}

// naturalLess orders "2" before "10" and falls back to string order.
func naturalLess(a, b string) bool {
	var ai, bi int
	_, errA := fmt.Sscanf(a, "%d", &ai)
	_, errB := fmt.Sscanf(b, "%d", &bi)
	if errA == nil && errB == nil && ai != bi {
		return ai < bi
	}
	if a == "" {
		return false
	}
	if b == "" {
		return true
	}
	return a < b
}
