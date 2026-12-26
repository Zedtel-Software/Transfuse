// Package comskip finds commercial breaks in a finished recording with Comskip and
// turns its EDL output into skip markers for the apps.
package comskip

import (
	"bufio"
	"context"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

// Detector runs ffmpeg + comskip.
type Detector struct {
	FFmpeg  string
	Comskip string
	INI     string // optional comskip.ini
	Timeout time.Duration
}

// Available reports whether the comskip binary can be found.
func (d Detector) Available() bool {
	if d.Comskip == "" {
		return false
	}
	_, err := exec.LookPath(d.Comskip)
	return err == nil
}

// workINI writes the ini Comskip runs with: output_edl=1 (Comskip writes no EDL by default)
// followed by the user's settings. Comskip reads each key's first occurrence (strstr), so
// ours wins even if the user's file says output_edl=0.
func (d Detector) workINI(work string) (string, error) {
	text := "[Main Settings]\noutput_edl=1\n"
	if d.INI != "" {
		user, err := os.ReadFile(d.INI)
		if err != nil {
			return "", fmt.Errorf("reading comskip ini: %w", err)
		}
		text += string(user)
	}
	path := filepath.Join(work, "comskip.ini")
	return path, os.WriteFile(path, []byte(text), 0o644)
}

// Detect joins the recording's HLS segments into one file, runs Comskip on it and
// returns the commercial segments. The temporary files are removed afterwards.
func (d Detector) Detect(ctx context.Context, dir string) ([]store.Segment, error) {
	timeout := d.Timeout
	if timeout <= 0 {
		timeout = 2 * time.Hour
	}
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()

	work, err := os.MkdirTemp(dir, ".comskip-")
	if err != nil {
		return nil, err
	}
	defer os.RemoveAll(work)

	joined := filepath.Join(work, "recording.ts")
	join := exec.CommandContext(ctx, d.FFmpeg, "-hide_banner", "-loglevel", "error", "-y",
		"-allowed_extensions", "ALL", "-i", filepath.Join(dir, "index.m3u8"), "-map", "0", "-c", "copy", joined)
	if out, err := join.CombinedOutput(); err != nil {
		return nil, fmt.Errorf("joining segments: %v: %s", err, strings.TrimSpace(string(out)))
	}

	ini, err := d.workINI(work)
	if err != nil {
		return nil, err
	}
	args := []string{"--output=" + work, "--ini=" + ini, joined}
	cmd := exec.CommandContext(ctx, d.Comskip, args...)
	out, err := cmd.CombinedOutput()
	// Comskip exits 1 when it found no commercials; only fail when there is no EDL at all.
	edl := filepath.Join(work, "recording.edl")
	f, openErr := os.Open(edl)
	if openErr != nil {
		if err != nil {
			return nil, fmt.Errorf("comskip: %v: %s", err, tail(string(out), 400))
		}
		return nil, nil
	}
	defer f.Close()
	return ParseEDL(f)
}

// ParseEDL reads MPlayer EDL lines ("start end action") in seconds.
// Action 0 (cut) and 3 (commercial break) are treated as commercials.
func ParseEDL(r io.Reader) ([]store.Segment, error) {
	var out []store.Segment
	scanner := bufio.NewScanner(r)
	for scanner.Scan() {
		fields := strings.Fields(scanner.Text())
		if len(fields) < 2 {
			continue
		}
		start, err1 := strconv.ParseFloat(fields[0], 64)
		end, err2 := strconv.ParseFloat(fields[1], 64)
		if err1 != nil || err2 != nil || end <= start {
			continue
		}
		if len(fields) >= 3 {
			if action := fields[2]; action != "0" && action != "3" {
				continue
			}
		}
		out = append(out, store.Segment{Kind: "commercial", Start: start, End: end})
	}
	return out, scanner.Err()
}

func tail(s string, n int) string {
	s = strings.TrimSpace(s)
	if len(s) > n {
		return s[len(s)-n:]
	}
	return s
}
