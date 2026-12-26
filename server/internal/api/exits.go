package api

import (
	"errors"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/auth"
	"github.com/Zedtel-Software/transfuse/server/internal/egress"
	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

// VPN exits: per-stream routing through WireGuard tunnels and SOCKS5 / HTTP proxies. The
// apps see summaries only; private keys and proxy passwords never leave the server.

type exitRequest struct {
	Name      *string `json:"name"`
	Country   *string `json:"country"`
	Kind      *string `json:"kind"`
	WireGuard *string `json:"wireguard"`
	ProxyURL  *string `json:"proxyUrl"`
}

func (req exitRequest) apply(x *store.Exit) {
	if req.Name != nil {
		x.Name = strings.TrimSpace(*req.Name)
	}
	if req.Country != nil {
		x.Country = strings.ToUpper(strings.TrimSpace(*req.Country))
	}
	if req.Kind != nil {
		x.Kind = strings.ToLower(strings.TrimSpace(*req.Kind))
	}
	// Secrets are only replaced when sent (the admin can't read them back to resend).
	if req.WireGuard != nil && strings.TrimSpace(*req.WireGuard) != "" {
		x.WireGuard = *req.WireGuard
	}
	if req.ProxyURL != nil && strings.TrimSpace(*req.ProxyURL) != "" {
		x.ProxyURL = strings.TrimSpace(*req.ProxyURL)
	}
	// Only the active kind's settings are kept.
	switch x.Kind {
	case store.ExitWireGuard:
		x.ProxyURL = ""
	case store.ExitSOCKS5, store.ExitHTTP:
		x.WireGuard = ""
	}
}

func (s *Server) exitsAvailable(w http.ResponseWriter) bool {
	if s.Egress == nil {
		writeError(w, http.StatusNotImplemented, "VPN exits aren't enabled on this server")
		return false
	}
	return true
}

func (s *Server) listExits(w http.ResponseWriter, r *http.Request) {
	out := []egress.Summary{}
	for _, x := range s.Store.Exits() {
		out = append(out, egress.Summarize(x))
	}
	writeJSON(w, http.StatusOK, out)
}

func (s *Server) createExit(w http.ResponseWriter, r *http.Request) {
	if !s.exitsAvailable(w) {
		return
	}
	var req exitRequest
	if err := decode(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	x := store.Exit{ID: store.NewID(), CreatedAt: time.Now().UTC()}
	req.apply(&x)
	if err := egress.Validate(x); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	if err := s.Store.PutExit(x); err != nil {
		s.fail(w, err)
		return
	}
	s.Log.Info("VPN exit added", "exit", x.Name, "kind", x.Kind)
	writeJSON(w, http.StatusCreated, egress.Summarize(x))
}

func (s *Server) updateExit(w http.ResponseWriter, r *http.Request) {
	if !s.exitsAvailable(w) {
		return
	}
	x, err := s.Store.Exit(r.PathValue("id"))
	if err != nil {
		s.fail(w, err)
		return
	}
	var req exitRequest
	if err := decode(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	req.apply(&x)
	if err := egress.Validate(x); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	if err := s.Store.PutExit(x); err != nil {
		s.fail(w, err)
		return
	}
	s.Egress.Forget(x.ID) // reconnect with the new settings on next use
	writeJSON(w, http.StatusOK, egress.Summarize(x))
}

func (s *Server) deleteExit(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if err := s.Store.DeleteExit(id); err != nil {
		s.fail(w, err)
		return
	}
	if s.Egress != nil {
		s.Egress.Forget(id)
	}
	w.WriteHeader(http.StatusNoContent)
}

// checkExit reports the public address and country seen through the exit.
func (s *Server) checkExit(w http.ResponseWriter, r *http.Request) {
	if !s.exitsAvailable(w) {
		return
	}
	loc, err := s.Egress.Check(r.Context(), r.PathValue("id"))
	switch {
	case errors.Is(err, egress.ErrUnknownExit):
		writeError(w, http.StatusNotFound, "not found")
	case err != nil:
		writeError(w, http.StatusBadGateway, err.Error())
	default:
		writeJSON(w, http.StatusOK, loc)
	}
}

// setChannelExit routes channels through an exit ("" = directly). It applies to live TV
// started afterwards and to recordings when they start.
func (s *Server) setChannelExit(w http.ResponseWriter, r *http.Request) {
	var req struct {
		ChannelIDs []string `json:"channelIds"`
		Exit       string   `json:"exit"`
	}
	if err := decode(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	if len(req.ChannelIDs) == 0 {
		writeError(w, http.StatusBadRequest, "channelIds is required")
		return
	}
	if err := s.Store.SetChannelExit(req.ChannelIDs, req.Exit); err != nil {
		s.fail(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// relay streams ?url= through ?exit= for the apps (radio, podcasts, any URL they play). The
// token is carried onto rewritten playlist links because players can't send headers.
func (s *Server) relay(w http.ResponseWriter, r *http.Request) {
	if !s.exitsAvailable(w) {
		return
	}
	q := r.URL.Query()
	exit := q.Get("exit")
	if exit == "" {
		writeError(w, http.StatusBadRequest, "exit is required (play direct streams directly)")
		return
	}
	if _, err := s.Store.Exit(exit); err != nil {
		writeError(w, http.StatusNotFound, "unknown VPN exit")
		return
	}
	token := q.Get("token")
	if token == "" {
		token = auth.TokenFrom(r)
	}
	s.Relay.Serve(w, r, exit, q.Get("url"), func(upstream string) string {
		v := url.Values{"exit": {exit}, "url": {upstream}}
		if token != "" {
			v.Set("token", token)
		}
		// Relative, so it also works behind a reverse proxy that serves the API under a path.
		return "relay?" + v.Encode()
	})
}
