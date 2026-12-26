package certs

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/pem"
	"math/big"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func writePair(t *testing.T, dir, name string, notAfter time.Time) {
	t.Helper()
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	tmpl := &x509.Certificate{SerialNumber: big.NewInt(time.Now().UnixNano()), Subject: pkix.Name{CommonName: name},
		DNSNames: []string{name}, NotBefore: time.Now().Add(-time.Hour), NotAfter: notAfter}
	der, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &key.PublicKey, key)
	if err != nil {
		t.Fatal(err)
	}
	keyDER, _ := x509.MarshalECPrivateKey(key)
	_ = os.WriteFile(filepath.Join(dir, "cert.pem"), pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der}), 0o644)
	_ = os.WriteFile(filepath.Join(dir, "key.pem"), pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: keyDER}), 0o600)
}

func TestReloadsRenewedCertificate(t *testing.T) {
	dir := t.TempDir()
	first := time.Now().Add(24 * time.Hour).Truncate(time.Second)
	writePair(t, dir, "dvr.example.ts.net", first)
	f, err := Load(filepath.Join(dir, "cert.pem"), filepath.Join(dir, "key.pem"))
	if err != nil {
		t.Fatal(err)
	}
	clock := time.Now()
	f.now = func() time.Time { return clock }
	if !f.Expiry().Equal(first) {
		t.Fatalf("expiry = %v", f.Expiry())
	}

	// Renewed on disk: picked up after the next check.
	second := time.Now().Add(90 * 24 * time.Hour).Truncate(time.Second)
	writePair(t, dir, "dvr.example.ts.net", second)
	later := time.Now().Add(time.Hour)
	_ = os.Chtimes(filepath.Join(dir, "cert.pem"), later, later)
	if c, _ := f.GetCertificate(nil); c.Leaf.NotAfter.Equal(second) {
		t.Fatal("reloaded before the minute was up")
	}
	clock = clock.Add(2 * time.Minute)
	if c, _ := f.GetCertificate(nil); !c.Leaf.NotAfter.Equal(second) {
		t.Fatalf("not reloaded: %v", c.Leaf.NotAfter)
	}

	// A half-written renewal keeps the working certificate.
	_ = os.WriteFile(filepath.Join(dir, "key.pem"), []byte("garbage"), 0o600)
	evenLater := later.Add(time.Hour)
	_ = os.Chtimes(filepath.Join(dir, "key.pem"), evenLater, evenLater)
	clock = clock.Add(2 * time.Minute)
	if c, err := f.GetCertificate(nil); err != nil || !c.Leaf.NotAfter.Equal(second) {
		t.Fatalf("broken renewal replaced the certificate: %v %v", c, err)
	}

	if _, err := Load(filepath.Join(dir, "missing.pem"), filepath.Join(dir, "key.pem")); err == nil {
		t.Fatal("missing files should fail at start")
	}
}
