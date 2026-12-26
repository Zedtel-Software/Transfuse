package api

import (
	"net"
	"net/http"
	"strings"

	"github.com/Zedtel-Software/transfuse/server/internal/auth"
)

// localOnly keeps a server without a password on its own networks: requests from public
// addresses are refused, so forwarding a port or a reverse proxy can't expose it by accident.
func (s *Server) localOnly(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if s.Auth.Open() && !LocalRequest(r) {
			writeError(w, http.StatusForbidden, "This server has no password, so it only answers on its local network. Set a password (PASSWORD) to use it from anywhere else.")
			return
		}
		next.ServeHTTP(w, r)
	})
}

// LocalRequest reports whether a request comes from the server's own or a private network
// (including Tailscale's 100.64.0.0/10). Behind a reverse proxy on a private address, the
// client is the last X-Forwarded-For hop the proxy added; a Forwarded header alone counts
// as remote, since it can't be checked the same way.
func LocalRequest(r *http.Request) bool {
	ip := net.ParseIP(auth.ClientIP(r))
	if !isLocal(ip) {
		return false
	}
	if xff := r.Header.Values("X-Forwarded-For"); len(xff) > 0 {
		hops := strings.Split(xff[len(xff)-1], ",")
		return isLocal(net.ParseIP(strings.TrimSpace(hops[len(hops)-1])))
	}
	if r.Header.Get("Forwarded") != "" {
		return false
	}
	return true
}

var cgnat = &net.IPNet{IP: net.IPv4(100, 64, 0, 0), Mask: net.CIDRMask(10, 32)}

func isLocal(ip net.IP) bool {
	return ip != nil && (ip.IsLoopback() || ip.IsPrivate() || ip.IsLinkLocalUnicast() || cgnat.Contains(ip))
}
