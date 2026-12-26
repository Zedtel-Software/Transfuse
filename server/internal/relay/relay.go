// Package relay passes a stream through a VPN exit: it fetches the upstream URL with the
// exit's HTTP client and copies it to the caller. HLS playlists are rewritten so every
// variant, segment, key and rendition is fetched through the relay (and the exit) as well.
package relay

import (
	"bufio"
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"regexp"
	"strings"
	"time"
)

// Relay fetches through exits.
type Relay struct {
	// Client returns the HTTP client for an exit id.
	Client func(exit string) (*http.Client, error)
	Log    *slog.Logger
}

// Link turns an upstream URL into the relay URL a player should fetch instead.
type Link func(upstream string) string

// CheckURL accepts http(s) URLs that don't point at the server's own machine or network
// (the relay is not a way into the LAN).
func CheckURL(raw string) (*url.URL, error) {
	u, err := url.Parse(raw)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		return nil, errors.New("the relay needs an http(s) URL")
	}
	host := strings.ToLower(u.Hostname())
	if host == "localhost" || strings.HasSuffix(host, ".localhost") {
		return nil, errors.New("the relay doesn't fetch local addresses")
	}
	if ip, err := netip.ParseAddr(host); err == nil {
		ip = ip.Unmap()
		if ip.IsLoopback() || ip.IsPrivate() || ip.IsLinkLocalUnicast() || ip.IsUnspecified() || ip.IsMulticast() {
			return nil, errors.New("the relay doesn't fetch local addresses")
		}
	}
	return u, nil
}

// forwarded request headers: ranges (seeking in podcasts), ICY metadata (radio titles).
var requestHeaders = []string{"Range", "If-Range", "Accept", "Icy-MetaData"}

// copied response headers.
var responseHeaders = []string{"Content-Type", "Content-Length", "Content-Range", "Accept-Ranges", "Last-Modified", "ETag",
	"Cache-Control", "Icy-Metaint", "Icy-Name", "Icy-Genre", "Icy-Br", "Icy-Description", "Icy-Url"}

// Serve fetches `upstream` through `exit` and writes it to w. Playlists come back rewritten
// with `link`; anything else streams through as it arrives.
func (r *Relay) Serve(w http.ResponseWriter, req *http.Request, exit, upstream string, link Link) {
	u, err := CheckURL(upstream)
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	client, err := r.Client(exit)
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadGateway)
		return
	}
	out, err := http.NewRequestWithContext(req.Context(), http.MethodGet, u.String(), nil)
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	for _, h := range requestHeaders {
		if v := req.Header.Get(h); v != "" {
			out.Header.Set(h, v)
		}
	}
	out.Header.Set("User-Agent", "Transfuse/1.0")
	resp, err := client.Do(out)
	if err != nil {
		if req.Context().Err() == nil && r.Log != nil {
			r.Log.Warn("relay fetch failed", "exit", exit, "host", u.Host, "err", err.Error())
		}
		http.Error(w, "couldn't reach the stream through the VPN exit: "+err.Error(), http.StatusBadGateway)
		return
	}
	defer resp.Body.Close()

	reader := bufio.NewReaderSize(resp.Body, 64*1024)
	if isPlaylist(resp, reader) {
		body, err := io.ReadAll(io.LimitReader(reader, 16<<20))
		if err != nil {
			http.Error(w, err.Error(), http.StatusBadGateway)
			return
		}
		rewritten := Rewrite(body, resp.Request.URL, link) // after redirects
		w.Header().Set("Content-Type", "application/vnd.apple.mpegurl")
		w.Header().Set("Cache-Control", "no-cache")
		w.Header().Set("Content-Length", fmt.Sprint(len(rewritten)))
		w.WriteHeader(resp.StatusCode)
		_, _ = w.Write(rewritten)
		return
	}
	for _, h := range responseHeaders {
		if v := resp.Header.Get(h); v != "" {
			w.Header().Set(h, v)
		}
	}
	w.WriteHeader(resp.StatusCode)
	copyFlushing(w, reader)
}

// copyFlushing streams as it arrives, so live radio and TS segments don't sit in buffers.
func copyFlushing(w http.ResponseWriter, r io.Reader) {
	rc := http.NewResponseController(w)
	buf := make([]byte, 32*1024)
	for {
		n, err := r.Read(buf)
		if n > 0 {
			if _, werr := w.Write(buf[:n]); werr != nil {
				return
			}
			_ = rc.Flush()
		}
		if err != nil {
			return
		}
	}
}

func isPlaylist(resp *http.Response, body *bufio.Reader) bool {
	ct := strings.ToLower(resp.Header.Get("Content-Type"))
	if strings.Contains(ct, "mpegurl") {
		return true
	}
	if resp.StatusCode != http.StatusOK || strings.HasPrefix(ct, "video/") || strings.HasPrefix(ct, "audio/mpeg") {
		return false
	}
	head, _ := body.Peek(7)
	return bytes.Equal(head, []byte("#EXTM3U"))
}

var uriAttribute = regexp.MustCompile(`URI="([^"]*)"`)

// Rewrite points every URI in an HLS playlist at the relay: media lines and URI="…" attributes
// (keys, renditions, maps, I-frame playlists, preload hints, parts), resolved against base.
func Rewrite(playlist []byte, base *url.URL, link Link) []byte {
	resolve := func(ref string) string {
		u, err := base.Parse(strings.TrimSpace(ref))
		if err != nil || (u.Scheme != "http" && u.Scheme != "https") {
			return ref // data: and skd: (FairPlay) URIs stay as they are
		}
		return link(u.String())
	}
	var out bytes.Buffer
	scanner := bufio.NewScanner(bytes.NewReader(playlist))
	scanner.Buffer(make([]byte, 64*1024), 1<<20)
	for scanner.Scan() {
		line := strings.TrimRight(scanner.Text(), "\r")
		trimmed := strings.TrimSpace(line)
		switch {
		case trimmed == "":
		case strings.HasPrefix(trimmed, "#"):
			if strings.Contains(trimmed, `URI="`) {
				line = uriAttribute.ReplaceAllStringFunc(line, func(m string) string {
					return `URI="` + resolve(uriAttribute.FindStringSubmatch(m)[1]) + `"`
				})
			}
		default:
			line = resolve(trimmed)
		}
		out.WriteString(line)
		out.WriteByte('\n')
	}
	return out.Bytes()
}

// Local serves the relay on a loopback port for ffmpeg (recordings and live TV), under a
// random path so other local programs can't use it.
type Local struct {
	Relay  *Relay
	secret string
	addr   string
	server *http.Server
}

// StartLocal listens on 127.0.0.1 (a free port).
func StartLocal(r *Relay, secret string) (*Local, error) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return nil, err
	}
	l := &Local{Relay: r, secret: secret, addr: ln.Addr().String()}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /"+secret+"/relay", func(w http.ResponseWriter, req *http.Request) {
		q := req.URL.Query()
		exit := q.Get("exit")
		r.Serve(w, req, exit, q.Get("url"), func(upstream string) string { return l.URL(exit, upstream) })
	})
	l.server = &http.Server{Handler: mux, ReadHeaderTimeout: 10 * time.Second}
	go l.server.Serve(ln)
	return l, nil
}

// URL is the loopback address ffmpeg opens to read `upstream` through `exit`.
func (l *Local) URL(exit, upstream string) string {
	return "http://" + l.addr + "/" + l.secret + "/relay?" + url.Values{"exit": {exit}, "url": {upstream}}.Encode()
}

func (l *Local) Close(ctx context.Context) error { return l.server.Shutdown(ctx) }
