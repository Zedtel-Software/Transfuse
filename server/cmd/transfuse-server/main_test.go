package main

import (
	"io"
	"log/slog"
	"testing"
)

func TestHTTPSAndPublicAddress(t *testing.T) {
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	if c, err := httpsConfig(config{}, log); c != nil || err != nil {
		t.Fatal("no certificate means no HTTPS")
	}
	if _, err := httpsConfig(config{acmeDomain: "dvr.example.com", tlsCert: "a"}, log); err == nil {
		t.Fatal("ACME and files together should be refused")
	}
	if _, err := httpsConfig(config{tlsCert: "only-cert.pem"}, log); err == nil {
		t.Fatal("a certificate without its key should be refused")
	}
	c, err := httpsConfig(config{acmeDomain: "dvr.example.com", data: t.TempDir()}, log)
	if err != nil || c == nil || c.GetCertificate == nil {
		t.Fatalf("acme = %v %v", c, err)
	}
	found := false
	for _, p := range c.NextProtos {
		found = found || p == "acme-tls/1"
	}
	if !found {
		t.Errorf("TLS-ALPN-01 needs acme-tls/1 in NextProtos: %v", c.NextProtos)
	}

	for _, c := range []struct {
		in   config
		want string
	}{
		{config{}, ""},
		{config{acmeDomain: "dvr.example.com"}, "https://dvr.example.com"},
		{config{publicURL: "https://nas.tail.ts.net:8443/"}, "https://nas.tail.ts.net:8443"},
	} {
		if got, err := publicAddress(c.in); err != nil || got != c.want {
			t.Errorf("publicAddress(%+v) = %q %v", c.in, got, err)
		}
	}
	if _, err := publicAddress(config{publicURL: "dvr.example.com"}); err == nil {
		t.Error("a public URL needs its scheme")
	}
}

func TestRelayConfigFromFlags(t *testing.T) {
	cfg, err := relayConfig("", "key.p8", "ABC", "TEAM", "ca.zedtel.transfuse", "alex-nas:alex-relay-key-0123456789, bare-key-abcdefghijkl")
	if err != nil {
		t.Fatal(err)
	}
	if len(cfg.Apps) != 1 || cfg.Apps[0].Topic != "ca.zedtel.transfuse" || len(cfg.Callers) != 2 ||
		cfg.Callers[0].Name != "alex-nas" || cfg.Callers[1].Key != "bare-key-abcdefghijkl" {
		t.Fatalf("config = %+v", cfg)
	}
	if _, err := relayConfig("", "key.p8", "ABC", "TEAM", "t", "short"); err == nil {
		t.Error("short relay keys should be refused")
	}
	if _, err := relayConfig("", "", "", "", "t", ""); err == nil {
		t.Error("a relay needs a key")
	}
	if _, err := relayConfig("relay.json", "key.p8", "", "", "t", ""); err == nil {
		t.Error("config file and flags together should be refused")
	}
	if s, err := pushSender(config{pushRelay: "off"}); s != nil || err != nil {
		t.Error("off means no push")
	}
	if _, err := pushSender(config{pushRelay: "http://insecure/send"}); err == nil {
		t.Error("relays must be https")
	}
}
