package api

import (
	"encoding/hex"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/push"
	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

// registerDevice is POST /devices: an app install that wants notifications. Registering
// again (a new token, other events) updates it.
func (s *Server) registerDevice(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Token       string   `json:"token"`
		Environment string   `json:"environment"`
		Name        string   `json:"name"`
		Profile     string   `json:"profile"`
		Events      []string `json:"events"`
	}
	if err := decode(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	token := strings.ToLower(strings.TrimSpace(req.Token))
	if _, err := hex.DecodeString(token); err != nil || len(token) < 16 || len(token) > 400 {
		writeError(w, http.StatusBadRequest, "token must be the APNs device token in hex")
		return
	}
	if req.Environment == "" {
		req.Environment = "production"
	}
	if req.Environment != "production" && req.Environment != "development" {
		writeError(w, http.StatusBadRequest, `environment must be "production" or "development"`)
		return
	}
	for _, e := range req.Events {
		if e != push.EventStarted && e != push.EventFinished && e != push.EventFailed {
			writeError(w, http.StatusBadRequest, "unknown event "+e+` (use "started", "finished", "failed")`)
			return
		}
	}
	d := store.Device{Token: token, Environment: req.Environment, Name: strings.TrimSpace(req.Name), Profile: strings.TrimSpace(req.Profile),
		Events: req.Events, UpdatedAt: time.Now().UTC()}
	if _, err := s.Store.Device(token); errors.Is(err, store.ErrNotFound) {
		d.CreatedAt = d.UpdatedAt
	}
	if err := s.Store.PutDevice(d); err != nil {
		s.fail(w, err)
		return
	}
	saved, _ := s.Store.Device(token)
	writeJSON(w, http.StatusOK, saved)
}

func (s *Server) listDevices(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, s.Store.Devices())
}

func (s *Server) deleteDevice(w http.ResponseWriter, r *http.Request) {
	if err := s.Store.DeleteDevice(strings.ToLower(r.PathValue("token"))); err != nil {
		s.fail(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// testDevice sends a notification now and reports what APNs said.
func (s *Server) testDevice(w http.ResponseWriter, r *http.Request) {
	err := s.Push.Test(strings.ToLower(r.PathValue("token")))
	switch {
	case errors.Is(err, store.ErrNotFound):
		writeError(w, http.StatusNotFound, "not found")
	case errors.Is(err, push.ErrUnregistered):
		writeError(w, http.StatusGone, err.Error())
	case err != nil:
		writeError(w, http.StatusBadGateway, err.Error())
	default:
		w.WriteHeader(http.StatusNoContent)
	}
}
