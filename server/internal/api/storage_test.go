package api

import (
	"context"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/storage"
	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

func TestAddFolderStorage(t *testing.T) {
	h := newHarness(t, "", 2)
	nas := t.TempDir()

	var st storage.Status
	if resp := h.do("POST", "/api/v1/storage", `{"name":"NAS","kind":"path","path":"`+nas+`"}`, &st); resp.StatusCode != http.StatusCreated {
		t.Fatalf("add = %d", resp.StatusCode)
	}
	if st.ID != "nas" || !st.Online || !st.Removable || st.TotalBytes == 0 {
		t.Fatalf("added = %+v", st)
	}
	// Same name again gets its own id.
	h.do("POST", "/api/v1/storage", `{"name":"NAS","kind":"path","path":"`+nas+`"}`, &st)
	if st.ID != "nas-2" {
		t.Fatalf("second id = %q", st.ID)
	}

	// A share that isn't mounted is refused, and nothing is created on the local disk.
	missing := filepath.Join(nas, "not-mounted", "dvr")
	var e struct{ Error string }
	if resp := h.do("POST", "/api/v1/storage", `{"name":"Gone","kind":"path","path":"`+missing+`"}`, &e); resp.StatusCode != http.StatusBadRequest || !strings.Contains(e.Error, "mounted") {
		t.Fatalf("missing path = %d %q", resp.StatusCode, e.Error)
	}
	if _, err := os.Stat(missing); err == nil {
		t.Fatal("the missing folder was created")
	}
	if resp := h.do("POST", "/api/v1/storage", `{"name":"Rel","kind":"path","path":"relative/dir"}`, nil); resp.StatusCode != http.StatusBadRequest {
		t.Fatalf("relative path = %d", resp.StatusCode)
	}

	// Make it active: kept across restarts (in settings), and recordings go there.
	h.do("PUT", "/api/v1/storage/active", `{"id":"nas"}`, nil)
	if h.store.Settings().ActiveTarget != "nas" {
		t.Fatal("active target not saved")
	}
	if got := h.store.StorageTargets(); len(got) != 2 || got[0].Path != nas {
		t.Fatalf("stored = %+v", got)
	}

	// Storage holding recordings can't be removed.
	rec := store.Recording{ID: "r1", Title: "x", Target: "nas", Status: store.StatusCompleted, Bytes: 10, Start: time.Now()}
	_ = h.store.PutRecording(rec)
	if resp := h.do("DELETE", "/api/v1/storage/nas", "", &e); resp.StatusCode != http.StatusConflict {
		t.Fatalf("delete with recordings = %d", resp.StatusCode)
	}
	_ = h.store.DeleteRecording("r1")
	if resp := h.do("DELETE", "/api/v1/storage/nas", "", nil); resp.StatusCode != http.StatusNoContent {
		t.Fatalf("delete = %d", resp.StatusCode)
	}
	if h.api.Storage.Active().ID != "local" || h.store.Settings().ActiveTarget != "" {
		t.Fatal("removing the active target should send recordings to the Local DVR")
	}
	if resp := h.do("DELETE", "/api/v1/storage/local", "", nil); resp.StatusCode != http.StatusBadRequest {
		t.Fatalf("delete local = %d", resp.StatusCode)
	}
}

// TestRcloneStorage sets up a WebDAV remote from the app's form against `rclone serve
// webdav`, then removes it again (with its rclone.conf entry).
func TestRcloneStorage(t *testing.T) {
	if _, err := exec.LookPath("rclone"); err != nil {
		t.Skip("rclone not installed")
	}
	conf := filepath.Join(t.TempDir(), "rclone.conf")
	t.Setenv("RCLONE_CONFIG", conf)
	h := newHarness(t, "", 2)

	// A WebDAV server with a password, served by rclone itself.
	served := t.TempDir()
	l, _ := net.Listen("tcp", "127.0.0.1:0")
	addr := l.Addr().String()
	l.Close()
	ctx, cancel := context.WithCancel(context.Background())
	cmd := exec.CommandContext(ctx, "rclone", "serve", "webdav", served, "--addr", addr, "--user", "alex", "--pass", "dav secret")
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		cancel()
		_ = cmd.Wait()
	})
	for i := 0; i < 50; i++ {
		if c, err := net.Dial("tcp", addr); err == nil {
			c.Close()
			break
		}
		time.Sleep(100 * time.Millisecond)
	}

	var info storage.RcloneInfo
	h.do("GET", "/api/v1/storage/rclone", "", &info)
	if !info.Available || len(info.Backends) == 0 || len(info.Remotes) != 0 {
		t.Fatalf("info = %+v", info)
	}

	// Settings outside the backend's form are refused (bearer_token_command runs a command).
	var e struct{ Error string }
	bad := `{"name":"DAV","kind":"rclone","backend":"webdav","settings":{"url":"http://` + addr + `","bearer_token_command":"touch /tmp/x"}}`
	if resp := h.do("POST", "/api/v1/storage", bad, &e); resp.StatusCode != http.StatusBadRequest || !strings.Contains(e.Error, "bearer_token_command") {
		t.Fatalf("unknown setting = %d %q", resp.StatusCode, e.Error)
	}
	// A wrong password fails the check, and the half-made remote is removed.
	wrong := `{"name":"DAV","kind":"rclone","backend":"webdav","settings":{"url":"http://` + addr + `","vendor":"other","user":"alex","pass":"nope"}}`
	if resp := h.do("POST", "/api/v1/storage", wrong, &e); resp.StatusCode != http.StatusBadRequest {
		t.Fatalf("wrong password = %d %q", resp.StatusCode, e.Error)
	}
	if raw, _ := os.ReadFile(conf); strings.Contains(string(raw), "transfuse-dav") {
		t.Fatalf("failed remote left in rclone.conf:\n%s", raw)
	}

	good := `{"name":"DAV","kind":"rclone","backend":"webdav","folder":"DVR/Shows","settings":{"url":"http://` + addr + `","vendor":"other","user":"alex","pass":"dav secret"}}`
	var st storage.Status
	if resp := h.do("POST", "/api/v1/storage", good, &st); resp.StatusCode != http.StatusCreated {
		t.Fatalf("add = %d", resp.StatusCode)
	}
	if st.ID != "dav" || st.Path != "transfuse-dav:DVR/Shows" || !st.Online {
		t.Fatalf("added = %+v", st)
	}
	if info, err := os.Stat(filepath.Join(served, "DVR", "Shows")); err != nil || !info.IsDir() {
		t.Fatal("the folder wasn't created on the WebDAV server")
	}
	raw, _ := os.ReadFile(conf)
	if !strings.Contains(string(raw), "[transfuse-dav]") || strings.Contains(string(raw), "dav secret") {
		t.Fatalf("rclone.conf should hold the remote with an obscured password:\n%s", raw)
	}

	// Recording uploads use it (rclone copy into the folder).
	local := t.TempDir()
	_ = os.WriteFile(filepath.Join(local, "index.m3u8"), []byte("#EXTM3U\n"), 0o644)
	target, _ := h.api.Storage.Get("dav")
	if err := h.api.Storage.Upload(context.Background(), target, local, "Show - 2026"); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(served, "DVR", "Shows", "Show - 2026", "index.m3u8")); err != nil {
		t.Fatal("upload didn't arrive")
	}

	// An existing remote can be used by name too.
	var st2 storage.Status
	if resp := h.do("POST", "/api/v1/storage", `{"name":"Again","kind":"rclone","path":"transfuse-dav:Other"}`, &st2); resp.StatusCode != http.StatusCreated {
		t.Fatalf("existing remote = %d", resp.StatusCode)
	}
	if resp := h.do("POST", "/api/v1/storage", `{"name":"Nope","kind":"rclone","path":"missing:x"}`, &e); resp.StatusCode != http.StatusBadRequest {
		t.Fatalf("unknown remote = %d", resp.StatusCode)
	}
	// Removing the target that uses an existing remote keeps the remote; removing the one
	// that made it deletes it from rclone.conf.
	h.do("DELETE", "/api/v1/storage/again", "", nil)
	h.do("DELETE", "/api/v1/storage/dav", "", nil)
	if raw, _ := os.ReadFile(conf); strings.Contains(string(raw), "transfuse-dav") {
		t.Fatalf("remote left after removal:\n%s", raw)
	}
}
