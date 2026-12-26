// Package storage manages where recordings are written: the local DVR directory,
// any mounted path (a NAS share), or an rclone remote (Google Drive, OneDrive, Dropbox…).
package storage

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

// Kind of target.
type Kind string

const (
	KindLocal  Kind = "local"  // the server's recordings directory
	KindPath   Kind = "path"   // a mounted directory, e.g. an SMB/NFS share at /mnt/nas/dvr
	KindRclone Kind = "rclone" // recorded locally, then copied to an rclone remote
)

// Target is one storage provider.
type Target struct {
	ID     string `json:"id"`
	Name   string `json:"name"`
	Kind   Kind   `json:"kind"`
	Path   string `json:"path"`   // directory for local/path; "remote:folder" for rclone
	Active bool   `json:"active"` // where new recordings go
	// Removable targets were added from the apps or web admin (not flags or the Local DVR).
	Removable bool `json:"removable,omitempty"`
	// Remote is the rclone remote the server created for this target (deleted with it).
	Remote string `json:"-"`
}

// Status describes a target for the apps.
type Status struct {
	Target
	Online     bool   `json:"online"`
	FreeBytes  uint64 `json:"freeBytes"`
	TotalBytes uint64 `json:"totalBytes"`
	Error      string `json:"error,omitempty"`
}

// Manager holds the configured targets. Targets can be added and removed while running.
type Manager struct {
	Local   Target
	Targets []Target
	Rclone  string // rclone binary

	mu sync.RWMutex
}

// Parse reads "--target" flag values: "name=path" (mounted path) or "name=rclone:remote:folder".
func Parse(specs []string) ([]Target, error) {
	var out []Target
	for _, spec := range specs {
		name, value, ok := strings.Cut(spec, "=")
		if !ok || strings.TrimSpace(name) == "" || strings.TrimSpace(value) == "" {
			return nil, fmt.Errorf("target %q must look like name=/mnt/path or name=rclone:remote:folder", spec)
		}
		t := Target{ID: slug(name), Name: strings.TrimSpace(name), Kind: KindPath, Path: strings.TrimSpace(value)}
		if rest, ok := strings.CutPrefix(t.Path, "rclone:"); ok {
			t.Kind = KindRclone
			t.Path = rest
		}
		out = append(out, t)
	}
	return out, nil
}

// Slug makes an id from a name: "Network Storage (NAS)" → "network-storage-nas".
func Slug(s string) string { return slug(s) }

func slug(s string) string {
	s = strings.ToLower(strings.TrimSpace(s))
	var b strings.Builder
	for _, r := range s {
		switch {
		case r >= 'a' && r <= 'z', r >= '0' && r <= '9':
			b.WriteRune(r)
		case b.Len() > 0 && !strings.HasSuffix(b.String(), "-"):
			b.WriteByte('-')
		}
	}
	return strings.Trim(b.String(), "-")
}

// All returns the local target followed by the extra targets.
func (m *Manager) All() []Target {
	m.mu.RLock()
	defer m.mu.RUnlock()
	return append([]Target{m.Local}, m.Targets...)
}

// Add adds a target (its id must be new).
func (m *Manager) Add(t Target) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if t.ID == "" || t.ID == m.Local.ID {
		return fmt.Errorf("storage target id %q is taken", t.ID)
	}
	for _, x := range m.Targets {
		if x.ID == t.ID {
			return fmt.Errorf("storage target id %q is taken", t.ID)
		}
	}
	t.Active = false
	m.Targets = append(m.Targets, t)
	return nil
}

// Remove drops a target; new recordings go to the Local DVR if it was active.
func (m *Manager) Remove(id string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for i, t := range m.Targets {
		if t.ID == id {
			m.Targets = append(m.Targets[:i:i], m.Targets[i+1:]...)
			if t.Active {
				m.Local.Active = true
			}
			return
		}
	}
}

// UniqueID turns a name into an id no target uses yet ("nas", "nas-2", …).
func (m *Manager) UniqueID(name string) string {
	base := slug(name)
	if base == "" {
		base = "storage"
	}
	id := base
	for n := 2; ; n++ {
		if _, ok := m.Get(id); !ok {
			return id
		}
		id = fmt.Sprintf("%s-%d", base, n)
	}
}

// Get finds a target by id ("" or "local" is the local target).
func (m *Manager) Get(id string) (Target, bool) {
	m.mu.RLock()
	defer m.mu.RUnlock()
	return m.getLocked(id)
}

func (m *Manager) getLocked(id string) (Target, bool) {
	if id == "" || id == m.Local.ID {
		return m.Local, true
	}
	for _, t := range m.Targets {
		if t.ID == id {
			return t, true
		}
	}
	return Target{}, false
}

// Active returns the target new recordings should use.
func (m *Manager) Active() Target {
	m.mu.RLock()
	defer m.mu.RUnlock()
	for _, t := range m.Targets {
		if t.Active {
			return t
		}
	}
	return m.Local
}

// SetActive makes id the active target.
func (m *Manager) SetActive(id string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	if _, ok := m.getLocked(id); !ok {
		return fmt.Errorf("unknown storage target %q", id)
	}
	m.Local.Active = id == "" || id == m.Local.ID
	for i := range m.Targets {
		m.Targets[i].Active = m.Targets[i].ID == id
	}
	return nil
}

// RecordDir chooses where a recording is written. Mounted paths are written to directly
// when reachable; rclone targets and unreachable paths fall back to local disk.
func (m *Manager) RecordDir(t Target, dir string) (target Target, abs string) {
	if t.Kind == KindPath && writable(t.Path) {
		return t, filepath.Join(t.Path, dir)
	}
	if t.Kind == KindRclone {
		return t, filepath.Join(m.Local.Path, dir)
	}
	return m.localTarget(), filepath.Join(m.Local.Path, dir)
}

func (m *Manager) localTarget() Target {
	m.mu.RLock()
	defer m.mu.RUnlock()
	return m.Local
}

// Abs is the on-disk directory of a recording stored on target id.
func (m *Manager) Abs(id, dir string) string {
	t, ok := m.Get(id)
	if !ok || t.Kind != KindPath {
		return filepath.Join(m.Local.Path, dir)
	}
	return filepath.Join(t.Path, dir)
}

// Upload copies a finished recording to an rclone remote.
func (m *Manager) Upload(ctx context.Context, t Target, localDir, dir string) error {
	if t.Kind != KindRclone {
		return nil
	}
	dest := strings.TrimSuffix(t.Path, "/") + "/" + dir
	ctx, cancel := context.WithTimeout(ctx, 6*time.Hour)
	defer cancel()
	out, err := exec.CommandContext(ctx, m.rclone(), "copy", localDir, dest).CombinedOutput()
	if err != nil {
		return fmt.Errorf("rclone: %v: %s", err, strings.TrimSpace(string(out)))
	}
	return nil
}

// Describe reports online state and free space (quickly: rclone remotes aren't contacted;
// see Check).
func (m *Manager) Describe() []Status {
	var out []Status
	for _, t := range m.All() {
		out = append(out, m.describe(t))
	}
	return out
}

func (m *Manager) describe(t Target) Status {
	s := Status{Target: t}
	switch t.Kind {
	case KindLocal, KindPath:
		free, total, err := diskSpace(t.Path)
		if err != nil {
			s.Error = err.Error()
		} else {
			s.Online, s.FreeBytes, s.TotalBytes = writable(t.Path), free, total
		}
	case KindRclone:
		if _, err := exec.LookPath(m.rclone()); err != nil {
			s.Error = "rclone is not installed"
		} else {
			s.Online = true
		}
	}
	return s
}

func (m *Manager) rclone() string {
	if m.Rclone == "" {
		return "rclone"
	}
	return m.Rclone
}

func writable(dir string) bool {
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return false
	}
	f, err := os.CreateTemp(dir, ".write-test-")
	if err != nil {
		return false
	}
	name := f.Name()
	f.Close()
	os.Remove(name)
	return true
}
