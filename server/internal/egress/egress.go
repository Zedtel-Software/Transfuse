// Package egress runs the server's VPN exits: streams routed through an exit are fetched over
// a WireGuard tunnel (wireguard-go on a userspace network stack, so no root, kernel module or
// extra container is needed) or through a SOCKS5 / HTTP proxy. Each exit has its own HTTP
// client, so different streams can leave through different countries at the same time.
package egress

import (
	"bufio"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"strings"
	"sync"
	"time"

	"golang.org/x/net/proxy"
	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun/netstack"

	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

// ErrUnknownExit is returned for an exit id that doesn't exist.
var ErrUnknownExit = errors.New("unknown VPN exit")

// Manager starts exits on first use and keeps them running.
type Manager struct {
	// Lookup returns an exit's settings (the store).
	Lookup func(id string) (store.Exit, error)
	Log    *slog.Logger
	// CheckURL answers with "ip=…" and "loc=…" lines (Cloudflare's trace format).
	CheckURL string

	mu      sync.Mutex
	running map[string]*running
}

type running struct {
	fingerprint string
	client      *http.Client
	close       func()
}

// Validate checks an exit's settings before they are saved.
func Validate(x store.Exit) error {
	if strings.TrimSpace(x.Name) == "" {
		return errors.New("give the exit a name")
	}
	switch x.Kind {
	case store.ExitWireGuard:
		_, err := ParseWireGuard(x.WireGuard)
		return err
	case store.ExitSOCKS5, store.ExitHTTP:
		_, err := proxyURL(x)
		return err
	default:
		return fmt.Errorf("unknown kind %q (wireguard, socks5 or http)", x.Kind)
	}
}

// Summary describes an exit without its secrets, for the apps.
type Summary struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Country  string `json:"country,omitempty"`
	Kind     string `json:"kind"`
	Endpoint string `json:"endpoint,omitempty"` // the VPN server or proxy host:port
}

func Summarize(x store.Exit) Summary {
	s := Summary{ID: x.ID, Name: x.Name, Country: x.Country, Kind: x.Kind}
	switch x.Kind {
	case store.ExitWireGuard:
		if cfg, err := ParseWireGuard(x.WireGuard); err == nil {
			s.Endpoint = cfg.Endpoint()
		}
	default:
		if u, err := proxyURL(x); err == nil {
			s.Endpoint = u.Host
		}
	}
	return s
}

// Client returns the HTTP client for an exit, starting the tunnel if needed. Clients have no
// overall timeout (streams run for hours); headers must arrive within 20 s.
func (m *Manager) Client(id string) (*http.Client, error) {
	x, err := m.Lookup(id)
	if err != nil {
		return nil, ErrUnknownExit
	}
	print := fingerprint(x)
	m.mu.Lock()
	defer m.mu.Unlock()
	if r, ok := m.running[id]; ok {
		if r.fingerprint == print {
			return r.client, nil
		}
		r.close() // settings changed
		delete(m.running, id)
	}
	r, err := m.start(x)
	if err != nil {
		return nil, fmt.Errorf("%s: %w", x.Name, err)
	}
	r.fingerprint = print
	if m.running == nil {
		m.running = map[string]*running{}
	}
	m.running[id] = r
	return r.client, nil
}

// Forget stops an exit (after it is edited or deleted).
func (m *Manager) Forget(id string) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if r, ok := m.running[id]; ok {
		r.close()
		delete(m.running, id)
	}
}

// Close stops every exit.
func (m *Manager) Close() {
	m.mu.Lock()
	defer m.mu.Unlock()
	for id, r := range m.running {
		r.close()
		delete(m.running, id)
	}
}

// Location is where traffic through an exit appears to come from.
type Location struct {
	IP        string `json:"ip"`
	Country   string `json:"country"`
	LatencyMS int64  `json:"latencyMs"`
}

// Check fetches the trace page through the exit: the public address and country the stream
// services will see.
func (m *Manager) Check(ctx context.Context, id string) (Location, error) {
	client, err := m.Client(id)
	if err != nil {
		return Location{}, err
	}
	target := m.CheckURL
	if target == "" {
		target = "https://www.cloudflare.com/cdn-cgi/trace"
	}
	ctx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, target, nil)
	if err != nil {
		return Location{}, err
	}
	began := time.Now()
	resp, err := client.Do(req)
	if err != nil {
		return Location{}, err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return Location{}, fmt.Errorf("the check answered %s", resp.Status)
	}
	loc := Location{LatencyMS: time.Since(began).Milliseconds()}
	scanner := bufio.NewScanner(resp.Body)
	for scanner.Scan() {
		key, value, _ := strings.Cut(scanner.Text(), "=")
		switch key {
		case "ip":
			loc.IP = value
		case "loc":
			loc.Country = value
		}
	}
	if loc.IP == "" {
		return loc, errors.New("the check didn't report an address")
	}
	return loc, nil
}

func (m *Manager) start(x store.Exit) (*running, error) {
	transport := &http.Transport{
		ForceAttemptHTTP2:     true,
		MaxIdleConnsPerHost:   8,
		IdleConnTimeout:       90 * time.Second,
		TLSHandshakeTimeout:   15 * time.Second,
		ResponseHeaderTimeout: 20 * time.Second,
		ExpectContinueTimeout: time.Second,
	}
	closeFn := func() { transport.CloseIdleConnections() }
	switch x.Kind {
	case store.ExitWireGuard:
		cfg, err := ParseWireGuard(x.WireGuard)
		if err != nil {
			return nil, err
		}
		dial, stop, err := m.startWireGuard(x, cfg)
		if err != nil {
			return nil, err
		}
		transport.DialContext = dial
		closeFn = func() {
			transport.CloseIdleConnections()
			stop()
		}
	case store.ExitHTTP:
		u, err := proxyURL(x)
		if err != nil {
			return nil, err
		}
		// The proxy resolves names, so lookups happen at the exit too.
		transport.Proxy = http.ProxyURL(u)
		transport.DialContext = (&net.Dialer{Timeout: 15 * time.Second, KeepAlive: 30 * time.Second}).DialContext
	case store.ExitSOCKS5:
		u, err := proxyURL(x)
		if err != nil {
			return nil, err
		}
		var auth *proxy.Auth
		if u.User != nil {
			password, _ := u.User.Password()
			auth = &proxy.Auth{User: u.User.Username(), Password: password}
		}
		// Host names are sent to the proxy (SOCKS5 domain addressing), so it resolves them.
		dialer, err := proxy.SOCKS5("tcp", u.Host, auth, &net.Dialer{Timeout: 15 * time.Second, KeepAlive: 30 * time.Second})
		if err != nil {
			return nil, err
		}
		contextDialer, ok := dialer.(proxy.ContextDialer)
		if !ok {
			return nil, errors.New("SOCKS5 dialer without context support")
		}
		transport.DialContext = contextDialer.DialContext
	default:
		return nil, fmt.Errorf("unknown kind %q", x.Kind)
	}
	return &running{client: &http.Client{Transport: transport}, close: closeFn}, nil
}

// startWireGuard brings up a userspace tunnel; its network stack resolves names through the
// config's DNS servers inside the tunnel, so services geolocate the exit, not the server.
func (m *Manager) startWireGuard(x store.Exit, cfg WireGuardConfig) (func(context.Context, string, string) (net.Conn, error), func(), error) {
	addrs := make([]netip.Addr, 0, len(cfg.Addresses))
	for _, p := range cfg.Addresses {
		addrs = append(addrs, p.Addr())
	}
	dns := cfg.DNS
	if len(dns) == 0 {
		dns = []netip.Addr{netip.MustParseAddr("1.1.1.1")}
	}
	tunDev, tnet, err := netstack.CreateNetTUN(addrs, dns, cfg.MTU)
	if err != nil {
		return nil, nil, err
	}
	level := device.LogLevelSilent
	if m.Log != nil && m.Log.Enabled(context.Background(), slog.LevelDebug) {
		level = device.LogLevelVerbose
	}
	dev := device.NewDevice(tunDev, conn.NewDefaultBind(), device.NewLogger(level, "wireguard "+x.Name+": "))
	uapi, err := cfg.uapi(func(host string) (netip.Addr, error) {
		ips, err := net.DefaultResolver.LookupNetIP(context.Background(), "ip", host)
		if err != nil || len(ips) == 0 {
			return netip.Addr{}, fmt.Errorf("no address for %s", host)
		}
		for _, ip := range ips { // prefer IPv4: home networks often lack IPv6
			if ip.Unmap().Is4() {
				return ip.Unmap(), nil
			}
		}
		return ips[0], nil
	})
	if err != nil {
		dev.Close()
		return nil, nil, err
	}
	if err := dev.IpcSet(uapi); err != nil {
		dev.Close()
		return nil, nil, fmt.Errorf("WireGuard settings: %w", err)
	}
	if err := dev.Up(); err != nil {
		dev.Close()
		return nil, nil, err
	}
	if m.Log != nil {
		m.Log.Info("VPN exit up", "exit", x.Name, "kind", "wireguard", "endpoint", cfg.Endpoint())
	}
	return tnet.DialContext, dev.Close, nil
}

func proxyURL(x store.Exit) (*url.URL, error) {
	u, err := url.Parse(strings.TrimSpace(x.ProxyURL))
	if err != nil {
		return nil, fmt.Errorf("proxy address: %w", err)
	}
	want := map[string]string{store.ExitSOCKS5: "socks5", store.ExitHTTP: "http"}[x.Kind]
	if u.Scheme == "socks5h" {
		u.Scheme = "socks5"
	}
	if u.Scheme != want && !(x.Kind == store.ExitHTTP && u.Scheme == "https") {
		return nil, fmt.Errorf("the proxy address should start with %s://", want)
	}
	if u.Hostname() == "" || u.Port() == "" {
		return nil, errors.New("the proxy address needs a host and a port")
	}
	return u, nil
}

func fingerprint(x store.Exit) string {
	sum := sha256.Sum256([]byte(x.Kind + "\x00" + x.WireGuard + "\x00" + x.ProxyURL))
	return hex.EncodeToString(sum[:])
}
