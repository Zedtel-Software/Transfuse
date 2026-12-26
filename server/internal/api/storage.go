package api

import (
	"fmt"
	"net/http"
	"path/filepath"
	"strings"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/storage"
	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

// newTarget is POST /storage: a folder on the server (a mounted NAS share), an rclone remote
// that's already configured, or a new remote set up from one of storage.Backends.
type newTarget struct {
	Name string `json:"name"`
	Kind string `json:"kind"` // "path" or "rclone"
	// Path is the folder for "path", or "remote:folder" for an existing rclone remote.
	Path string `json:"path,omitempty"`
	// Backend and Settings set up a new rclone remote; Folder is the folder in it.
	Backend  string            `json:"backend,omitempty"`
	Settings map[string]string `json:"settings,omitempty"`
	Folder   string            `json:"folder,omitempty"`
}

func (s *Server) rcloneInfo(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, s.Storage.RcloneInfo(r.Context()))
}

func (s *Server) addStorage(w http.ResponseWriter, r *http.Request) {
	var req newTarget
	if err := decode(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	req.Name = strings.TrimSpace(req.Name)
	if req.Name == "" {
		writeError(w, http.StatusBadRequest, "name is required")
		return
	}
	t := storage.Target{ID: s.Storage.UniqueID(req.Name), Name: req.Name, Removable: true}
	switch req.Kind {
	case "path":
		path := filepath.Clean(strings.TrimSpace(req.Path))
		if !filepath.IsAbs(path) {
			writeError(w, http.StatusBadRequest, "path must be a full folder path on the server, like /mnt/nas/Transfuse")
			return
		}
		t.Kind, t.Path = storage.KindPath, path
	case "rclone":
		t.Kind = storage.KindRclone
		if req.Backend != "" {
			// SMB shares and buckets have no default: the folder starts with their name.
			folder := strings.Trim(strings.TrimSpace(req.Folder), "/")
			if folder == "" {
				if req.Backend == "smb" || req.Backend == "s3" || req.Backend == "b2" {
					writeError(w, http.StatusBadRequest, "folder is required: start it with the share or bucket name")
					return
				}
				folder = "Transfuse"
			}
			remote := "transfuse-" + t.ID
			if err := s.Storage.CreateRemote(r.Context(), remote, req.Backend, req.Settings); err != nil {
				writeError(w, http.StatusBadRequest, err.Error())
				return
			}
			t.Remote, t.Path = remote, remote+":"+folder
		} else {
			remote, folder, ok := strings.Cut(strings.TrimSpace(req.Path), ":")
			remotes, err := s.Storage.Remotes(r.Context())
			if err != nil {
				writeError(w, http.StatusBadRequest, err.Error())
				return
			}
			if !ok || !containsString(remotes, remote) {
				writeError(w, http.StatusBadRequest, fmt.Sprintf("path must be remote:folder with one of the server's rclone remotes (%s)", strings.Join(remotes, ", ")))
				return
			}
			t.Path = remote + ":" + strings.Trim(folder, "/")
		}
	default:
		writeError(w, http.StatusBadRequest, `kind must be "path" or "rclone"`)
		return
	}

	// Only keep it when the server can really write there.
	check := s.Storage.Check(r.Context(), t)
	if !check.Online {
		if t.Remote != "" {
			_ = s.Storage.DeleteRemote(r.Context(), t.Remote)
		}
		writeError(w, http.StatusBadRequest, "couldn't use this storage: "+check.Error)
		return
	}
	if err := s.Storage.Add(t); err != nil {
		writeError(w, http.StatusConflict, err.Error())
		return
	}
	if err := s.Store.PutStorageTarget(store.StorageTarget{ID: t.ID, Name: t.Name, Kind: string(t.Kind), Path: t.Path, Remote: t.Remote, CreatedAt: time.Now().UTC()}); err != nil {
		s.Storage.Remove(t.ID)
		s.fail(w, err)
		return
	}
	s.Log.Info("storage target added", "target", t.ID, "kind", t.Kind)
	writeJSON(w, http.StatusCreated, check)
}

func (s *Server) checkStorage(w http.ResponseWriter, r *http.Request) {
	t, ok := s.Storage.Get(r.PathValue("id"))
	if !ok {
		writeError(w, http.StatusNotFound, "not found")
		return
	}
	writeJSON(w, http.StatusOK, s.Storage.Check(r.Context(), t))
}

// deleteStorage removes a target added from the apps. Recordings stored there must be
// deleted first, so none are left pointing at storage the server no longer knows.
func (s *Server) deleteStorage(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	t, ok := s.Storage.Get(id)
	if !ok {
		writeError(w, http.StatusNotFound, "not found")
		return
	}
	if !t.Removable {
		writeError(w, http.StatusBadRequest, "this storage is set on the server's command line (--target or TARGETS); remove it there")
		return
	}
	if n := s.Store.RecordingsOn(id); n > 0 {
		writeJSON(w, http.StatusConflict, map[string]any{"error": fmt.Sprintf("%d recordings are stored on %s; delete them first", n, t.Name), "recordings": n})
		return
	}
	if err := s.Store.DeleteStorageTarget(id); err != nil {
		s.fail(w, err)
		return
	}
	s.Storage.Remove(id)
	if t.Remote != "" && !s.remoteInUse(t.Remote) {
		if err := s.Storage.DeleteRemote(r.Context(), t.Remote); err != nil {
			s.Log.Warn("couldn't remove rclone remote", "remote", t.Remote, "err", err.Error())
		}
	}
	s.Log.Info("storage target removed", "target", id)
	w.WriteHeader(http.StatusNoContent)
}

// remoteInUse reports whether another target writes to an rclone remote.
func (s *Server) remoteInUse(remote string) bool {
	for _, t := range s.Storage.All() {
		if t.Kind == storage.KindRclone && strings.HasPrefix(t.Path, remote+":") {
			return true
		}
	}
	return false
}

func containsString(list []string, v string) bool {
	for _, x := range list {
		if x == v {
			return true
		}
	}
	return false
}
