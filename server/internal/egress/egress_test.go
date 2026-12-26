package egress

import (
	"bufio"
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/binary"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"strings"
	"sync/atomic"
	"testing"

	"golang.org/x/crypto/curve25519"
	"golang.org/x/net/dns/dnsmessage"
	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun/netstack"

	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

func keyPair(t *testing.T) (private, public []byte) {
	t.Helper()
	private = make([]byte, 32)
	if _, err := rand.Read(private); err != nil {
		t.Fatal(err)
	}
	private[0] &= 248
	private[31] = (private[31] & 127) | 64
	public, err := curve25519.X25519(private, curve25519.Basepoint)
	if err != nil {
		t.Fatal(err)
	}
	return private, public
}

func lookup(exits ...store.Exit) func(string) (store.Exit, error) {
	return func(id string) (store.Exit, error) {
		for _, x := range exits {
			if x.ID == id {
				return x, nil
			}
		}
		return store.Exit{}, store.ErrNotFound
	}
}

func TestParseWireGuard(t *testing.T) {
	_, pub := keyPair(t)
	priv, _ := keyPair(t)
	conf := fmt.Sprintf(`
# Mullvad-style config
[Interface]
PrivateKey = %s
Address = 10.64.12.34/32,fc00:bbbb:bbbb:bb01::1:c21/128
DNS = 10.64.0.1, example.lan

[Peer]
PublicKey = %s
AllowedIPs = 0.0.0.0/0,::0/0
Endpoint = us-nyc-wg-301.example.net:51820
PersistentKeepalive = 25
`, base64.StdEncoding.EncodeToString(priv), base64.StdEncoding.EncodeToString(pub))
	cfg, err := ParseWireGuard(conf)
	if err != nil {
		t.Fatal(err)
	}
	if cfg.PrivateKey != hex.EncodeToString(priv) || len(cfg.Addresses) != 2 || cfg.MTU != 1420 {
		t.Fatalf("interface: %+v", cfg)
	}
	if len(cfg.DNS) != 1 || cfg.DNS[0].String() != "10.64.0.1" {
		t.Fatalf("dns: %v (search domains are skipped)", cfg.DNS)
	}
	if cfg.Endpoint() != "us-nyc-wg-301.example.net:51820" || cfg.Peers[0].Keepalive != 25 || len(cfg.Peers[0].AllowedIPs) != 2 {
		t.Fatalf("peer: %+v", cfg.Peers[0])
	}
	uapi, err := cfg.uapi(func(string) (netip.Addr, error) { return netip.MustParseAddr("203.0.113.7"), nil })
	if err != nil || !strings.Contains(uapi, "endpoint=203.0.113.7:51820\n") || !strings.Contains(uapi, "public_key="+hex.EncodeToString(pub)) {
		t.Fatalf("uapi: %v\n%s", err, uapi)
	}

	for name, bad := range map[string]string{
		"no key":      "[Interface]\nAddress = 10.0.0.2/32\n[Peer]\nPublicKey = " + base64.StdEncoding.EncodeToString(pub) + "\nEndpoint = a:1\n",
		"short key":   "[Interface]\nPrivateKey = abc\n",
		"no peer":     "[Interface]\nPrivateKey = " + base64.StdEncoding.EncodeToString(priv) + "\nAddress = 10.0.0.2\n",
		"no endpoint": "[Interface]\nPrivateKey = " + base64.StdEncoding.EncodeToString(priv) + "\nAddress = 10.0.0.2\n[Peer]\nPublicKey = " + base64.StdEncoding.EncodeToString(pub) + "\n",
		"garbage":     "hello world",
	} {
		if _, err := ParseWireGuard(bad); err == nil {
			t.Errorf("%s: accepted", name)
		}
	}
}

func TestValidate(t *testing.T) {
	cases := []struct {
		exit store.Exit
		ok   bool
	}{
		{store.Exit{Name: "US", Kind: store.ExitSOCKS5, ProxyURL: "socks5://user:pw@10.0.0.5:1080"}, true},
		{store.Exit{Name: "UK", Kind: store.ExitHTTP, ProxyURL: "http://gluetun-uk:8888"}, true},
		{store.Exit{Name: "UK", Kind: store.ExitHTTP, ProxyURL: "socks5://gluetun-uk:8888"}, false},
		{store.Exit{Name: "No port", Kind: store.ExitSOCKS5, ProxyURL: "socks5://host"}, false},
		{store.Exit{Name: "", Kind: store.ExitSOCKS5, ProxyURL: "socks5://host:1"}, false},
		{store.Exit{Name: "X", Kind: "openvpn"}, false},
		{store.Exit{Name: "WG", Kind: store.ExitWireGuard, WireGuard: "nope"}, false},
	}
	for _, c := range cases {
		if err := Validate(c.exit); (err == nil) != c.ok {
			t.Errorf("%+v: %v", c.exit, err)
		}
	}
	s := Summarize(store.Exit{ID: "a", Name: "US", Kind: store.ExitSOCKS5, ProxyURL: "socks5://user:secret@10.0.0.5:1080"})
	if s.Endpoint != "10.0.0.5:1080" {
		t.Fatalf("summary: %+v (no credentials)", s)
	}
}

// vpnServer is a WireGuard peer on a userspace network stack, standing in for a VPN provider:
// it serves HTTP on 10.9.0.1 and answers DNS for *.test with 10.9.0.1.
type vpnServer struct {
	endpoint  string
	publicKey []byte
	requests  atomic.Int32
	dnsHits   atomic.Int32
	close     func()
}

func startVPNServer(t *testing.T, clientPublic []byte) *vpnServer {
	t.Helper()
	private, public := keyPair(t)
	tunDev, tnet, err := netstack.CreateNetTUN([]netip.Addr{netip.MustParseAddr("10.9.0.1")}, nil, 1420)
	if err != nil {
		t.Fatal(err)
	}
	dev := device.NewDevice(tunDev, conn.NewDefaultBind(), device.NewLogger(device.LogLevelSilent, ""))
	// Pick a free UDP port for the server's listener.
	probe, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	port := probe.LocalAddr().(*net.UDPAddr).Port
	probe.Close()
	err = dev.IpcSet(fmt.Sprintf("private_key=%s\nlisten_port=%d\npublic_key=%s\nallowed_ip=10.9.0.2/32\n",
		hex.EncodeToString(private), port, hex.EncodeToString(clientPublic)))
	if err != nil {
		t.Fatal(err)
	}
	if err := dev.Up(); err != nil {
		t.Fatal(err)
	}
	s := &vpnServer{endpoint: fmt.Sprintf("127.0.0.1:%d", port), publicKey: public}

	listener, err := tnet.ListenTCP(&net.TCPAddr{Port: 80})
	if err != nil {
		t.Fatal(err)
	}
	mux := http.NewServeMux()
	mux.HandleFunc("/cdn-cgi/trace", func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprintf(w, "fl=1\nh=x\nip=198.51.100.23\nts=1\nloc=US\ncolo=EWR\n")
	})
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		s.requests.Add(1)
		fmt.Fprintf(w, "hello from inside the tunnel, host=%s from=%s", r.Host, r.RemoteAddr)
	})
	httpServer := &http.Server{Handler: mux}
	go httpServer.Serve(listener)

	udp, err := tnet.ListenUDP(&net.UDPAddr{Port: 53})
	if err != nil {
		t.Fatal(err)
	}
	go s.serveDNS(udp)

	s.close = func() {
		httpServer.Close()
		udp.Close()
		dev.Close()
	}
	t.Cleanup(s.close)
	return s
}

func (s *vpnServer) serveDNS(c net.PacketConn) {
	buf := make([]byte, 1500)
	for {
		n, addr, err := c.ReadFrom(buf)
		if err != nil {
			return
		}
		var p dnsmessage.Parser
		header, err := p.Start(buf[:n])
		if err != nil {
			continue
		}
		q, err := p.Question()
		if err != nil {
			continue
		}
		s.dnsHits.Add(1)
		b := dnsmessage.NewBuilder(nil, dnsmessage.Header{ID: header.ID, Response: true, Authoritative: true})
		b.EnableCompression()
		_ = b.StartQuestions()
		_ = b.Question(q)
		_ = b.StartAnswers()
		if q.Type == dnsmessage.TypeA && strings.HasSuffix(q.Name.String(), ".test.") {
			_ = b.AResource(dnsmessage.ResourceHeader{Name: q.Name, Class: dnsmessage.ClassINET, TTL: 60},
				dnsmessage.AResource{A: [4]byte{10, 9, 0, 1}})
		}
		out, err := b.Finish()
		if err == nil {
			_, _ = c.WriteTo(out, addr)
		}
	}
}

func TestWireGuardExitEndToEnd(t *testing.T) {
	clientPrivate, clientPublic := keyPair(t)
	vpn := startVPNServer(t, clientPublic)
	exit := store.Exit{ID: "us", Name: "New York", Country: "US", Kind: store.ExitWireGuard, WireGuard: fmt.Sprintf(
		"[Interface]\nPrivateKey = %s\nAddress = 10.9.0.2/32\nDNS = 10.9.0.1\n\n[Peer]\nPublicKey = %s\nEndpoint = %s\nAllowedIPs = 0.0.0.0/0\n",
		base64.StdEncoding.EncodeToString(clientPrivate), base64.StdEncoding.EncodeToString(vpn.publicKey), vpn.endpoint)}
	if err := Validate(exit); err != nil {
		t.Fatal(err)
	}
	m := &Manager{Lookup: lookup(exit), CheckURL: "http://10.9.0.1/cdn-cgi/trace"}
	defer m.Close()

	client, err := m.Client("us")
	if err != nil {
		t.Fatal(err)
	}
	// A host name only the tunnel's DNS server knows: resolved inside the tunnel.
	resp, err := client.Get("http://stream.test/live.m3u8")
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if !strings.Contains(string(body), "host=stream.test") || !strings.Contains(string(body), "from=10.9.0.2:") {
		t.Fatalf("body: %s", body)
	}
	if vpn.requests.Load() != 1 || vpn.dnsHits.Load() == 0 {
		t.Fatalf("requests %d, dns %d", vpn.requests.Load(), vpn.dnsHits.Load())
	}

	again, err := m.Client("us")
	if err != nil || again != client {
		t.Fatal("the running tunnel is reused")
	}
	loc, err := m.Check(context.Background(), "us")
	if err != nil || loc.IP != "198.51.100.23" || loc.Country != "US" {
		t.Fatalf("check: %+v %v", loc, err)
	}

	if _, err := m.Client("nope"); !errors.Is(err, ErrUnknownExit) {
		t.Fatalf("unknown exit: %v", err)
	}
}

// socksServer is a minimal SOCKS5 proxy (no auth or user/pass) that resolves names itself
// through `hosts`, like a VPN provider's proxy would.
func socksServer(t *testing.T, hosts map[string]string, user, pass string) (addr string, connections *atomic.Int32) {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	connections = &atomic.Int32{}
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			connections.Add(1)
			go func(c net.Conn) {
				defer c.Close()
				r := bufio.NewReader(c)
				head := make([]byte, 2)
				if _, err := io.ReadFull(r, head); err != nil {
					return
				}
				methods := make([]byte, head[1])
				io.ReadFull(r, methods)
				if user != "" {
					c.Write([]byte{5, 2})
					b := make([]byte, 2)
					io.ReadFull(r, b)
					u := make([]byte, b[1])
					io.ReadFull(r, u)
					l := make([]byte, 1)
					io.ReadFull(r, l)
					p := make([]byte, l[0])
					io.ReadFull(r, p)
					if string(u) != user || string(p) != pass {
						c.Write([]byte{1, 1})
						return
					}
					c.Write([]byte{1, 0})
				} else {
					c.Write([]byte{5, 0})
				}
				req := make([]byte, 4)
				if _, err := io.ReadFull(r, req); err != nil {
					return
				}
				var host string
				switch req[3] {
				case 1:
					ip := make([]byte, 4)
					io.ReadFull(r, ip)
					host = net.IP(ip).String()
				case 3:
					l := make([]byte, 1)
					io.ReadFull(r, l)
					name := make([]byte, l[0])
					io.ReadFull(r, name)
					host = string(name)
				default:
					return
				}
				portBytes := make([]byte, 2)
				io.ReadFull(r, portBytes)
				target := net.JoinHostPort(host, fmt.Sprint(binary.BigEndian.Uint16(portBytes)))
				if mapped, ok := hosts[host]; ok {
					target = mapped
				}
				upstream, err := net.Dial("tcp", target)
				if err != nil {
					c.Write([]byte{5, 4, 0, 1, 0, 0, 0, 0, 0, 0})
					return
				}
				defer upstream.Close()
				c.Write([]byte{5, 0, 0, 1, 0, 0, 0, 0, 0, 0})
				go io.Copy(upstream, r)
				io.Copy(c, upstream)
			}(c)
		}
	}()
	return ln.Addr().String(), connections
}

func TestSOCKS5Exit(t *testing.T) {
	origin := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprintf(w, "origin saw %s", r.Host)
	}))
	defer origin.Close()
	addr, connections := socksServer(t, map[string]string{"radio.only-at-exit.example": origin.Listener.Addr().String()}, "alex", "s3cret")
	exit := store.Exit{ID: "uk", Name: "London", Kind: store.ExitSOCKS5, ProxyURL: "socks5://alex:s3cret@" + addr}
	m := &Manager{Lookup: lookup(exit)}
	defer m.Close()
	client, err := m.Client("uk")
	if err != nil {
		t.Fatal(err)
	}
	resp, err := client.Get("http://radio.only-at-exit.example/stream")
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if string(body) != "origin saw radio.only-at-exit.example" || connections.Load() == 0 {
		t.Fatalf("body %q, connections %d", body, connections.Load())
	}

	wrong := store.Exit{ID: "bad", Name: "Bad", Kind: store.ExitSOCKS5, ProxyURL: "socks5://alex:nope@" + addr}
	m2 := &Manager{Lookup: lookup(wrong)}
	defer m2.Close()
	c2, _ := m2.Client("bad")
	if _, err := c2.Get("http://radio.only-at-exit.example/stream"); err == nil {
		t.Fatal("wrong password accepted")
	}
}

func TestHTTPProxyExit(t *testing.T) {
	var proxied atomic.Int32
	origin := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprint(w, "from origin")
	}))
	defer origin.Close()
	// A forward proxy, like Gluetun's HTTP proxy in front of an OpenVPN tunnel.
	proxyServer := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !r.URL.IsAbs() {
			http.Error(w, "not a proxy request", http.StatusBadRequest)
			return
		}
		proxied.Add(1)
		resp, err := http.Get(r.URL.String())
		if err != nil {
			http.Error(w, err.Error(), http.StatusBadGateway)
			return
		}
		defer resp.Body.Close()
		w.Header().Set("Via", "gluetun")
		io.Copy(w, resp.Body)
	}))
	defer proxyServer.Close()
	exit := store.Exit{ID: "de", Name: "Frankfurt (OpenVPN)", Kind: store.ExitHTTP, ProxyURL: proxyServer.URL}
	m := &Manager{Lookup: lookup(exit)}
	defer m.Close()
	client, err := m.Client("de")
	if err != nil {
		t.Fatal(err)
	}
	resp, err := client.Get(origin.URL + "/radio")
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if string(body) != "from origin" || resp.Header.Get("Via") != "gluetun" || proxied.Load() != 1 {
		t.Fatalf("body %q via %q proxied %d", body, resp.Header.Get("Via"), proxied.Load())
	}

	// Editing an exit restarts it with the new settings.
	exit.ProxyURL = "http://127.0.0.1:1"
	m.Lookup = lookup(exit)
	changed, err := m.Client("de")
	if err != nil || changed == client {
		t.Fatalf("restart after edit: %v", err)
	}
	if _, err := changed.Get(origin.URL); err == nil {
		t.Fatal("the edited (dead) proxy was not used")
	}
}
