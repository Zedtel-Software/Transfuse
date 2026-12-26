// Package pushrelay is the push relay: a small service that holds the app's APNs keys and
// sends notifications for Transfuse Servers that don't have them (self-hosted servers have
// no business holding the publisher's key). It runs from the same binary
// (`transfuse-server push-relay`) and can serve several apps (bundle IDs, each with its own
// key) and several callers (each with its own relay key and allowed apps).
package pushrelay

import (
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/push"
)

// App is one app the relay sends for: its bundle ID and APNs key.
type App struct {
	Topic   string `json:"topic"`
	KeyFile string `json:"keyFile"`
	KeyID   string `json:"keyId"`
	TeamID  string `json:"teamId"`
}

// Caller is a server allowed to send. With no callers configured the relay is open
// (limited by rate only), which suits an official relay used by many self-hosted servers.
type Caller struct {
	Name string `json:"name"`
	Key  string `json:"key"`
	// Topics limits which apps this caller may send for (empty = all).
	Topics []string `json:"topics,omitempty"`
}

// Limits keep one caller or one device from flooding APNs.
type Limits struct {
	PerCallerPerMinute int `json:"perCallerPerMinute"`
	PerDevicePerHour   int `json:"perDevicePerHour"`
}

// Config is the relay's settings (a JSON file, or built from flags).
type Config struct {
	Apps    []App    `json:"apps"`
	Callers []Caller `json:"callers,omitempty"`
	Limits  Limits   `json:"limits"`
	// TrustProxy reads the caller's address from X-Forwarded-For (behind Caddy, nginx…).
	TrustProxy bool `json:"trustProxy,omitempty"`
}

// LoadConfig reads a JSON config file.
func LoadConfig(path string) (Config, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return Config{}, err
	}
	var c Config
	dec := json.NewDecoder(strings.NewReader(string(raw)))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&c); err != nil {
		return Config{}, fmt.Errorf("%s: %w", path, err)
	}
	return c, nil
}

// PayloadSender sends a ready-made payload (push.APNs does).
type PayloadSender interface {
	SendPayload(token, environment string, payload []byte, collapse string) error
}

// Relay is the HTTP service.
type Relay struct {
	Log     *slog.Logger
	senders map[string]PayloadSender
	cfg     Config
	callers *counter
	devices *counter
	now     func() time.Time
}

// New loads every app's key. Senders can be replaced in tests with WithSender.
func New(cfg Config, log *slog.Logger) (*Relay, error) {
	if len(cfg.Apps) == 0 {
		return nil, errors.New("the push relay needs at least one app (APNs key, key ID, team ID and bundle ID)")
	}
	r := newRelay(cfg, log)
	for _, app := range cfg.Apps {
		sender, err := push.NewAPNs(app.KeyFile, app.KeyID, app.TeamID, app.Topic)
		if err != nil {
			return nil, fmt.Errorf("app %s: %w", app.Topic, err)
		}
		if _, dup := r.senders[app.Topic]; dup {
			return nil, fmt.Errorf("app %s is listed twice", app.Topic)
		}
		r.senders[app.Topic] = sender
	}
	return r, nil
}

func newRelay(cfg Config, log *slog.Logger) *Relay {
	if cfg.Limits.PerCallerPerMinute <= 0 {
		cfg.Limits.PerCallerPerMinute = 300
	}
	if cfg.Limits.PerDevicePerHour <= 0 {
		cfg.Limits.PerDevicePerHour = 120
	}
	if log == nil {
		log = slog.Default()
	}
	return &Relay{Log: log, senders: map[string]PayloadSender{}, cfg: cfg,
		callers: newCounter(time.Minute), devices: newCounter(time.Hour), now: time.Now}
}

// WithSender is for tests and embedding: send for topic through s.
func WithSender(cfg Config, log *slog.Logger, senders map[string]PayloadSender) *Relay {
	r := newRelay(cfg, log)
	for topic, s := range senders {
		r.senders[topic] = s
	}
	return r
}

// Topics the relay sends for.
func (r *Relay) Topics() []string {
	out := make([]string, 0, len(r.senders))
	for t := range r.senders {
		out = append(out, t)
	}
	return out
}

// Request is what a Transfuse Server posts (push.Relay sends it).
type Request struct {
	Token       string          `json:"token"`
	Environment string          `json:"environment"`
	Topic       string          `json:"topic"`
	PushType    string          `json:"pushType"`
	CollapseID  string          `json:"collapseId"`
	Payload     json.RawMessage `json:"payload"`
}

// Handler serves POST /send and GET /health.
func (r *Relay) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("POST /send", r.send)
	mux.HandleFunc("GET /health", func(w http.ResponseWriter, _ *http.Request) {
		write(w, http.StatusOK, map[string]any{"ok": true, "apps": r.Topics(), "open": len(r.cfg.Callers) == 0})
	})
	return mux
}

func (r *Relay) send(w http.ResponseWriter, req *http.Request) {
	caller, ok := r.authenticate(req)
	if !ok {
		write(w, http.StatusUnauthorized, map[string]string{"error": "unknown relay key"})
		return
	}
	who := caller.Name
	if who == "" {
		who = r.clientIP(req)
	}
	if !r.callers.allow(who, r.cfg.Limits.PerCallerPerMinute, r.now()) {
		w.Header().Set("Retry-After", "60")
		write(w, http.StatusTooManyRequests, map[string]string{"error": "too many notifications from this server; slow down"})
		return
	}

	var body Request
	dec := json.NewDecoder(io.LimitReader(req.Body, 8192))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&body); err != nil {
		write(w, http.StatusBadRequest, map[string]string{"error": "invalid JSON: " + err.Error()})
		return
	}
	if msg := r.validate(&body, caller); msg != "" {
		write(w, http.StatusBadRequest, map[string]string{"error": msg})
		return
	}
	if !r.devices.allow(body.Token, r.cfg.Limits.PerDevicePerHour, r.now()) {
		w.Header().Set("Retry-After", "600")
		write(w, http.StatusTooManyRequests, map[string]string{"error": "too many notifications for this device"})
		return
	}

	err := r.senders[body.Topic].SendPayload(body.Token, body.Environment, body.Payload, body.CollapseID)
	switch {
	case errors.Is(err, push.ErrUnregistered):
		r.Log.Info("relay: device unregistered", "caller", who, "device", short(body.Token))
		write(w, http.StatusGone, map[string]string{"error": "unregistered"})
	case err != nil:
		r.Log.Warn("relay: APNs refused", "caller", who, "device", short(body.Token), "err", err.Error())
		write(w, http.StatusBadGateway, map[string]string{"error": err.Error()})
	default:
		r.Log.Debug("relay: sent", "caller", who, "topic", body.Topic, "device", short(body.Token))
		write(w, http.StatusOK, map[string]bool{"ok": true})
	}
}

// validate checks a request and fills in the topic when the relay has only one app.
func (r *Relay) validate(b *Request, caller Caller) string {
	b.Token = strings.ToLower(strings.TrimSpace(b.Token))
	if _, err := hex.DecodeString(b.Token); err != nil || len(b.Token) < 16 || len(b.Token) > 400 {
		return "token must be an APNs device token in hex"
	}
	if b.Environment == "" {
		b.Environment = "production"
	}
	if b.Environment != "production" && b.Environment != "development" {
		return `environment must be "production" or "development"`
	}
	if b.Topic == "" && len(r.senders) == 1 {
		for t := range r.senders {
			b.Topic = t
		}
	}
	if _, ok := r.senders[b.Topic]; !ok {
		return fmt.Sprintf("this relay doesn't send for %q", b.Topic)
	}
	if len(caller.Topics) > 0 && !contains(caller.Topics, b.Topic) {
		return fmt.Sprintf("this relay key can't send for %q", b.Topic)
	}
	if b.PushType != "" && b.PushType != "alert" {
		return `only "alert" notifications are relayed`
	}
	if len(b.CollapseID) > 64 {
		return "collapseId is longer than 64 bytes"
	}
	var payload map[string]json.RawMessage
	if json.Unmarshal(b.Payload, &payload) != nil || payload["aps"] == nil {
		return `payload must be a JSON object with "aps"`
	}
	if len(b.Payload) > 4096 {
		return "payload is larger than APNs' 4096 bytes"
	}
	return ""
}

// authenticate finds the caller by its bearer key; an open relay accepts anyone.
func (r *Relay) authenticate(req *http.Request) (Caller, bool) {
	if len(r.cfg.Callers) == 0 {
		return Caller{}, true
	}
	key := strings.TrimPrefix(req.Header.Get("Authorization"), "Bearer ")
	if key == "" {
		return Caller{}, false
	}
	for _, c := range r.cfg.Callers {
		if subtle.ConstantTimeCompare([]byte(key), []byte(c.Key)) == 1 {
			if c.Name == "" {
				c.Name = "key " + short(c.Key)
			}
			return c, true
		}
	}
	return Caller{}, false
}

func (r *Relay) clientIP(req *http.Request) string {
	if r.cfg.TrustProxy {
		if xff := req.Header.Values("X-Forwarded-For"); len(xff) > 0 {
			hops := strings.Split(xff[len(xff)-1], ",")
			return strings.TrimSpace(hops[len(hops)-1])
		}
	}
	host, _, err := net.SplitHostPort(req.RemoteAddr)
	if err != nil {
		return req.RemoteAddr
	}
	return host
}

func write(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

// short keeps logs free of whole device tokens and keys.
func short(s string) string {
	if len(s) <= 6 {
		return s
	}
	return "…" + s[len(s)-6:]
}

func contains(list []string, v string) bool {
	for _, x := range list {
		if x == v {
			return true
		}
	}
	return false
}

// counter is a fixed-window rate limit per key.
type counter struct {
	mu     sync.Mutex
	window time.Duration
	counts map[string]windowCount
	swept  time.Time
}

type windowCount struct {
	start time.Time
	n     int
}

func newCounter(window time.Duration) *counter {
	return &counter{window: window, counts: map[string]windowCount{}}
}

func (c *counter) allow(key string, max int, now time.Time) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	if now.Sub(c.swept) > c.window {
		for k, v := range c.counts {
			if now.Sub(v.start) > c.window {
				delete(c.counts, k)
			}
		}
		c.swept = now
	}
	v := c.counts[key]
	if now.Sub(v.start) > c.window {
		v = windowCount{start: now}
	}
	if v.n >= max {
		return false
	}
	v.n++
	c.counts[key] = v
	return true
}
