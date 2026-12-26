package egress

import (
	"bufio"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"strconv"
	"strings"
)

// WireGuardConfig is a wg-quick style config, as VPN providers hand them out:
//
//	[Interface]
//	PrivateKey = …
//	Address = 10.64.12.34/32, fc00:bbbb::1/128
//	DNS = 10.64.0.1
//	[Peer]
//	PublicKey = …
//	Endpoint = us-nyc-wg-301.example.net:51820
//	AllowedIPs = 0.0.0.0/0, ::/0
type WireGuardConfig struct {
	PrivateKey string // hex
	Addresses  []netip.Prefix
	DNS        []netip.Addr
	MTU        int
	Peers      []WireGuardPeer
}

type WireGuardPeer struct {
	PublicKey    string // hex
	PresharedKey string // hex, optional
	Endpoint     string // host:port
	AllowedIPs   []netip.Prefix
	Keepalive    int
}

// ParseWireGuard reads a wg-quick config. Keys are checked and converted to hex for the UAPI.
func ParseWireGuard(text string) (WireGuardConfig, error) {
	var cfg WireGuardConfig
	var peer *WireGuardPeer
	section := ""
	scanner := bufio.NewScanner(strings.NewReader(text))
	line := 0
	for scanner.Scan() {
		line++
		raw := scanner.Text()
		if i := strings.IndexAny(raw, "#;"); i >= 0 {
			raw = raw[:i]
		}
		raw = strings.TrimSpace(raw)
		if raw == "" {
			continue
		}
		if strings.HasPrefix(raw, "[") && strings.HasSuffix(raw, "]") {
			section = strings.ToLower(strings.TrimSpace(raw[1 : len(raw)-1]))
			if section == "peer" {
				cfg.Peers = append(cfg.Peers, WireGuardPeer{})
				peer = &cfg.Peers[len(cfg.Peers)-1]
			}
			continue
		}
		key, value, ok := strings.Cut(raw, "=")
		if !ok {
			return cfg, fmt.Errorf("line %d: expected key = value", line)
		}
		key = strings.ToLower(strings.TrimSpace(key))
		value = strings.TrimSpace(value)
		var err error
		switch section {
		case "interface":
			switch key {
			case "privatekey":
				cfg.PrivateKey, err = keyHex(value)
			case "address":
				for _, part := range list(value) {
					p, perr := parsePrefix(part)
					if perr != nil {
						err = perr
						break
					}
					cfg.Addresses = append(cfg.Addresses, p)
				}
			case "dns":
				for _, part := range list(value) {
					// Search domains can sit in the DNS line; only addresses matter here.
					if a, perr := netip.ParseAddr(part); perr == nil {
						cfg.DNS = append(cfg.DNS, a)
					}
				}
			case "mtu":
				cfg.MTU, err = strconv.Atoi(value)
			}
		case "peer":
			switch key {
			case "publickey":
				peer.PublicKey, err = keyHex(value)
			case "presharedkey":
				peer.PresharedKey, err = keyHex(value)
			case "endpoint":
				if _, _, perr := net.SplitHostPort(value); perr != nil {
					err = fmt.Errorf("endpoint %q: %w", value, perr)
				}
				peer.Endpoint = value
			case "allowedips":
				for _, part := range list(value) {
					p, perr := netip.ParsePrefix(part)
					if perr != nil {
						err = perr
						break
					}
					peer.AllowedIPs = append(peer.AllowedIPs, p)
				}
			case "persistentkeepalive":
				if value != "off" {
					peer.Keepalive, err = strconv.Atoi(value)
				}
			}
		}
		if err != nil {
			return cfg, fmt.Errorf("line %d (%s): %w", line, key, err)
		}
	}
	switch {
	case cfg.PrivateKey == "":
		return cfg, errors.New("the [Interface] has no PrivateKey")
	case len(cfg.Addresses) == 0:
		return cfg, errors.New("the [Interface] has no Address")
	case len(cfg.Peers) == 0:
		return cfg, errors.New("there is no [Peer]")
	}
	for i, p := range cfg.Peers {
		if p.PublicKey == "" || p.Endpoint == "" {
			return cfg, fmt.Errorf("peer %d needs a PublicKey and an Endpoint", i+1)
		}
		if len(p.AllowedIPs) == 0 {
			cfg.Peers[i].AllowedIPs = []netip.Prefix{netip.MustParsePrefix("0.0.0.0/0"), netip.MustParsePrefix("::/0")}
		}
	}
	if cfg.MTU == 0 {
		cfg.MTU = 1420
	}
	return cfg, nil
}

// Endpoint is the first peer's server, for display ("us-nyc-wg-301.example.net:51820").
func (c WireGuardConfig) Endpoint() string {
	if len(c.Peers) == 0 {
		return ""
	}
	return c.Peers[0].Endpoint
}

// uapi is the config in wireguard-go's IPC format; endpoints are resolved to addresses here.
func (c WireGuardConfig) uapi(resolve func(host string) (netip.Addr, error)) (string, error) {
	var b strings.Builder
	fmt.Fprintf(&b, "private_key=%s\n", c.PrivateKey)
	for _, p := range c.Peers {
		host, port, _ := net.SplitHostPort(p.Endpoint)
		addr, err := netip.ParseAddr(host)
		if err != nil {
			if addr, err = resolve(host); err != nil {
				return "", fmt.Errorf("looking up %s: %w", host, err)
			}
		}
		fmt.Fprintf(&b, "public_key=%s\n", p.PublicKey)
		if p.PresharedKey != "" {
			fmt.Fprintf(&b, "preshared_key=%s\n", p.PresharedKey)
		}
		fmt.Fprintf(&b, "endpoint=%s\n", net.JoinHostPort(addr.String(), port))
		if p.Keepalive > 0 {
			fmt.Fprintf(&b, "persistent_keepalive_interval=%d\n", p.Keepalive)
		}
		for _, ip := range p.AllowedIPs {
			fmt.Fprintf(&b, "allowed_ip=%s\n", ip)
		}
	}
	return b.String(), nil
}

func keyHex(b64 string) (string, error) {
	raw, err := base64.StdEncoding.DecodeString(b64)
	if err != nil || len(raw) != 32 {
		return "", errors.New("not a WireGuard key (32 bytes, base64)")
	}
	return hex.EncodeToString(raw), nil
}

func list(value string) []string {
	var out []string
	for _, part := range strings.Split(value, ",") {
		if part = strings.TrimSpace(part); part != "" {
			out = append(out, part)
		}
	}
	return out
}

// parsePrefix accepts "10.0.0.2/32" and a bare "10.0.0.2".
func parsePrefix(s string) (netip.Prefix, error) {
	if strings.Contains(s, "/") {
		return netip.ParsePrefix(s)
	}
	a, err := netip.ParseAddr(s)
	if err != nil {
		return netip.Prefix{}, err
	}
	return netip.PrefixFrom(a, a.BitLen()), nil
}
