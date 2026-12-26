// Package discovery advertises the server on the local network with Bonjour (multicast DNS,
// RFC 6762, and DNS service discovery, RFC 6763), so the apps find it without an address.
// It is a small responder for one service: it answers questions about the service, its
// host name and addresses, announces itself at start, and says goodbye when it stops.
package discovery

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"strings"
	"sync"
	"time"
	"unicode/utf8"

	"golang.org/x/net/dns/dnsmessage"
	"golang.org/x/net/ipv4"
)

// ServiceType is the Bonjour type the apps browse for.
const ServiceType = "_transfuse._tcp"

const (
	mdnsPort   = 5353
	cacheFlush = 0x8000 // top bit of the class: "this record replaces what you have" (§10.2)
	unicastQU  = 0x8000 // top bit of a question's class: the querier wants a unicast reply (§5.4)

	// RFC 6762 §10: records naming a host live 120 s, the rest 75 minutes.
	hostTTL    = 120
	serviceTTL = 4500
	// Legacy (one-shot) queriers get short-lived records (§6.7).
	legacyTTL = 10
)

var group = net.IPv4(224, 0, 0, 251)

// Service is what to advertise.
type Service struct {
	// Instance is the name people see ("Living Room DVR").
	Instance string
	// Host is the host label to use under .local; it defaults to "transfuse-<hostname>",
	// so it never clashes with the machine's own mDNS name.
	Host string
	Port int
	// TXT holds key=value strings (version, whether a password is needed, …).
	TXT []string
	Log *slog.Logger

	// ListenPort is 5353 except in tests.
	ListenPort int
}

// Responder answers mDNS questions about one service until closed.
type Responder struct {
	svc      Service
	conn     net.PacketConn
	pc       *ipv4.PacketConn
	instance dnsmessage.Name
	service  dnsmessage.Name
	host     dnsmessage.Name
	enum     dnsmessage.Name

	mu     sync.Mutex
	joined map[int]bool // interface index → joined the group there
	cancel context.CancelFunc
	done   chan struct{}
}

// Start opens the mDNS socket, joins the group on every multicast interface and announces.
func Start(svc Service) (*Responder, error) {
	if svc.Log == nil {
		svc.Log = slog.Default()
	}
	if svc.ListenPort == 0 {
		svc.ListenPort = mdnsPort
	}
	if svc.Host == "" {
		svc.Host = "transfuse-" + hostLabel()
	}
	r := &Responder{svc: svc, joined: map[int]bool{}, done: make(chan struct{})}
	var err error
	if r.service, err = dnsmessage.NewName(ServiceType + ".local."); err != nil {
		return nil, err
	}
	if r.instance, err = dnsmessage.NewName(instanceLabel(svc.Instance) + "." + ServiceType + ".local."); err != nil {
		return nil, err
	}
	if r.host, err = dnsmessage.NewName(svc.Host + ".local."); err != nil {
		return nil, err
	}
	r.enum = dnsmessage.MustNewName("_services._dns-sd._udp.local.")

	lc := net.ListenConfig{Control: reuseAddress} // share 5353 with Avahi or mDNSResponder
	r.conn, err = lc.ListenPacket(context.Background(), "udp4", fmt.Sprintf("0.0.0.0:%d", svc.ListenPort))
	if err != nil {
		return nil, fmt.Errorf("bonjour: %w", err)
	}
	r.pc = ipv4.NewPacketConn(r.conn)
	_ = r.pc.SetControlMessage(ipv4.FlagInterface|ipv4.FlagDst, true)
	_ = r.pc.SetMulticastTTL(255)
	_ = r.pc.SetMulticastLoopback(true)

	ctx, cancel := context.WithCancel(context.Background())
	r.cancel = cancel
	r.joinNew()
	go r.serve()
	go r.watchInterfaces(ctx)
	return r, nil
}

// Close says goodbye (TTL 0) so browsers drop the server at once, then stops.
func (r *Responder) Close() {
	r.cancel()
	r.mu.Lock()
	joined := make([]int, 0, len(r.joined))
	for i := range r.joined {
		joined = append(joined, i)
	}
	r.mu.Unlock()
	for _, index := range joined {
		if iface, err := net.InterfaceByIndex(index); err == nil {
			r.announce(iface, true)
		}
	}
	r.conn.Close()
	<-r.done
}

// watchInterfaces joins interfaces that appear later (Wi-Fi coming up, DHCP) and announces there.
func (r *Responder) watchInterfaces(ctx context.Context) {
	tick := time.NewTicker(time.Minute)
	defer tick.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-tick.C:
			r.joinNew()
		}
	}
}

func (r *Responder) joinNew() {
	ifaces, _ := net.Interfaces()
	for i := range ifaces {
		iface := ifaces[i]
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagMulticast == 0 || iface.Flags&net.FlagLoopback != 0 || len(ipv4s(&iface)) == 0 {
			continue
		}
		r.mu.Lock()
		seen := r.joined[iface.Index]
		r.mu.Unlock()
		if seen {
			continue
		}
		if err := r.pc.JoinGroup(&iface, &net.UDPAddr{IP: group}); err != nil {
			r.svc.Log.Debug("bonjour: can't join the mDNS group", "interface", iface.Name, "err", err.Error())
			continue
		}
		r.mu.Lock()
		r.joined[iface.Index] = true
		r.mu.Unlock()
		r.svc.Log.Info("advertising on the local network (Bonjour)", "interface", iface.Name, "name", r.svc.Instance, "type", ServiceType)
		go func() {
			// §8.3: announce at least twice, a second apart.
			r.announce(&iface, false)
			time.Sleep(time.Second)
			r.announce(&iface, false)
		}()
	}
}

func (r *Responder) serve() {
	defer close(r.done)
	buf := make([]byte, 9000)
	for {
		n, cm, src, err := r.pc.ReadFrom(buf)
		if err != nil {
			if errors.Is(err, net.ErrClosed) {
				return
			}
			continue
		}
		from, ok := src.(*net.UDPAddr)
		if !ok {
			continue
		}
		ifIndex := 0
		if cm != nil {
			ifIndex = cm.IfIndex
		}
		r.handle(buf[:n], from, ifIndex)
	}
}

// handle answers a query. Replies go to the group, or straight back to the querier when it
// asked for unicast (QU) or isn't a full mDNS querier (source port ≠ 5353, §6.7).
func (r *Responder) handle(packet []byte, from *net.UDPAddr, ifIndex int) {
	var p dnsmessage.Parser
	h, err := p.Start(packet)
	if err != nil || h.Response || h.OpCode != 0 {
		return
	}
	questions, err := p.AllQuestions()
	if err != nil {
		return
	}
	legacy := from.Port != mdnsPort
	addrs := r.addresses(ifIndex, from.IP)
	var answers, extras []dnsmessage.Resource
	var asked []dnsmessage.Question
	unicast := legacy
	for _, q := range questions {
		a, x := r.answer(q, addrs)
		if len(a) == 0 {
			continue
		}
		asked = append(asked, dnsmessage.Question{Name: q.Name, Type: q.Type, Class: q.Class &^ unicastQU})
		answers = append(answers, a...)
		extras = append(extras, x...)
		if q.Class&unicastQU != 0 {
			unicast = true
		}
	}
	if len(answers) == 0 {
		return
	}
	msg := dnsmessage.Message{
		Header:      dnsmessage.Header{Response: true, Authoritative: true},
		Answers:     answers,
		Additionals: dedupe(extras, answers),
	}
	if legacy {
		// A conventional DNS answer: the query's ID and question, short TTLs, no cache-flush bit.
		msg.Header.ID = h.ID
		msg.Questions = asked
		for _, list := range [][]dnsmessage.Resource{msg.Answers, msg.Additionals} {
			for i := range list {
				list[i].Header.Class &^= cacheFlush
				list[i].Header.TTL = min(list[i].Header.TTL, legacyTTL)
			}
		}
	}
	packed, err := msg.Pack()
	if err != nil {
		return
	}
	dst := &net.UDPAddr{IP: group, Port: mdnsPort}
	if unicast {
		dst = from
	}
	var cm *ipv4.ControlMessage
	if ifIndex != 0 && !unicast {
		cm = &ipv4.ControlMessage{IfIndex: ifIndex}
	}
	if _, err := r.pc.WriteTo(packed, cm, dst); err != nil {
		r.svc.Log.Debug("bonjour: reply failed", "err", err.Error())
	}
}

// answer returns the records answering q, plus the ones a browser needs next (§12, RFC 6763 §12).
func (r *Responder) answer(q dnsmessage.Question, addrs []net.IP) (answers, extras []dnsmessage.Resource) {
	name := q.Name.String()
	is := func(n dnsmessage.Name) bool { return strings.EqualFold(name, n.String()) }
	wants := func(t dnsmessage.Type) bool { return q.Type == t || q.Type == dnsmessage.TypeALL }
	switch {
	case is(r.enum) && wants(dnsmessage.TypePTR):
		answers = append(answers, r.ptr(r.enum, r.service))
	case is(r.service) && wants(dnsmessage.TypePTR):
		answers = append(answers, r.ptr(r.service, r.instance))
		extras = append(extras, r.srv(), r.txt())
		extras = append(extras, r.a(addrs)...)
	case is(r.instance):
		if wants(dnsmessage.TypeSRV) {
			answers = append(answers, r.srv())
		}
		if wants(dnsmessage.TypeTXT) {
			answers = append(answers, r.txt())
		}
		extras = append(extras, r.a(addrs)...)
	case is(r.host) && wants(dnsmessage.TypeA):
		answers = append(answers, r.a(addrs)...)
	}
	return answers, extras
}

// announce sends every record unasked; goodbye sends them with TTL 0 (§10.1).
func (r *Responder) announce(iface *net.Interface, goodbye bool) {
	records := []dnsmessage.Resource{r.ptr(r.service, r.instance), r.srv(), r.txt(), r.ptr(r.enum, r.service)}
	records = append(records, r.a(ipv4s(iface))...)
	if goodbye {
		for i := range records {
			records[i].Header.TTL = 0
		}
	}
	msg := dnsmessage.Message{Header: dnsmessage.Header{Response: true, Authoritative: true}, Answers: records}
	packed, err := msg.Pack()
	if err != nil {
		return
	}
	_, _ = r.pc.WriteTo(packed, &ipv4.ControlMessage{IfIndex: iface.Index}, &net.UDPAddr{IP: group, Port: mdnsPort})
}

func (r *Responder) ptr(name, target dnsmessage.Name) dnsmessage.Resource {
	return dnsmessage.Resource{
		Header: dnsmessage.ResourceHeader{Name: name, Type: dnsmessage.TypePTR, Class: dnsmessage.ClassINET, TTL: serviceTTL},
		Body:   &dnsmessage.PTRResource{PTR: target},
	}
}

func (r *Responder) srv() dnsmessage.Resource {
	return dnsmessage.Resource{
		Header: dnsmessage.ResourceHeader{Name: r.instance, Type: dnsmessage.TypeSRV, Class: dnsmessage.ClassINET | cacheFlush, TTL: hostTTL},
		Body:   &dnsmessage.SRVResource{Target: r.host, Port: uint16(r.svc.Port)},
	}
}

func (r *Responder) txt() dnsmessage.Resource {
	txt := r.svc.TXT
	if len(txt) == 0 {
		txt = []string{""} // a TXT record always has at least one (empty) string
	}
	return dnsmessage.Resource{
		Header: dnsmessage.ResourceHeader{Name: r.instance, Type: dnsmessage.TypeTXT, Class: dnsmessage.ClassINET | cacheFlush, TTL: serviceTTL},
		Body:   &dnsmessage.TXTResource{TXT: txt},
	}
}

func (r *Responder) a(addrs []net.IP) []dnsmessage.Resource {
	var out []dnsmessage.Resource
	for _, ip := range addrs {
		var a [4]byte
		copy(a[:], ip.To4())
		out = append(out, dnsmessage.Resource{
			Header: dnsmessage.ResourceHeader{Name: r.host, Type: dnsmessage.TypeA, Class: dnsmessage.ClassINET | cacheFlush, TTL: hostTTL},
			Body:   &dnsmessage.AResource{A: a},
		})
	}
	return out
}

// addresses are the IPv4 addresses on the interface a query came in on, so a server with
// several networks (Docker bridges, VPNs) answers each with an address reachable from it.
func (r *Responder) addresses(ifIndex int, from net.IP) []net.IP {
	if ifIndex != 0 {
		if iface, err := net.InterfaceByIndex(ifIndex); err == nil {
			if ips := ipv4s(iface); len(ips) > 0 {
				return ips
			}
		}
	}
	// No interface info: the address on the querier's subnet, else all of them.
	ifaces, _ := net.Interfaces()
	var all []net.IP
	for i := range ifaces {
		addrs, _ := ifaces[i].Addrs()
		for _, a := range addrs {
			if n, ok := a.(*net.IPNet); ok && n.IP.To4() != nil {
				if from != nil && n.Contains(from) {
					return []net.IP{n.IP.To4()}
				}
				if ifaces[i].Flags&net.FlagLoopback == 0 {
					all = append(all, n.IP.To4())
				}
			}
		}
	}
	return all
}

func ipv4s(iface *net.Interface) []net.IP {
	addrs, _ := iface.Addrs()
	var out []net.IP
	for _, a := range addrs {
		if n, ok := a.(*net.IPNet); ok && n.IP.To4() != nil {
			out = append(out, n.IP.To4())
		}
	}
	return out
}

func dedupe(extras, answers []dnsmessage.Resource) []dnsmessage.Resource {
	seen := map[string]bool{}
	key := func(r dnsmessage.Resource) string {
		return r.Header.Name.String() + "/" + r.Header.Type.String() + "/" + r.Body.GoString()
	}
	for _, a := range answers {
		seen[key(a)] = true
	}
	var out []dnsmessage.Resource
	for _, x := range extras {
		if k := key(x); !seen[k] {
			seen[k] = true
			out = append(out, x)
		}
	}
	return out
}

// instanceLabel fits a display name into one DNS label: dots become spaces (they'd split
// the label), and it's cut to 63 bytes on a character boundary.
func instanceLabel(name string) string {
	name = strings.TrimSpace(strings.ReplaceAll(name, ".", " "))
	if name == "" {
		name = "Transfuse Server"
	}
	for len(name) > 63 {
		_, size := utf8.DecodeLastRuneInString(name)
		name = name[:len(name)-size]
	}
	return name
}

// hostLabel is the machine's name as a DNS label (letters, digits, hyphens).
func hostLabel() string {
	h, _ := hostname()
	h = strings.ToLower(strings.Split(h, ".")[0])
	var b strings.Builder
	for _, c := range h {
		switch {
		case c >= 'a' && c <= 'z', c >= '0' && c <= '9':
			b.WriteRune(c)
		case b.Len() > 0 && !strings.HasSuffix(b.String(), "-"):
			b.WriteByte('-')
		}
	}
	label := strings.Trim(b.String(), "-")
	if label == "" {
		label = "server"
	}
	if len(label) > 50 {
		label = label[:50]
	}
	return label
}
