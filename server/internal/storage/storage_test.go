package storage

import (
	"path/filepath"
	"testing"
)

func TestParseAndActive(t *testing.T) {
	targets, err := Parse([]string{"Network Storage (NAS)=/mnt/nas/dvr", "Google Drive=rclone:gdrive:Transfuse"})
	if err != nil {
		t.Fatal(err)
	}
	if targets[0].ID != "network-storage-nas" || targets[0].Kind != KindPath {
		t.Errorf("nas = %+v", targets[0])
	}
	if targets[1].Kind != KindRclone || targets[1].Path != "gdrive:Transfuse" {
		t.Errorf("drive = %+v", targets[1])
	}
	if _, err := Parse([]string{"nope"}); err == nil {
		t.Error("bad spec should fail")
	}

	local := t.TempDir()
	m := &Manager{Local: Target{ID: "local", Name: "Local DVR", Kind: KindLocal, Path: local, Active: true}, Targets: targets}
	if m.Active().ID != "local" {
		t.Error("local should start active")
	}
	if err := m.SetActive("google-drive"); err != nil {
		t.Fatal(err)
	}
	if m.Active().ID != "google-drive" || m.Local.Active {
		t.Error("active not switched")
	}
	if m.SetActive("missing") == nil {
		t.Error("unknown target should fail")
	}
}

func TestRecordDirFallsBack(t *testing.T) {
	local := t.TempDir()
	nas := t.TempDir()
	m := &Manager{Local: Target{ID: "local", Kind: KindLocal, Path: local}}
	ok := Target{ID: "nas", Kind: KindPath, Path: nas}
	offline := Target{ID: "gone", Kind: KindPath, Path: "/proc/definitely/not/writable"}
	cloud := Target{ID: "drive", Kind: KindRclone, Path: "gdrive:x"}

	if tgt, dir := m.RecordDir(ok, "a"); tgt.ID != "nas" || dir != filepath.Join(nas, "a") {
		t.Errorf("reachable NAS: %v %s", tgt.ID, dir)
	}
	if tgt, dir := m.RecordDir(offline, "a"); tgt.ID != "local" || dir != filepath.Join(local, "a") {
		t.Errorf("offline NAS should fall back to local: %v %s", tgt.ID, dir)
	}
	if tgt, dir := m.RecordDir(cloud, "a"); tgt.ID != "drive" || dir != filepath.Join(local, "a") {
		t.Errorf("rclone records locally first: %v %s", tgt.ID, dir)
	}
	if st := m.Describe(); len(st) != 1 || !st[0].Online || st[0].TotalBytes == 0 {
		t.Errorf("describe = %+v", st)
	}
}

func TestRcloneMessages(t *testing.T) {
	for in, want := range map[string]string{
		`2026/10/11 12:09:39 Failed to create file system for "transfuse-dav:Transfuse": read metadata failed: Unauthorized: 401 Unauthorized`: "read metadata failed: Unauthorized: 401 Unauthorized",
		"2026/10/11 12:09:39 ERROR : gdrive:x : couldn't list directory: token expired":                                                        "couldn't list directory: token expired",
		"":                                    "exit status 1",
		"Error: unknown command \"nope\"\n\n": "Error: unknown command \"nope\"",
	} {
		if got := lastLine(in, "exit status 1"); got != want {
			t.Errorf("lastLine(%q) = %q, want %q", in, got, want)
		}
	}
}
