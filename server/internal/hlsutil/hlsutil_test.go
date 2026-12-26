package hlsutil

import (
	"os"
	"path/filepath"
	"testing"
)

func TestReadFinalise(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "index.m3u8")
	playlist := "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-PLAYLIST-TYPE:EVENT\n#EXTINF:6.006,\nseg_00000.ts\n#EXTINF:5.5,\nseg_00001.ts\n"
	if err := os.WriteFile(path, []byte(playlist), 0o644); err != nil {
		t.Fatal(err)
	}
	info, err := Read(path)
	if err != nil {
		t.Fatal(err)
	}
	if info.Segments != 2 || info.Ended || info.Seconds < 11.5 || info.Seconds > 11.51 {
		t.Errorf("info = %+v", info)
	}
	if err := Finalise(path); err != nil {
		t.Fatal(err)
	}
	if err := Finalise(path); err != nil { // idempotent
		t.Fatal(err)
	}
	info, _ = Read(path)
	raw, _ := os.ReadFile(path)
	if !info.Ended || countLines(string(raw), "#EXT-X-ENDLIST") != 1 {
		t.Errorf("finalise: %q", raw)
	}
}

func TestMergeParts(t *testing.T) {
	dir := t.TempDir()
	if err := Merge(dir, false); err != nil { // no parts: nothing to do
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(dir, "index.m3u8")); !os.IsNotExist(err) {
		t.Fatal("merge without parts should not write a playlist")
	}
	part0 := "#EXTM3U\n#EXT-X-VERSION:6\n#EXT-X-TARGETDURATION:6\n#EXT-X-MEDIA-SEQUENCE:0\n#EXT-X-PLAYLIST-TYPE:EVENT\n#EXT-X-INDEPENDENT-SEGMENTS\n" +
		"#EXTINF:6.000000,\n#EXT-X-PROGRAM-DATE-TIME:2026-10-10T18:00:00.000+0000\nseg_00000.ts\n#EXTINF:1.000000,\nseg_00001.ts\n#EXT-X-ENDLIST\n"
	part1 := "#EXTM3U\n#EXT-X-VERSION:6\n#EXT-X-TARGETDURATION:8\n#EXT-X-MEDIA-SEQUENCE:2\n#EXT-X-PLAYLIST-TYPE:EVENT\n" +
		"#EXTINF:7.600000,\nseg_00002.ts\n"
	os.WriteFile(filepath.Join(dir, PartName(0)), []byte(part0), 0o644)
	os.WriteFile(filepath.Join(dir, PartName(1)), []byte(part1), 0o644)
	os.WriteFile(filepath.Join(dir, PartName(2)), []byte("#EXTM3U\n"), 0o644) // attempt that captured nothing

	if err := Merge(dir, false); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(dir, "index.m3u8")
	raw, _ := os.ReadFile(path)
	want := "#EXTM3U\n#EXT-X-VERSION:6\n#EXT-X-TARGETDURATION:8\n#EXT-X-MEDIA-SEQUENCE:0\n#EXT-X-PLAYLIST-TYPE:EVENT\n#EXT-X-INDEPENDENT-SEGMENTS\n" +
		"#EXTINF:6.000000,\n#EXT-X-PROGRAM-DATE-TIME:2026-10-10T18:00:00.000+0000\nseg_00000.ts\n#EXTINF:1.000000,\nseg_00001.ts\n" +
		"#EXT-X-DISCONTINUITY\n#EXTINF:7.600000,\nseg_00002.ts\n"
	if string(raw) != want {
		t.Errorf("merged:\n%s\nwant:\n%s", raw, want)
	}
	if info, _ := Read(path); info.Ended || info.Segments != 3 {
		t.Errorf("info = %+v", info)
	}
	if err := Merge(dir, true); err != nil {
		t.Fatal(err)
	}
	if info, _ := Read(path); !info.Ended {
		t.Error("ended merge should write ENDLIST")
	}
}

func TestNextSegmentNumber(t *testing.T) {
	dir := t.TempDir()
	if n := NextSegmentNumber(dir); n != 0 {
		t.Errorf("empty dir: %d", n)
	}
	for _, name := range []string{"seg_00000.ts", "seg_00007.ts", "other.ts"} {
		os.WriteFile(filepath.Join(dir, name), []byte("x"), 0o644)
	}
	if n := NextSegmentNumber(dir); n != 8 {
		t.Errorf("got %d, want 8", n)
	}
	if DirSize(dir) != 3 {
		t.Errorf("size = %d", DirSize(dir))
	}
}

func countLines(s, needle string) int {
	n := 0
	for i := 0; i+len(needle) <= len(s); i++ {
		if s[i:i+len(needle)] == needle {
			n++
		}
	}
	return n
}
