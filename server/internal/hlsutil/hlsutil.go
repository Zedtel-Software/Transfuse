// Package hlsutil reads and finalises the HLS playlists the recorder writes.
package hlsutil

import (
	"bufio"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
)

// Info summarises a media playlist.
type Info struct {
	Seconds  float64
	Segments int
	Ended    bool
}

// Read parses index.m3u8 in dir.
func Read(path string) (Info, error) {
	f, err := os.Open(path)
	if err != nil {
		return Info{}, err
	}
	defer f.Close()
	var info Info
	scanner := bufio.NewScanner(f)
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		switch {
		case strings.HasPrefix(line, "#EXTINF:"):
			value := strings.TrimPrefix(line, "#EXTINF:")
			if i := strings.IndexByte(value, ','); i >= 0 {
				value = value[:i]
			}
			if d, err := strconv.ParseFloat(value, 64); err == nil {
				info.Seconds += d
				info.Segments++
			}
		case line == "#EXT-X-ENDLIST":
			info.Ended = true
		}
	}
	return info, scanner.Err()
}

// Finalise appends #EXT-X-ENDLIST if it is missing (e.g. after ffmpeg was killed).
func Finalise(path string) error {
	info, err := Read(path)
	if err != nil || info.Ended {
		return err
	}
	f, err := os.OpenFile(path, os.O_APPEND|os.O_WRONLY, 0o644)
	if err != nil {
		return err
	}
	defer f.Close()
	_, err = f.WriteString("#EXT-X-ENDLIST\n")
	return err
}

// PartName is the playlist ffmpeg writes for capture attempt n (each reconnect is a new part).
func PartName(n int) string { return fmt.Sprintf("part_%03d.m3u8", n) }

// Parts lists the part playlists in dir in order.
func Parts(dir string) []string {
	matches, _ := filepath.Glob(filepath.Join(dir, "part_*.m3u8"))
	sort.Strings(matches)
	return matches
}

// segment is one media segment: its tag lines (EXTINF, PROGRAM-DATE-TIME…) and URI.
type segment struct {
	tags     []string
	uri      string
	duration float64
}

// playlist-level tags that Merge writes itself.
var headerTags = []string{
	"#EXTM3U", "#EXT-X-VERSION", "#EXT-X-TARGETDURATION", "#EXT-X-MEDIA-SEQUENCE",
	"#EXT-X-PLAYLIST-TYPE", "#EXT-X-INDEPENDENT-SEGMENTS", "#EXT-X-ENDLIST",
	"#EXT-X-DISCONTINUITY-SEQUENCE", "#EXT-X-DISCONTINUITY",
}

func readSegments(path string) ([]segment, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	var out []segment
	var cur segment
	scanner := bufio.NewScanner(f)
next:
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" {
			continue
		}
		if !strings.HasPrefix(line, "#") {
			cur.uri = line
			out = append(out, cur)
			cur = segment{}
			continue
		}
		for _, h := range headerTags {
			if line == h || strings.HasPrefix(line, h+":") {
				continue next
			}
		}
		if strings.HasPrefix(line, "#EXTINF:") {
			value := strings.TrimPrefix(line, "#EXTINF:")
			if i := strings.IndexByte(value, ','); i >= 0 {
				value = value[:i]
			}
			cur.duration, _ = strconv.ParseFloat(value, 64)
		}
		cur.tags = append(cur.tags, line)
	}
	return out, scanner.Err()
}

// Merge rebuilds dir/index.m3u8 from the part playlists as one EVENT playlist, with a
// discontinuity between parts. ended appends #EXT-X-ENDLIST. With no parts it does nothing.
func Merge(dir string, ended bool) error {
	parts := Parts(dir)
	if len(parts) == 0 {
		return nil
	}
	var b strings.Builder
	target := 1.0
	var body strings.Builder
	first := true
	for _, p := range parts {
		segs, err := readSegments(p)
		if err != nil {
			return err
		}
		if len(segs) == 0 {
			continue
		}
		if !first {
			body.WriteString("#EXT-X-DISCONTINUITY\n")
		}
		first = false
		for _, s := range segs {
			target = math.Max(target, math.Round(s.duration))
			for _, t := range s.tags {
				body.WriteString(t + "\n")
			}
			body.WriteString(s.uri + "\n")
		}
	}
	b.WriteString("#EXTM3U\n#EXT-X-VERSION:6\n")
	fmt.Fprintf(&b, "#EXT-X-TARGETDURATION:%d\n", int(target))
	b.WriteString("#EXT-X-MEDIA-SEQUENCE:0\n#EXT-X-PLAYLIST-TYPE:EVENT\n#EXT-X-INDEPENDENT-SEGMENTS\n")
	b.WriteString(body.String())
	if ended {
		b.WriteString("#EXT-X-ENDLIST\n")
	}
	tmp := filepath.Join(dir, ".index.m3u8.tmp")
	if err := os.WriteFile(tmp, []byte(b.String()), 0o644); err != nil {
		return err
	}
	return os.Rename(tmp, filepath.Join(dir, "index.m3u8"))
}

// NextSegmentNumber returns one past the highest seg_NNNNN.ts in dir.
func NextSegmentNumber(dir string) int {
	matches, _ := filepath.Glob(filepath.Join(dir, "seg_*.ts"))
	next := 0
	for _, m := range matches {
		base := strings.TrimSuffix(strings.TrimPrefix(filepath.Base(m), "seg_"), ".ts")
		if n, err := strconv.Atoi(base); err == nil && n+1 > next {
			next = n + 1
		}
	}
	return next
}

// DirSize sums the size of regular files in dir.
func DirSize(dir string) int64 {
	var total int64
	entries, err := os.ReadDir(dir)
	if err != nil {
		return 0
	}
	for _, e := range entries {
		if info, err := e.Info(); err == nil && info.Mode().IsRegular() {
			total += info.Size()
		}
	}
	return total
}
