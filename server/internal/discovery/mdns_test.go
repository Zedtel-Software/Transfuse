package discovery

import (
	"io"
	"log/slog"
	"net"
	"strings"
	"testing"
	"time"

	"golang.org/x/net/dns/dnsmessage"
)

// query sends one mDNS question from an ordinary socket (a "legacy" querier) and returns
// the reply.
func query(t *testing.T, to *net.UDPAddr, name string, qtype dnsmessage.Type) (dnsmessage.Message, bool) {
	t.Helper()
	conn, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4zero})
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	q := dnsmessage.Message{Header: dnsmessage.Header{ID: 0x4242}, Questions: []dnsmessage.Question{
		{Name: dnsmessage.MustNewName(name), Type: qtype, Class: dnsmessage.ClassINET},
	}}
	packed, _ := q.Pack()
	if _, err := conn.WriteToUDP(packed, to); err != nil {
		t.Skipf("can't send to %v: %v", to, err)
	}
	_ = conn.SetReadDeadline(time.Now().Add(2 * time.Second))
	buf := make([]byte, 9000)
	n, _, err := conn.ReadFromUDP(buf)
	if err != nil {
		return dnsmessage.Message{}, false
	}
	var m dnsmessage.Message
	if err := m.Unpack(buf[:n]); err != nil {
		t.Fatal(err)
	}
	return m, true
}

func start(t *testing.T, port int) *Responder {
	t.Helper()
	r, err := Start(Service{Instance: "Living Room DVR v1.2", Host: "transfuse-test", Port: 8000, ListenPort: port,
		TXT: []string{"txtvers=1", "version=0.1.0", "auth=password"}, Log: slog.New(slog.NewTextHandler(io.Discard, nil))})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(r.Close)
	return r
}

func TestLegacyQueryGetsServiceRecords(t *testing.T) {
	// A spare port, so the test doesn't need 5353 to itself.
	l, _ := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	port := l.LocalAddr().(*net.UDPAddr).Port
	l.Close()
	start(t, port)
	to := &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: port}

	m, ok := query(t, to, "_transfuse._tcp.local.", dnsmessage.TypePTR)
	if !ok {
		t.Fatal("no reply")
	}
	if m.Header.ID != 0x4242 || !m.Header.Response || len(m.Questions) != 1 {
		t.Fatalf("legacy replies echo the ID and question: %+v", m.Header)
	}
	var instance string
	var port16 uint16
	var txt []string
	var addrs []string
	for _, rr := range append(m.Answers, m.Additionals...) {
		if rr.Header.TTL > 10 || rr.Header.Class&cacheFlush != 0 {
			t.Errorf("legacy record %v: ttl %d class %#x", rr.Header.Name, rr.Header.TTL, rr.Header.Class)
		}
		switch b := rr.Body.(type) {
		case *dnsmessage.PTRResource:
			instance = b.PTR.String()
		case *dnsmessage.SRVResource:
			port16 = b.Port
			if b.Target.String() != "transfuse-test.local." {
				t.Errorf("srv target = %v", b.Target)
			}
		case *dnsmessage.TXTResource:
			txt = b.TXT
		case *dnsmessage.AResource:
			addrs = append(addrs, net.IP(b.A[:]).String())
		}
	}
	// Dots in the display name would split the label.
	if instance != "Living Room DVR v1 2._transfuse._tcp.local." {
		t.Errorf("instance = %q", instance)
	}
	if port16 != 8000 || strings.Join(txt, ",") != "txtvers=1,version=0.1.0,auth=password" {
		t.Errorf("srv port %d, txt %v", port16, txt)
	}
	if len(addrs) == 0 {
		t.Error("no address for the host")
	}

	// The host's address, asked directly (case-insensitively).
	m, ok = query(t, to, "TRANSFUSE-TEST.local.", dnsmessage.TypeA)
	if !ok || len(m.Answers) == 0 {
		t.Fatal("no A answer")
	}
	// Service enumeration lists our type.
	m, ok = query(t, to, "_services._dns-sd._udp.local.", dnsmessage.TypePTR)
	if !ok || m.Answers[0].Body.(*dnsmessage.PTRResource).PTR.String() != "_transfuse._tcp.local." {
		t.Fatalf("enumeration = %+v", m.Answers)
	}
	// Other names get no reply at all (other responders may own them).
	if _, ok := query(t, to, "_airplay._tcp.local.", dnsmessage.TypePTR); ok {
		t.Error("answered a question about another service")
	}
}

// TestMulticast asks on the real mDNS group, as a resolver on the network would.
func TestMulticast(t *testing.T) {
	start(t, mdnsPort)
	m, ok := query(t, &net.UDPAddr{IP: group, Port: mdnsPort}, "_transfuse._tcp.local.", dnsmessage.TypePTR)
	if !ok {
		t.Skip("no multicast route here")
	}
	if len(m.Answers) == 0 {
		t.Fatal("empty answer")
	}
}

func TestNames(t *testing.T) {
	if got := instanceLabel(strings.Repeat("é", 40)); len(got) > 63 || !strings.HasPrefix(got, "é") || strings.ContainsRune(got, '�') {
		t.Errorf("long name = %q (%d bytes)", got, len(got))
	}
	hostname = func() (string, error) { return "My_NAS.home.arpa", nil }
	if got := hostLabel(); got != "my-nas" {
		t.Errorf("host label = %q", got)
	}
}
