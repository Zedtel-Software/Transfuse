// Package push tells the apps about recordings when they aren't open: Apple Push
// Notification service (with the app developer's key, or through a relay that holds it),
// and plain webhooks for anything else (Home Assistant, ntfy, scripts).
package push

import (
	"bytes"
	"crypto/ecdsa"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"
)

// APNs hosts (developer.apple.com: "Sending notification requests to APNs").
const (
	ProductionHost  = "https://api.push.apple.com"
	DevelopmentHost = "https://api.sandbox.push.apple.com"
)

// ErrUnregistered means the token is no longer valid; stop sending to it (410, and
// BadDeviceToken / DeviceTokenNotForTopic, which won't succeed on a retry either).
var ErrUnregistered = errors.New("the device is no longer registered for notifications")

// Alert is what a notification says.
type Alert struct {
	Title string
	Body  string
	// Thread groups notifications (one per recording); Collapse replaces an earlier one.
	Thread   string
	Collapse string
	// Data is added next to "aps" for the app (recording id, event).
	Data map[string]string
}

// Payload is the APNs JSON for an alert.
func (a Alert) Payload() ([]byte, error) {
	body := map[string]any{"aps": map[string]any{
		"alert":     map[string]string{"title": a.Title, "body": a.Body},
		"sound":     "default",
		"thread-id": a.Thread,
	}}
	for k, v := range a.Data {
		if k != "aps" {
			body[k] = v
		}
	}
	raw, err := json.Marshal(body)
	if err == nil && len(raw) > 4096 {
		return nil, fmt.Errorf("notification payload is %d bytes; APNs allows 4096", len(raw))
	}
	return raw, err
}

// Sender delivers one alert to one device.
type Sender interface {
	Send(token, environment string, alert Alert) error
}

// APNs sends with token-based authentication: a .p8 key from the Apple Developer account.
type APNs struct {
	KeyID  string
	TeamID string
	// Topic is the app's bundle ID.
	Topic string
	key   *ecdsa.PrivateKey

	// Hosts, overridable in tests.
	Production, Development string
	Client                  *http.Client
	now                     func() time.Time

	mu       sync.Mutex
	jwt      string
	issuedAt time.Time
}

// NewAPNs loads the .p8 key (PKCS #8, P-256).
func NewAPNs(keyFile, keyID, teamID, topic string) (*APNs, error) {
	raw, err := os.ReadFile(keyFile)
	if err != nil {
		return nil, fmt.Errorf("APNs key: %w", err)
	}
	key, err := ParseKey(raw)
	if err != nil {
		return nil, err
	}
	if keyID == "" || teamID == "" || topic == "" {
		return nil, errors.New("APNs needs the key ID, team ID and the app's bundle ID")
	}
	return &APNs{KeyID: keyID, TeamID: teamID, Topic: topic, key: key, Production: ProductionHost, Development: DevelopmentHost,
		Client: &http.Client{Timeout: 30 * time.Second, Transport: &http.Transport{
			Proxy:             http.ProxyFromEnvironment,
			ForceAttemptHTTP2: true, // APNs is HTTP/2 only
			TLSClientConfig:   &tls.Config{MinVersion: tls.VersionTLS12},
			IdleConnTimeout:   time.Hour, // reuse the connection (Apple's best practice)
		}}, now: time.Now}, nil
}

// ParseKey reads an APNs auth key (.p8).
func ParseKey(raw []byte) (*ecdsa.PrivateKey, error) {
	block, _ := pem.Decode(raw)
	if block == nil {
		return nil, errors.New("APNs key: not a PEM file (.p8)")
	}
	parsed, err := x509.ParsePKCS8PrivateKey(block.Bytes)
	if err != nil {
		return nil, fmt.Errorf("APNs key: %w", err)
	}
	key, ok := parsed.(*ecdsa.PrivateKey)
	if !ok {
		return nil, errors.New("APNs key: not an elliptic-curve key")
	}
	return key, nil
}

// providerToken is the signed JWT, reused for 40 minutes: Apple rejects tokens older than
// an hour and refreshes more often than every 20 minutes.
func (a *APNs) providerToken(force bool) (string, error) {
	a.mu.Lock()
	defer a.mu.Unlock()
	now := a.now()
	age := now.Sub(a.issuedAt)
	if a.jwt != "" && age < 40*time.Minute && !(force && age >= 20*time.Minute) {
		return a.jwt, nil
	}
	enc := base64.RawURLEncoding
	header, _ := json.Marshal(map[string]string{"alg": "ES256", "kid": a.KeyID})
	claims, _ := json.Marshal(map[string]any{"iss": a.TeamID, "iat": now.Unix()})
	unsigned := enc.EncodeToString(header) + "." + enc.EncodeToString(claims)
	digest := sha256.Sum256([]byte(unsigned))
	r, s, err := ecdsa.Sign(rand.Reader, a.key, digest[:])
	if err != nil {
		return "", err
	}
	// JWS ES256 signatures are R and S as two 32-byte big-endian numbers (RFC 7518 §3.4).
	sig := make([]byte, 64)
	r.FillBytes(sig[:32])
	s.FillBytes(sig[32:])
	a.jwt, a.issuedAt = unsigned+"."+enc.EncodeToString(sig), now
	return a.jwt, nil
}

// Send posts one alert. ErrUnregistered means forget the device.
func (a *APNs) Send(token, environment string, alert Alert) error {
	payload, err := alert.Payload()
	if err != nil {
		return err
	}
	return a.SendPayload(token, environment, payload, alert.Collapse)
}

// SendPayload posts an alert payload that's already JSON (the push relay forwards these).
func (a *APNs) SendPayload(token, environment string, payload []byte, collapse string) error {
	if len(payload) > 4096 {
		return fmt.Errorf("notification payload is %d bytes; APNs allows 4096", len(payload))
	}
	host := a.Production
	if environment == "development" {
		host = a.Development
	}
	for attempt := 0; attempt < 2; attempt++ {
		jwt, err := a.providerToken(attempt > 0)
		if err != nil {
			return err
		}
		req, _ := http.NewRequest("POST", host+"/3/device/"+token, bytes.NewReader(payload))
		req.Header.Set("authorization", "bearer "+jwt)
		req.Header.Set("apns-topic", a.Topic)
		req.Header.Set("apns-push-type", "alert")
		req.Header.Set("apns-priority", "10")
		req.Header.Set("apns-expiration", fmt.Sprint(a.now().Add(24*time.Hour).Unix()))
		if collapse != "" {
			req.Header.Set("apns-collapse-id", collapse)
		}
		resp, err := a.Client.Do(req)
		if err != nil {
			return fmt.Errorf("APNs: %w", err)
		}
		var body struct {
			Reason string `json:"reason"`
		}
		_ = json.NewDecoder(io.LimitReader(resp.Body, 4096)).Decode(&body)
		resp.Body.Close()
		switch {
		case resp.StatusCode == http.StatusOK:
			return nil
		case resp.StatusCode == http.StatusGone, body.Reason == "BadDeviceToken", body.Reason == "DeviceTokenNotForTopic":
			return fmt.Errorf("%w (%s)", ErrUnregistered, body.Reason)
		case resp.StatusCode == http.StatusForbidden && body.Reason == "ExpiredProviderToken" && attempt == 0:
			continue // sign a fresh token and try once more
		default:
			return fmt.Errorf("APNs answered %d %s", resp.StatusCode, body.Reason)
		}
	}
	return errors.New("APNs kept refusing the provider token")
}

// OfficialRelay is the push relay servers use when they have no APNs key or relay of their
// own. It's empty in source; official builds set it with
// -ldflags "-X github.com/Zedtel-Software/transfuse/server/internal/push.OfficialRelay=https://…/send".
var OfficialRelay = ""

// Relay forwards notifications to a service that holds the APNs key (so self-hosted servers
// don't need one): POST {token, environment, topic, payload} with an optional bearer key.
// 410 from the relay means the device is gone.
type Relay struct {
	URL    string
	Key    string
	Topic  string
	Client *http.Client
}

func (r *Relay) Send(token, environment string, alert Alert) error {
	payload, err := alert.Payload()
	if err != nil {
		return err
	}
	body, _ := json.Marshal(map[string]any{"token": token, "environment": environment, "topic": r.Topic,
		"pushType": "alert", "collapseId": alert.Collapse, "payload": json.RawMessage(payload)})
	req, _ := http.NewRequest("POST", r.URL, bytes.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	if r.Key != "" {
		req.Header.Set("Authorization", "Bearer "+r.Key)
	}
	client := r.Client
	if client == nil {
		client = &http.Client{Timeout: 30 * time.Second}
	}
	resp, err := client.Do(req)
	if err != nil {
		return fmt.Errorf("push relay: %w", err)
	}
	defer resp.Body.Close()
	msg, _ := io.ReadAll(io.LimitReader(resp.Body, 512))
	switch {
	case resp.StatusCode/100 == 2:
		return nil
	case resp.StatusCode == http.StatusGone:
		return ErrUnregistered
	default:
		return fmt.Errorf("push relay answered %s: %s", resp.Status, strings.TrimSpace(string(msg)))
	}
}
