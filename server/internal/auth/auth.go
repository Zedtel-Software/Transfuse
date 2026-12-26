// Package auth implements password sign-in, 30-day sessions and brute-force protection.
package auth

import (
	"crypto/sha256"
	"crypto/subtle"
	"encoding/hex"
	"errors"
	"net"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

// SessionLifetime is how long a sign-in lasts.
const SessionLifetime = 30 * 24 * time.Hour

var (
	ErrWrongPassword = errors.New("wrong password")
	ErrRateLimited   = errors.New("too many attempts; try again in a minute")
)

// Auth checks passwords and session tokens. With an empty password the server is open.
type Auth struct {
	password string
	store    *store.Store
	limiter  *Limiter
	now      func() time.Time
}

func New(password string, st *store.Store) *Auth {
	a := &Auth{password: password, store: st, limiter: NewLimiter(5, time.Minute), now: time.Now}
	_ = st.PruneSessions(SessionLifetime, a.Tag(), a.now())
	return a
}

// Open reports whether no password is set.
func (a *Auth) Open() bool { return a.password == "" }

// Tag identifies the current password without storing it; sessions from an old password stop working.
func (a *Auth) Tag() string {
	sum := sha256.Sum256([]byte("transfuse:" + a.password))
	return hex.EncodeToString(sum[:8])
}

// Login checks the password and creates a session.
func (a *Auth) Login(password, client, ip string) (store.Session, error) {
	if !a.limiter.Allow(ip, a.now()) {
		return store.Session{}, ErrRateLimited
	}
	if !a.Open() && subtle.ConstantTimeCompare([]byte(password), []byte(a.password)) != 1 {
		a.limiter.Fail(ip, a.now())
		return store.Session{}, ErrWrongPassword
	}
	s := store.Session{Token: store.NewToken(), CreatedAt: a.now(), PasswordTag: a.Tag(), Client: client}
	return s, a.store.PutSession(s)
}

// Valid reports whether token is a live session (always true when open).
func (a *Auth) Valid(token string) bool {
	if a.Open() {
		return true
	}
	if token == "" {
		return false
	}
	s, ok := a.store.Session(token)
	return ok && s.PasswordTag == a.Tag() && a.now().Sub(s.CreatedAt) < SessionLifetime
}

// Logout ends a session.
func (a *Auth) Logout(token string) error { return a.store.DeleteSession(token) }

// TokenFrom reads the token from "Authorization: Bearer", the X-Transfuse-Token header,
// a "token" query parameter (for video players) or the session cookie (web admin).
func TokenFrom(r *http.Request) string {
	if h := r.Header.Get("Authorization"); strings.HasPrefix(h, "Bearer ") {
		return strings.TrimSpace(strings.TrimPrefix(h, "Bearer "))
	}
	if h := r.Header.Get("X-Transfuse-Token"); h != "" {
		return h
	}
	if q := r.URL.Query().Get("token"); q != "" {
		return q
	}
	if c, err := r.Cookie("transfuse_session"); err == nil {
		return c.Value
	}
	return ""
}

// ClientIP is the remote address without the port.
func ClientIP(r *http.Request) string {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

// Limiter pauses an address after `max` failures within `window`, for `window`.
type Limiter struct {
	mu       sync.Mutex
	max      int
	window   time.Duration
	failures map[string][]time.Time
	paused   map[string]time.Time
}

func NewLimiter(max int, window time.Duration) *Limiter {
	return &Limiter{max: max, window: window, failures: map[string][]time.Time{}, paused: map[string]time.Time{}}
}

func (l *Limiter) Allow(key string, now time.Time) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	if until, ok := l.paused[key]; ok {
		if now.Before(until) {
			return false
		}
		delete(l.paused, key)
		delete(l.failures, key)
	}
	return true
}

func (l *Limiter) Fail(key string, now time.Time) {
	l.mu.Lock()
	defer l.mu.Unlock()
	recent := l.failures[key][:0]
	for _, t := range l.failures[key] {
		if now.Sub(t) < l.window {
			recent = append(recent, t)
		}
	}
	recent = append(recent, now)
	l.failures[key] = recent
	if len(recent) >= l.max {
		l.paused[key] = now.Add(l.window)
	}
}
