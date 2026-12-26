package api

import (
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestLocalRequest(t *testing.T) {
	for _, c := range []struct {
		remote, xff, forwarded string
		local                  bool
	}{
		{remote: "192.168.1.20:5000", local: true},
		{remote: "10.0.0.7:5000", local: true},
		{remote: "100.101.102.103:5000", local: true}, // Tailscale
		{remote: "[fe80::1]:5000", local: true},
		{remote: "[fd7a:115c:a1e0::1]:5000", local: true},
		{remote: "127.0.0.1:5000", local: true},
		{remote: "203.0.113.9:5000", local: false},
		{remote: "[2001:db8::1]:5000", local: false},
		// A reverse proxy on the same machine: the client is the hop it added.
		{remote: "127.0.0.1:5000", xff: "203.0.113.9", local: false},
		{remote: "127.0.0.1:5000", xff: "198.51.100.1, 192.168.1.30", local: true},
		{remote: "127.0.0.1:5000", xff: "192.168.1.30, 203.0.113.9", local: false},
		// A public client can't claim to be local.
		{remote: "203.0.113.9:5000", xff: "192.168.1.30", local: false},
		{remote: "127.0.0.1:5000", forwarded: "for=192.168.1.30", local: false},
	} {
		r := httptest.NewRequest("GET", "/", nil)
		r.RemoteAddr = c.remote
		if c.xff != "" {
			r.Header.Set("X-Forwarded-For", c.xff)
		}
		if c.forwarded != "" {
			r.Header.Set("Forwarded", c.forwarded)
		}
		if got := LocalRequest(r); got != c.local {
			t.Errorf("%s xff=%q fwd=%q: local = %v", c.remote, c.xff, c.forwarded, got)
		}
	}
}

func TestOpenServerRefusesTheInternet(t *testing.T) {
	h := newHarness(t, "", 2)
	req, _ := http.NewRequest("GET", h.srv.URL+"/api/v1/recordings", nil)
	req.Header.Set("X-Forwarded-For", "203.0.113.9") // as a reverse proxy would send it
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusForbidden {
		t.Fatalf("open server from the internet = %d", resp.StatusCode)
	}
	if resp := h.do("GET", "/api/v1/recordings", "", nil); resp.StatusCode != http.StatusOK {
		t.Fatalf("from the LAN = %d", resp.StatusCode)
	}

	// With a password, remote clients may sign in.
	pw := newHarness(t, "secret", 2)
	req, _ = http.NewRequest("GET", pw.srv.URL+"/api/v1/status", nil)
	req.Header.Set("X-Forwarded-For", "203.0.113.9")
	resp, _ = http.DefaultClient.Do(req)
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("password server from the internet = %d", resp.StatusCode)
	}
}
