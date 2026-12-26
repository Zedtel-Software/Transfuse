package comskip

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestParseEDL(t *testing.T) {
	edl := "0.00\t12.50\t0\n615.32\t842.10\t3\n900\t880\t0\n1000 1010 1\nbad line\n1500.5 1620\n"
	got, err := ParseEDL(strings.NewReader(edl))
	if err != nil {
		t.Fatal(err)
	}
	if len(got) != 3 {
		t.Fatalf("got %d segments: %+v", len(got), got)
	}
	if got[1].Start != 615.32 || got[1].End != 842.10 || got[1].Kind != "commercial" {
		t.Errorf("segment = %+v", got[1])
	}
	if got[2].Start != 1500.5 {
		t.Errorf("two-column line: %+v", got[2])
	}
}

func TestAvailable(t *testing.T) {
	if (Detector{}).Available() {
		t.Error("empty path should be unavailable")
	}
	if (Detector{Comskip: "definitely-not-a-real-binary"}).Available() {
		t.Error("missing binary should be unavailable")
	}
}

func TestWorkINIForcesEDL(t *testing.T) {
	work := t.TempDir()
	path, err := Detector{}.workINI(work)
	if err != nil {
		t.Fatal(err)
	}
	raw, _ := os.ReadFile(path)
	if !strings.Contains(string(raw), "output_edl=1") {
		t.Errorf("default ini = %q", raw)
	}

	user := filepath.Join(t.TempDir(), "comskip.ini")
	os.WriteFile(user, []byte("detect_method=111\noutput_edl=0\n"), 0o644)
	path, err = Detector{INI: user}.workINI(work)
	if err != nil {
		t.Fatal(err)
	}
	raw, _ = os.ReadFile(path)
	text := string(raw)
	// Comskip uses the first occurrence of each key, so ours must come first.
	if strings.Index(text, "output_edl=1") > strings.Index(text, "output_edl=0") || !strings.Contains(text, "detect_method=111") {
		t.Errorf("merged ini = %q", text)
	}
	if _, err := (Detector{INI: "/nonexistent.ini"}).workINI(work); err == nil {
		t.Error("missing user ini should fail")
	}
}
