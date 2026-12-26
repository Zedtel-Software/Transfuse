package relay

import (
	"bytes"
	"context"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"
)

func TestRewrite(t *testing.T) {
	base, _ := url.Parse("https://cdn.example.com/live/ch5/master.m3u8?sig=abc")
	in := "#EXTM3U\r\n" +
		"#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"aud\",NAME=\"English\",URI=\"audio/en.m3u8\"\n" +
		"#EXT-X-STREAM-INF:BANDWIDTH=2000000,AUDIO=\"aud\"\n" +
		"720p/index.m3u8\n" +
		"#EXT-X-KEY:METHOD=AES-128,URI=\"https://keys.example.com/k1\",IV=0x1\n" +
		"#EXT-X-MAP:URI=\"init.mp4\"\n" +
		"#EXT-X-KEY:METHOD=SAMPLE-AES,URI=\"skd://fairplay-key\"\n" +
		"#EXTINF:6.0,\n" +
		"/abs/seg1.ts\n" +
		"\n" +
		"#EXTINF:6.0,\n" +
		"http://other.example.net/seg2.ts\n" +
		"#EXT-X-ENDLIST\n"
	link := func(u string) string { return "/relay?url=" + url.QueryEscape(u) }
	out := string(Rewrite([]byte(in), base, link))
	for _, want := range []string{
		`URI="/relay?url=` + url.QueryEscape("https://cdn.example.com/live/ch5/audio/en.m3u8") + `"`,
		"/relay?url=" + url.QueryEscape("https://cdn.example.com/live/ch5/720p/index.m3u8") + "\n",
		`URI="/relay?url=` + url.QueryEscape("https://keys.example.com/k1") + `",IV=0x1`,
		`#EXT-X-MAP:URI="/relay?url=` + url.QueryEscape("https://cdn.example.com/live/ch5/init.mp4") + `"`,
		`URI="skd://fairplay-key"`, // FairPlay keys aren't URLs to fetch
		"/relay?url=" + url.QueryEscape("https://cdn.example.com/abs/seg1.ts") + "\n",
		"/relay?url=" + url.QueryEscape("http://other.example.net/seg2.ts") + "\n",
		"#EXT-X-ENDLIST\n",
	} {
		if !strings.Contains(out, want) {
			t.Errorf("missing %q in\n%s", want, out)
		}
	}
	if strings.Contains(out, "\r") {
		t.Error("CRLF kept")
	}
}

func TestCheckURL(t *testing.T) {
	for raw, ok := range map[string]bool{
		"https://stream.example.com/live.m3u8": true,
		"http://203.0.113.9:8000/radio":        true,
		"ftp://example.com/x":                  false,
		"http://localhost:8000/api/v1/status":  false,
		"http://127.0.0.1:8000/":               false,
		"http://192.168.1.10/admin":            false,
		"http://[::1]/":                        false,
		"http://169.254.169.254/latest":        false,
		"not a url":                            false,
	} {
		if _, err := CheckURL(raw); (err == nil) != ok {
			t.Errorf("%s: %v", raw, err)
		}
	}
}

// through sends every request to the test server whatever host the URL names, so URLs can
// look public (CheckURL refuses 127.0.0.1) — like an exit reaching the internet.
func through(server *httptest.Server) func(string) (*http.Client, error) {
	addr := server.Listener.Addr().String()
	return func(exit string) (*http.Client, error) {
		if exit != "us" {
			return nil, fmt.Errorf("unknown exit %q", exit)
		}
		var d net.Dialer
		return &http.Client{Transport: &http.Transport{DialContext: func(ctx context.Context, network, _ string) (net.Conn, error) {
			return d.DialContext(ctx, network, addr)
		}}}, nil
	}
}

func TestServe(t *testing.T) {
	media := []byte(strings.Repeat("0123456789", 1000))
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("User-Agent") != "Transfuse/1.0" {
			t.Errorf("user agent %q", r.Header.Get("User-Agent"))
		}
		switch r.URL.Path {
		case "/live/master.m3u8":
			w.Header().Set("Content-Type", "application/x-mpegURL")
			fmt.Fprint(w, "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nlow/index.m3u8\n")
		case "/plain-text-playlist":
			w.Header().Set("Content-Type", "text/plain")
			fmt.Fprint(w, "#EXTM3U\n#EXTINF:6,\nseg.ts\n")
		case "/episode.mp3":
			http.ServeContent(w, r, "episode.mp3", time.Time{}, bytes.NewReader(media))
		case "/radio":
			if r.Header.Get("Icy-MetaData") != "1" {
				t.Error("Icy-MetaData not forwarded")
			}
			w.Header().Set("Content-Type", "audio/mpeg")
			w.Header().Set("Icy-Metaint", "16000")
			w.Header().Set("Icy-Name", "Harbour FM")
			w.Header().Set("Set-Cookie", "tracking=1")
			fmt.Fprint(w, "ID3radio-bytes")
		default:
			http.NotFound(w, r)
		}
	}))
	defer upstream.Close()

	r := &Relay{Client: through(upstream)}
	front := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
		q := req.URL.Query()
		exit := q.Get("exit")
		r.Serve(w, req, exit, q.Get("url"), func(u string) string {
			return "/relay?" + url.Values{"exit": {exit}, "url": {u}}.Encode()
		})
	}))
	defer front.Close()
	get := func(exit, upstreamURL string, headers ...string) (*http.Response, string) {
		req, _ := http.NewRequest(http.MethodGet, front.URL+"/relay?"+url.Values{"exit": {exit}, "url": {upstreamURL}}.Encode(), nil)
		for i := 0; i+1 < len(headers); i += 2 {
			req.Header.Set(headers[i], headers[i+1])
		}
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		body, _ := io.ReadAll(resp.Body)
		resp.Body.Close()
		return resp, string(body)
	}

	resp, body := get("us", "http://tv.example.com/live/master.m3u8")
	if resp.Header.Get("Content-Type") != "application/vnd.apple.mpegurl" ||
		!strings.Contains(body, "/relay?exit=us&url="+url.QueryEscape("http://tv.example.com/live/low/index.m3u8")) {
		t.Fatalf("playlist: %s %s", resp.Header.Get("Content-Type"), body)
	}

	_, body = get("us", "http://tv.example.com/plain-text-playlist")
	if !strings.Contains(body, url.QueryEscape("http://tv.example.com/seg.ts")) {
		t.Fatalf("playlists are recognised by content too: %s", body)
	}

	resp, body = get("us", "http://cdn.example.com/episode.mp3", "Range", "bytes=10-19")
	if resp.StatusCode != http.StatusPartialContent || body != "0123456789" || resp.Header.Get("Content-Range") != "bytes 10-19/10000" {
		t.Fatalf("range: %d %q %q", resp.StatusCode, body, resp.Header.Get("Content-Range"))
	}

	resp, body = get("us", "http://radio.example.com/radio", "Icy-MetaData", "1")
	if body != "ID3radio-bytes" || resp.Header.Get("Icy-Metaint") != "16000" || resp.Header.Get("Icy-Name") != "Harbour FM" {
		t.Fatalf("radio: %q %v", body, resp.Header)
	}
	if resp.Header.Get("Set-Cookie") != "" {
		t.Fatal("upstream cookies are not passed on")
	}

	resp, _ = get("us", "http://cdn.example.com/missing")
	if resp.StatusCode != http.StatusNotFound {
		t.Fatalf("upstream status: %d", resp.StatusCode)
	}
	resp, _ = get("nope", "http://cdn.example.com/episode.mp3")
	if resp.StatusCode != http.StatusBadGateway {
		t.Fatalf("unknown exit: %d", resp.StatusCode)
	}
	resp, _ = get("us", "http://192.168.1.1/router")
	if resp.StatusCode != http.StatusBadRequest {
		t.Fatalf("LAN address: %d", resp.StatusCode)
	}
}

func TestLocal(t *testing.T) {
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/vnd.apple.mpegurl")
		fmt.Fprint(w, "#EXTM3U\n#EXTINF:6,\nseg1.ts\n")
	}))
	defer upstream.Close()
	l, err := StartLocal(&Relay{Client: through(upstream)}, "s3cr3t")
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close(context.Background())
	u := l.URL("us", "http://tv.example.com/ch/index.m3u8")
	if !strings.HasPrefix(u, "http://127.0.0.1:") || !strings.Contains(u, "/s3cr3t/relay?") {
		t.Fatalf("url: %s", u)
	}
	resp, err := http.Get(u)
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if !strings.Contains(string(body), l.URL("us", "http://tv.example.com/ch/seg1.ts")) {
		t.Fatalf("segments go through the loopback relay too: %s", body)
	}
	wrong := strings.Replace(u, "/s3cr3t/", "/guess/", 1)
	if resp, _ := http.Get(wrong); resp.StatusCode != http.StatusNotFound {
		t.Fatalf("without the secret: %d", resp.StatusCode)
	}
}
