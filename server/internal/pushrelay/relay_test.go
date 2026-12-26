package pushrelay

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/push"
	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

type sent struct {
	token, env, collapse string
	payload              []byte
}

type fakeSender struct {
	mu   sync.Mutex
	sent []sent
	gone map[string]bool
}

func (f *fakeSender) SendPayload(token, env string, payload []byte, collapse string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.gone[token] {
		return push.ErrUnregistered
	}
	f.sent = append(f.sent, sent{token, env, collapse, payload})
	return nil
}

var quiet = slog.New(slog.NewTextHandler(io.Discard, nil))

const token = "00fc13adff785122b4ad28809a3420982341241421348097878e577c991de8f0"

func post(t *testing.T, h http.Handler, body, key string) (int, string) {
	t.Helper()
	req := httptest.NewRequest("POST", "/send", strings.NewReader(body))
	req.RemoteAddr = "203.0.113.9:4000"
	if key != "" {
		req.Header.Set("Authorization", "Bearer "+key)
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec.Code, rec.Body.String()
}

func TestOpenRelayRules(t *testing.T) {
	transfuse, other := &fakeSender{gone: map[string]bool{"deadbeefdeadbeef": true}}, &fakeSender{}
	r := WithSender(Config{}, quiet,
		map[string]PayloadSender{"ca.zedtel.transfuse": transfuse, "com.example.other": other})
	h := r.Handler()

	ok := `{"token":"` + strings.ToUpper(token) + `","environment":"development","topic":"ca.zedtel.transfuse","pushType":"alert","collapseId":"rec-1","payload":{"aps":{"alert":{"title":"Recorded","body":"News"}}}}`
	if code, body := post(t, h, ok, ""); code != 200 {
		t.Fatalf("send = %d %s", code, body)
	}
	if s := transfuse.sent[0]; s.token != token || s.env != "development" || s.collapse != "rec-1" || !strings.Contains(string(s.payload), `"Recorded"`) {
		t.Fatalf("forwarded = %+v", s)
	}

	for name, body := range map[string]string{
		"not hex":       `{"token":"zz","topic":"ca.zedtel.transfuse","payload":{"aps":{}}}`,
		"environment":   `{"token":"` + token + `","environment":"staging","topic":"ca.zedtel.transfuse","payload":{"aps":{}}}`,
		"unknown app":   `{"token":"` + token + `","topic":"com.evil.app","payload":{"aps":{}}}`,
		"no topic (2)":  `{"token":"` + token + `","payload":{"aps":{}}}`,
		"background":    `{"token":"` + token + `","topic":"ca.zedtel.transfuse","pushType":"background","payload":{"aps":{}}}`,
		"no aps":        `{"token":"` + token + `","topic":"ca.zedtel.transfuse","payload":{"hello":1}}`,
		"extra field":   `{"token":"` + token + `","topic":"ca.zedtel.transfuse","payload":{"aps":{}},"priority":10}`,
		"long collapse": `{"token":"` + token + `","topic":"ca.zedtel.transfuse","collapseId":"` + strings.Repeat("x", 65) + `","payload":{"aps":{}}}`,
	} {
		if code, _ := post(t, h, body, ""); code != 400 {
			t.Errorf("%s: %d", name, code)
		}
	}

	// The device is gone: the server is told so it can forget it.
	gone := `{"token":"deadbeefdeadbeef","topic":"ca.zedtel.transfuse","payload":{"aps":{}}}`
	if code, _ := post(t, h, gone, ""); code != 410 {
		t.Fatalf("unregistered = %d", code)
	}

	// Rate limits: per device per hour, and per caller per minute (every request counts).
	r2 := WithSender(Config{Limits: Limits{PerCallerPerMinute: 100, PerDevicePerHour: 2}}, quiet, map[string]PayloadSender{"ca.zedtel.transfuse": transfuse})
	h2 := r2.Handler()
	single := `{"token":"` + token + `","payload":{"aps":{}}}` // one app: the topic is implied
	for i := 0; i < 2; i++ {
		if code, body := post(t, h2, single, ""); code != 200 {
			t.Fatalf("send %d = %d %s", i, code, body)
		}
	}
	if code, _ := post(t, h2, single, ""); code != 429 {
		t.Fatalf("third for the device = %d", code)
	}
	r3 := WithSender(Config{Limits: Limits{PerCallerPerMinute: 2, PerDevicePerHour: 100}}, quiet, map[string]PayloadSender{"ca.zedtel.transfuse": transfuse})
	clock := time.Now()
	r3.now = func() time.Time { return clock }
	h3 := r3.Handler()
	post(t, h3, single, "")
	post(t, h3, single, "")
	if code, _ := post(t, h3, single, ""); code != 429 {
		t.Fatalf("third from the caller = %d", code)
	}
	clock = clock.Add(61 * time.Second)
	if code, _ := post(t, h3, single, ""); code != 200 {
		t.Fatalf("after a minute = %d", code)
	}
}

func TestRelayKeys(t *testing.T) {
	sender := &fakeSender{}
	cfg := Config{Callers: []Caller{
		{Name: "alex-nas", Key: "alex-relay-key-0123456789"},
		{Name: "friend", Key: "friend-relay-key-987654321", Topics: []string{"com.example.other"}},
	}}
	h := WithSender(cfg, quiet, map[string]PayloadSender{"ca.zedtel.transfuse": sender, "com.example.other": &fakeSender{}}).Handler()
	body := `{"token":"` + token + `","topic":"ca.zedtel.transfuse","payload":{"aps":{}}}`
	if code, _ := post(t, h, body, ""); code != 401 {
		t.Fatalf("no key = %d", code)
	}
	if code, _ := post(t, h, body, "wrong-key-wrong-key"); code != 401 {
		t.Fatalf("wrong key = %d", code)
	}
	if code, _ := post(t, h, body, "alex-relay-key-0123456789"); code != 200 {
		t.Fatalf("right key = %d", code)
	}
	if code, msg := post(t, h, body, "friend-relay-key-987654321"); code != 400 || !strings.Contains(msg, "can't send") {
		t.Fatalf("key limited to another app = %d %s", code, msg)
	}

	req := httptest.NewRequest("GET", "/health", nil)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	var health struct {
		OK   bool
		Apps []string
		Open bool
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &health)
	if !health.OK || len(health.Apps) != 2 || health.Open {
		t.Fatalf("health = %s", rec.Body.String())
	}
}

func TestConfigFile(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "relay.json")
	_ = os.WriteFile(path, []byte(`{"apps":[{"topic":"ca.zedtel.transfuse","keyFile":"k.p8","keyId":"ABC","teamId":"T"}],"callers":[{"name":"a","key":"k"}],"limits":{"perDevicePerHour":10},"trustProxy":true}`), 0o600)
	cfg, err := LoadConfig(path)
	if err != nil || len(cfg.Apps) != 1 || cfg.Limits.PerDevicePerHour != 10 || !cfg.TrustProxy {
		t.Fatalf("config = %+v %v", cfg, err)
	}
	_ = os.WriteFile(path, []byte(`{"apps":[],"typo":1}`), 0o600)
	if _, err := LoadConfig(path); err == nil {
		t.Fatal("unknown fields should be refused")
	}
	if _, err := New(Config{}, quiet); err == nil {
		t.Fatal("a relay without apps should be refused")
	}
}

// TestEndToEnd: a server's notifier sends through push.Relay to this relay over HTTPS,
// which signs for APNs and delivers to a fake HTTP/2 APNs.
func TestEndToEnd(t *testing.T) {
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	der, _ := x509.MarshalPKCS8PrivateKey(key)
	keyFile := filepath.Join(t.TempDir(), "AuthKey_ABC123DEFG.p8")
	_ = os.WriteFile(keyFile, pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der}), 0o600)

	var mu sync.Mutex
	var delivered []string
	apns := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.ProtoMajor != 2 || !strings.HasPrefix(r.Header.Get("authorization"), "bearer ") || r.Header.Get("apns-topic") != "ca.zedtel.transfuse" {
			w.WriteHeader(400)
			return
		}
		body, _ := io.ReadAll(r.Body)
		mu.Lock()
		delivered = append(delivered, r.URL.Path+" "+string(body))
		mu.Unlock()
		if strings.HasSuffix(r.URL.Path, "/aaaa0000000000ff") {
			w.WriteHeader(410)
			_, _ = w.Write([]byte(`{"reason":"Unregistered"}`))
		}
	}))
	apns.EnableHTTP2 = true
	apns.StartTLS()
	defer apns.Close()

	relay, err := New(Config{Apps: []App{{Topic: "ca.zedtel.transfuse", KeyFile: keyFile, KeyID: "ABC123DEFG", TeamID: "TEAM123456"}},
		Callers: []Caller{{Name: "alex-nas", Key: "alex-relay-key-0123456789"}}}, quiet)
	if err != nil {
		t.Fatal(err)
	}
	sender := relay.senders["ca.zedtel.transfuse"].(*push.APNs)
	sender.Production, sender.Development, sender.Client = apns.URL, apns.URL+"/sandbox", apns.Client()
	relaySrv := httptest.NewTLSServer(relay.Handler())
	defer relaySrv.Close()

	st, _ := store.Open(t.TempDir())
	_ = st.PutDevice(store.Device{Token: "aaaa000000000001", Environment: "production", Name: "Alex's iPhone"})
	_ = st.PutDevice(store.Device{Token: "aaaa0000000000ff", Environment: "development", Name: "Old iPad"})
	n := &push.Notifier{Store: st, ServerName: "Living Room DVR", Log: quiet,
		Sender: &push.Relay{URL: relaySrv.URL + "/send", Key: "alex-relay-key-0123456789", Topic: "ca.zedtel.transfuse", Client: relaySrv.Client()}}

	if err := n.Test("aaaa000000000001"); err != nil {
		t.Fatalf("test through the relay: %v", err)
	}
	if err := n.Test("aaaa0000000000ff"); err == nil {
		t.Fatal("an unregistered device should fail")
	}
	if _, err := st.Device("aaaa0000000000ff"); err == nil {
		t.Fatal("the server should forget a device the relay reports gone")
	}
	mu.Lock()
	defer mu.Unlock()
	if len(delivered) != 2 || !strings.HasPrefix(delivered[0], "/3/device/aaaa000000000001 ") || !strings.Contains(delivered[0], "Living Room DVR") ||
		!strings.HasPrefix(delivered[1], "/sandbox/3/device/aaaa0000000000ff") {
		t.Fatalf("APNs got %q", delivered)
	}

	// A wrong relay key never reaches APNs.
	bad := &push.Relay{URL: relaySrv.URL + "/send", Key: "nope-nope-nope-nope", Client: relaySrv.Client()}
	if err := bad.Send("aaaa000000000001", "production", push.Alert{Title: "x"}); err == nil || !strings.Contains(err.Error(), "401") {
		t.Fatalf("wrong key = %v", err)
	}
}
