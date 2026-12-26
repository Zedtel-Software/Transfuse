// Package certs serves TLS certificates from files that are renewed outside the server
// (tailscale cert, certbot, a NAS's certificate export): it reloads them when they change.
package certs

import (
	"crypto/tls"
	"crypto/x509"
	"fmt"
	"os"
	"sync"
	"time"
)

// Files is a certificate and key on disk.
type Files struct {
	Cert, Key string

	mu      sync.Mutex
	current *tls.Certificate
	modTime time.Time
	checked time.Time
	now     func() time.Time
}

// Load reads the files now, so a bad path or mismatched key stops the server at start.
func Load(cert, key string) (*Files, error) {
	f := &Files{Cert: cert, Key: key, now: time.Now}
	if _, err := f.reload(); err != nil {
		return nil, err
	}
	return f, nil
}

// GetCertificate is for tls.Config. Files are looked at again at most once a minute.
func (f *Files) GetCertificate(*tls.ClientHelloInfo) (*tls.Certificate, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.now().Sub(f.checked) > time.Minute {
		f.checked = f.now()
		if mod := modTime(f.Cert, f.Key); mod.After(f.modTime) {
			if _, err := f.reloadLocked(); err != nil {
				// Keep serving the old certificate until the new pair is complete.
				return f.current, nil
			}
		}
	}
	return f.current, nil
}

// Expiry is when the certificate in use stops being valid.
func (f *Files) Expiry() time.Time {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.current == nil || f.current.Leaf == nil {
		return time.Time{}
	}
	return f.current.Leaf.NotAfter
}

func (f *Files) reload() (*tls.Certificate, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.reloadLocked()
}

func (f *Files) reloadLocked() (*tls.Certificate, error) {
	pair, err := tls.LoadX509KeyPair(f.Cert, f.Key)
	if err != nil {
		return nil, fmt.Errorf("TLS certificate: %w", err)
	}
	if pair.Leaf == nil && len(pair.Certificate) > 0 {
		pair.Leaf, _ = x509.ParseCertificate(pair.Certificate[0])
	}
	f.current = &pair
	f.modTime = modTime(f.Cert, f.Key)
	f.checked = f.now()
	return f.current, nil
}

func modTime(paths ...string) time.Time {
	var latest time.Time
	for _, p := range paths {
		if info, err := os.Stat(p); err == nil && info.ModTime().After(latest) {
			latest = info.ModTime()
		}
	}
	return latest
}
