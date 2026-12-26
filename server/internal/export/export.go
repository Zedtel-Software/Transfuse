// Package export turns a recording's HLS segments into a single downloadable file.
package export

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

// Formats are the export formats the apps offer (design: MP4 · Original, MKV, 720p).
var Formats = map[string]string{
	"mp4":  "MP4 · Original",
	"mkv":  "MKV",
	"720p": "720p (H.264)",
}

// Extension for a format.
func Extension(format string) string {
	if format == "mkv" {
		return ".mkv"
	}
	return ".mp4"
}

// Args builds the ffmpeg command for an export.
func Args(playlist, out, format string) ([]string, error) {
	base := []string{"-hide_banner", "-loglevel", "error", "-y", "-allowed_extensions", "ALL", "-i", playlist, "-map", "0:v?", "-map", "0:a?"}
	switch format {
	case "mp4":
		return append(base, "-c", "copy", "-bsf:a", "aac_adtstoasc", "-movflags", "+faststart", out), nil
	case "mkv":
		return append(base, "-c", "copy", out), nil
	case "720p":
		return append(base, "-vf", "scale=-2:'min(720,ih)'", "-c:v", "libx264", "-preset", "veryfast", "-crf", "21",
			"-c:a", "aac", "-b:a", "160k", "-movflags", "+faststart", out), nil
	}
	return nil, fmt.Errorf("unknown format %q", format)
}

// Run writes the export to out (via a temporary file, renamed when complete).
func Run(ctx context.Context, ffmpeg, recordingDir, out, format string) error {
	tmp := out + ".part" + Extension(format)
	args, err := Args(filepath.Join(recordingDir, "index.m3u8"), tmp, format)
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(out), 0o755); err != nil {
		return err
	}
	cmd := exec.CommandContext(ctx, ffmpeg, args...)
	if output, err := cmd.CombinedOutput(); err != nil {
		os.Remove(tmp)
		return fmt.Errorf("ffmpeg: %v: %s", err, strings.TrimSpace(string(output)))
	}
	return os.Rename(tmp, out)
}
