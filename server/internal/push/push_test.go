package push

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"io"
	"log/slog"
	"math/big"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

// fakeAPNs is an HTTP/2 server that checks requests the way APNs does.
type fakeAPNs struct {
	t   *testing.T
	pub *ecdsa.PublicKey
	srv *httptest.Server

	mu       sync.Mutex
	requests []*http.Request
	bodies   [][]byte
	tokens   map[string]bool // provider JWTs seen
	gone     map[string]bool // device tokens that answer 410
	expireOn string          // a JWT to refuse once as expired
}

func newFakeAPNs(t *testing.T, pub *ecdsa.PublicKey) *fakeAPNs {
	f := &fakeAPNs{t: t, pub: pub, tokens: map[string]bool{}, gone: map[string]bool{}}
	f.srv = httptest.NewUnstartedServer(http.HandlerFunc(f.serve))
	f.srv.EnableHTTP2 = true
	f.srv.StartTLS()
	t.Cleanup(f.srv.Close)
	return f
}

func (f *fakeAPNs) serve(w http.ResponseWriter, r *http.Request) {
	body, _ := io.ReadAll(r.Body)
	f.mu.Lock()
	f.requests = append(f.requests, r)
	f.bodies = append(f.bodies, body)
	f.mu.Unlock()
	fail := func(code int, reason string) {
		w.WriteHeader(code)
		_ = json.NewEncoder(w).Encode(map[string]string{"reason": reason})
	}
	if r.ProtoMajor != 2 {
		fail(400, "HTTP2Required")
		return
	}
	jwt := strings.TrimPrefix(r.Header.Get("authorization"), "bearer ")
	if !f.verify(jwt) {
		fail(403, "InvalidProviderToken")
		return
	}
	f.mu.Lock()
	f.tokens[jwt] = true
	expire := f.expireOn == jwt
	if expire {
		f.expireOn = ""
	}
	f.mu.Unlock()
	if expire {
		fail(403, "ExpiredProviderToken")
		return
	}
	device := r.URL.Path[strings.LastIndex(r.URL.Path, "/3/device/")+len("/3/device/"):]
	switch {
	case r.Header.Get("apns-topic") != "ca.zedtel.transfuse" || r.Header.Get("apns-push-type") != "alert":
		fail(400, "BadTopic")
	case f.gone[device]:
		w.WriteHeader(410)
		_ = json.NewEncoder(w).Encode(map[string]any{"reason": "Unregistered", "timestamp": time.Now().UnixMilli()})
	default:
		w.Header().Set("apns-id", "eabeae54-14a8-11e5-b60b-1697f925ec7b")
	}
}

// verify checks an ES256 JWT the way APNs does: header, claims and a raw R‖S signature.
func (f *fakeAPNs) verify(jwt string) bool {
	parts := strings.Split(jwt, ".")
	if len(parts) != 3 {
		return false
	}
	enc := base64.RawURLEncoding
	var header map[string]string
	var claims map[string]any
	h, _ := enc.DecodeString(parts[0])
	c, _ := enc.DecodeString(parts[1])
	sig, _ := enc.DecodeString(parts[2])
	if json.Unmarshal(h, &header) != nil || json.Unmarshal(c, &claims) != nil || len(sig) != 64 {
		return false
	}
	if header["alg"] != "ES256" || header["kid"] != "ABC123DEFG" || claims["iss"] != "TEAM123456" || claims["iat"] == nil {
		return false
	}
	digest := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
	return ecdsa.Verify(f.pub, digest[:], new(big.Int).SetBytes(sig[:32]), new(big.Int).SetBytes(sig[32:]))
}

func newKey(t *testing.T) (string, *ecdsa.PrivateKey) {
	t.Helper()
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	der, _ := x509.MarshalPKCS8PrivateKey(key)
	path := filepath.Join(t.TempDir(), "AuthKey_ABC123DEFG.p8")
	_ = os.WriteFile(path, pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der}), 0o600)
	return path, key
}

func newSender(t *testing.T) (*APNs, *fakeAPNs) {
	t.Helper()
	path, key := newKey(t)
	a, err := NewAPNs(path, "ABC123DEFG", "TEAM123456", "ca.zedtel.transfuse")
	if err != nil {
		t.Fatal(err)
	}
	fake := newFakeAPNs(t, &key.PublicKey)
	a.Production, a.Development = fake.srv.URL+"/prod", fake.srv.URL+"/dev"
	a.Client = fake.srv.Client()
	return a, fake
}

func TestAPNsRequest(t *testing.T) {
	a, fake := newSender(t)
	clock := time.Now()
	a.now = func() time.Time { return clock }

	alert := Alert{Title: "Recorded", Body: "The Late Brief · 30 min", Thread: "recording-r1", Collapse: "rec-r1", Data: map[string]string{"recordingId": "r1"}}
	if err := a.Send("00fc13adff785122", "development", alert); err != nil {
		t.Fatal(err)
	}
	r := fake.requests[0]
	if r.URL.Path != "/dev/3/device/00fc13adff785122" || r.Method != "POST" {
		t.Errorf("request = %s %s", r.Method, r.URL.Path)
	}
	if r.Header.Get("apns-priority") != "10" || r.Header.Get("apns-collapse-id") != "rec-r1" || r.Header.Get("apns-expiration") == "" {
		t.Errorf("headers = %v", r.Header)
	}
	var payload struct {
		APS struct {
			Alert    struct{ Title, Body string }
			Sound    string
			ThreadID string `json:"thread-id"`
		}
		RecordingID string
	}
	if err := json.Unmarshal(fake.bodies[0], &payload); err != nil {
		t.Fatal(err)
	}
	if payload.APS.Alert.Title != "Recorded" || payload.APS.ThreadID != "recording-r1" || payload.RecordingID != "r1" || payload.APS.Sound != "default" {
		t.Errorf("payload = %s", fake.bodies[0])
	}

	// The provider token is reused, then renewed after 40 minutes.
	_ = a.Send("00fc13adff785122", "production", alert)
	if len(fake.tokens) != 1 || !strings.HasPrefix(fake.requests[1].URL.Path, "/prod/") {
		t.Fatalf("tokens = %d, path %s", len(fake.tokens), fake.requests[1].URL.Path)
	}
	clock = clock.Add(41 * time.Minute)
	_ = a.Send("00fc13adff785122", "production", alert)
	if len(fake.tokens) != 2 {
		t.Fatal("token not renewed after 40 minutes")
	}

	// APNs calls it expired: a new one is signed (it's past 20 minutes) and the push retried.
	clock = clock.Add(25 * time.Minute)
	fake.expireOn = a.jwt
	if err := a.Send("00fc13adff785122", "production", alert); err != nil {
		t.Fatalf("retry after ExpiredProviderToken: %v", err)
	}
	if len(fake.tokens) != 3 {
		t.Fatalf("tokens = %d", len(fake.tokens))
	}

	// 410: the device is gone.
	fake.gone["deadbeefdeadbeef"] = true
	if err := a.Send("deadbeefdeadbeef", "production", alert); err == nil || !strings.Contains(err.Error(), "no longer registered") {
		t.Fatalf("410 = %v", err)
	}

	// Payloads over 4 KB are refused before sending.
	if err := a.Send("00fc13adff785122", "production", Alert{Body: strings.Repeat("x", 5000)}); err == nil {
		t.Fatal("oversized payload sent")
	}
}

func TestKeyErrors(t *testing.T) {
	if _, err := ParseKey([]byte("not pem")); err == nil {
		t.Error("garbage accepted")
	}
	path, _ := newKey(t)
	if _, err := NewAPNs(path, "", "TEAM", "topic"); err == nil {
		t.Error("missing key ID accepted")
	}
}

func TestNotifier(t *testing.T) {
	st, err := store.Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	a, fake := newSender(t)
	var hooked []map[string]any
	var hookMu sync.Mutex
	hook := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body map[string]any
		_ = json.NewDecoder(r.Body).Decode(&body)
		hookMu.Lock()
		hooked = append(hooked, body)
		hookMu.Unlock()
	}))
	defer hook.Close()

	now := time.Now()
	_ = st.PutDevice(store.Device{Token: "aaaa000000000001", Environment: "production", Name: "Alex's iPhone", Profile: "Alex"})
	_ = st.PutDevice(store.Device{Token: "aaaa000000000002", Environment: "production", Name: "Sam's iPad", Profile: "Sam", Events: []string{EventFailed}})
	_ = st.PutDevice(store.Device{Token: "aaaa0000000000ff", Environment: "production", Name: "Old phone"})
	fake.gone["aaaa0000000000ff"] = true
	n := &Notifier{Store: st, Sender: a, Webhooks: []string{hook.URL}, ServerName: "Living Room DVR",
		Log: slog.New(slog.NewTextHandler(io.Discard, nil)), now: func() time.Time { return now }}

	started := now.Add(-time.Second)
	rec := store.Recording{ID: "r1", Title: "The Late Brief", ChannelName: "Apex One", Status: store.StatusScheduled, Profile: "Alex"}
	n.RecordingChanged(rec) // scheduled: nothing to say
	rec.Status, rec.StartedAt = store.StatusRecording, &started
	n.RecordingChanged(rec)
	n.RecordingChanged(rec) // repeated update: not sent again
	ended := now
	rec.Status, rec.EndedAt, rec.CapturedSeconds = store.StatusCompleted, &ended, 1800
	n.RecordingChanged(rec)
	// Sam's failed recording.
	n.RecordingChanged(store.Recording{ID: "r2", Title: "Kids Club", Status: store.StatusFailed, Error: "stream offline", Profile: "Sam", Start: now, EndedAt: &ended})
	// An old recording seen for the first time after a restart isn't news.
	old := now.Add(-time.Hour)
	n.RecordingChanged(store.Recording{ID: "r3", Title: "Yesterday", Status: store.StatusCompleted, EndedAt: &old})

	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		hookMu.Lock()
		done := len(hooked) == 3
		hookMu.Unlock()
		if done {
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	time.Sleep(100 * time.Millisecond)

	byDevice := map[string][]string{}
	fake.mu.Lock()
	for i, r := range fake.requests {
		var p struct {
			APS struct{ Alert struct{ Title, Body string } }
		}
		_ = json.Unmarshal(fake.bodies[i], &p)
		token := r.URL.Path[strings.LastIndex(r.URL.Path, "/")+1:]
		byDevice[token] = append(byDevice[token], p.APS.Alert.Title+": "+p.APS.Alert.Body)
	}
	fake.mu.Unlock()
	alex := byDevice["aaaa000000000001"]
	if len(alex) != 2 || alex[0] != "Recording: The Late Brief on Apex One" || alex[1] != "Recorded: The Late Brief · 30 min" {
		t.Errorf("Alex got %q", alex)
	}
	if sam := byDevice["aaaa000000000002"]; len(sam) != 1 || sam[0] != "Recording failed: Kids Club: stream offline" {
		t.Errorf("Sam (failures only, own profile) got %q", sam)
	}
	if _, err := st.Device("aaaa0000000000ff"); err == nil {
		t.Error("the unregistered device should be removed")
	}
	hookMu.Lock()
	defer hookMu.Unlock()
	if len(hooked) != 3 || hooked[0]["event"] != EventStarted || hooked[2]["event"] != EventFailed || hooked[0]["server"] != "Living Room DVR" {
		t.Errorf("webhooks = %v", hooked)
	}

	// The test button.
	if err := n.Test("aaaa000000000001"); err != nil {
		t.Fatal(err)
	}
}

func TestRelay(t *testing.T) {
	var got map[string]any
	var auth string
	relay := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		auth = r.Header.Get("Authorization")
		_ = json.NewDecoder(r.Body).Decode(&got)
		if got["token"] == "gone" {
			w.WriteHeader(http.StatusGone)
		}
	}))
	defer relay.Close()
	r := &Relay{URL: relay.URL, Key: "relay-secret", Topic: "ca.zedtel.transfuse"}
	if err := r.Send("abcd", "development", Alert{Title: "Hi", Body: "There"}); err != nil {
		t.Fatal(err)
	}
	payload, _ := got["payload"].(map[string]any)
	if auth != "Bearer relay-secret" || got["environment"] != "development" || got["topic"] != "ca.zedtel.transfuse" || payload["aps"] == nil {
		t.Errorf("relay request = %v (auth %q)", got, auth)
	}
	if err := r.Send("gone", "production", Alert{}); err != ErrUnregistered {
		t.Errorf("410 = %v", err)
	}
}
