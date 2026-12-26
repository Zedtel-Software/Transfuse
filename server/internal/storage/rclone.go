package storage

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"regexp"
	"strings"
	"time"
)

// Field is one setting of a storage backend, for the apps' "add storage" forms.
type Field struct {
	Key         string   `json:"key"`
	Label       string   `json:"label"`
	Placeholder string   `json:"placeholder,omitempty"`
	Required    bool     `json:"required,omitempty"`
	Secret      bool     `json:"secret,omitempty"` // a password: obscured by rclone, never returned
	Options     []string `json:"options,omitempty"`
}

// Backend is an rclone storage type the server can set up by itself (no browser sign-in).
// Only these fields are passed to `rclone config create`: options that run commands or read
// local files are never accepted from the apps.
type Backend struct {
	Type        string  `json:"type"`
	Name        string  `json:"name"`
	Description string  `json:"description"`
	Fields      []Field `json:"fields"`
	// FolderHint describes the folder for this kind ("share/folder" for SMB).
	FolderHint string `json:"folderHint"`
}

// Backends are the kinds of network and cloud storage the apps can add.
var Backends = []Backend{
	{Type: "smb", Name: "SMB (Windows / NAS share)", Description: "A shared folder on a NAS, Mac or PC, reached over the network.",
		FolderHint: "share/Transfuse", Fields: []Field{
			{Key: "host", Label: "Server", Placeholder: "nas.local or 192.168.1.20", Required: true},
			{Key: "user", Label: "Username"},
			{Key: "pass", Label: "Password", Secret: true},
			{Key: "domain", Label: "Domain", Placeholder: "WORKGROUP"},
		}},
	{Type: "sftp", Name: "SFTP", Description: "Any computer or NAS you can sign in to with SSH.",
		FolderHint: "/volume1/Transfuse", Fields: []Field{
			{Key: "host", Label: "Server", Placeholder: "nas.local", Required: true},
			{Key: "port", Label: "Port", Placeholder: "22"},
			{Key: "user", Label: "Username", Required: true},
			{Key: "pass", Label: "Password", Secret: true},
		}},
	{Type: "webdav", Name: "WebDAV", Description: "Nextcloud, ownCloud, Synology, or any WebDAV server.",
		FolderHint: "Transfuse", Fields: []Field{
			{Key: "url", Label: "Address", Placeholder: "https://cloud.example.com/remote.php/dav/files/me", Required: true},
			{Key: "vendor", Label: "Server type", Options: []string{"nextcloud", "owncloud", "sharepoint", "other"}},
			{Key: "user", Label: "Username"},
			{Key: "pass", Label: "Password", Secret: true},
		}},
	{Type: "s3", Name: "S3-compatible", Description: "Amazon S3, Cloudflare R2, Wasabi, MinIO and other S3 services.",
		FolderHint: "bucket/Transfuse", Fields: []Field{
			{Key: "provider", Label: "Provider", Required: true,
				Options: []string{"AWS", "Cloudflare", "Wasabi", "Minio", "DigitalOcean", "Scaleway", "IDrive", "Storj", "Other"}},
			{Key: "access_key_id", Label: "Access key ID", Required: true},
			{Key: "secret_access_key", Label: "Secret access key", Required: true, Secret: true},
			{Key: "region", Label: "Region", Placeholder: "us-east-1"},
			{Key: "endpoint", Label: "Endpoint", Placeholder: "Needed for providers other than AWS"},
		}},
	{Type: "b2", Name: "Backblaze B2", Description: "Backblaze's own B2 API.",
		FolderHint: "bucket/Transfuse", Fields: []Field{
			{Key: "account", Label: "Key ID", Required: true},
			{Key: "key", Label: "Application key", Required: true, Secret: true},
		}},
	{Type: "ftp", Name: "FTP", Description: "An FTP server (FTPS with explicit TLS when it supports it).",
		FolderHint: "Transfuse", Fields: []Field{
			{Key: "host", Label: "Server", Required: true},
			{Key: "port", Label: "Port", Placeholder: "21"},
			{Key: "user", Label: "Username"},
			{Key: "pass", Label: "Password", Secret: true},
			{Key: "explicit_tls", Label: "Use TLS", Options: []string{"true", "false"}},
		}},
}

// BackendFor finds a backend by rclone type.
func BackendFor(kind string) (Backend, bool) {
	for _, b := range Backends {
		if b.Type == kind {
			return b, true
		}
	}
	return Backend{}, false
}

// RcloneInfo is what the apps need before adding cloud storage.
type RcloneInfo struct {
	Available bool      `json:"available"`
	Version   string    `json:"version,omitempty"`
	Remotes   []string  `json:"remotes"`
	Backends  []Backend `json:"backends"`
}

// Rclone reports whether rclone is installed and the remotes in its config.
func (m *Manager) RcloneInfo(ctx context.Context) RcloneInfo {
	info := RcloneInfo{Remotes: []string{}, Backends: Backends}
	out, err := m.run(ctx, 15*time.Second, "version")
	if err != nil {
		return info
	}
	info.Available = true
	info.Version = strings.TrimPrefix(strings.SplitN(out, "\n", 2)[0], "rclone ")
	if remotes, err := m.Remotes(ctx); err == nil {
		info.Remotes = remotes
	}
	return info
}

// Remotes lists the remotes in rclone's config (without the trailing colon).
func (m *Manager) Remotes(ctx context.Context) ([]string, error) {
	out, err := m.run(ctx, 15*time.Second, "listremotes")
	if err != nil {
		return nil, err
	}
	remotes := []string{}
	for _, line := range strings.Split(out, "\n") {
		if name := strings.TrimSuffix(strings.TrimSpace(line), ":"); name != "" {
			remotes = append(remotes, name)
		}
	}
	return remotes, nil
}

// CreateRemote writes a new rclone remote. Only the backend's own fields are accepted, and
// passwords are always obscured in rclone.conf.
func (m *Manager) CreateRemote(ctx context.Context, name, kind string, values map[string]string) error {
	backend, ok := BackendFor(kind)
	if !ok {
		return fmt.Errorf("unsupported storage type %q", kind)
	}
	args := []string{"config", "create", name, kind}
	known := map[string]Field{}
	for _, f := range backend.Fields {
		known[f.Key] = f
	}
	for key, value := range values {
		if _, ok := known[key]; !ok {
			return fmt.Errorf("%s storage has no setting %q", backend.Name, key)
		}
		if strings.ContainsAny(value, "\r\n") {
			return fmt.Errorf("%s can't contain line breaks", known[key].Label)
		}
	}
	for _, f := range backend.Fields {
		value := strings.TrimSpace(values[f.Key])
		if f.Secret {
			value = values[f.Key] // passwords keep their spaces
		}
		if value == "" {
			if f.Required {
				return fmt.Errorf("%s is required", f.Label)
			}
			continue
		}
		if len(f.Options) > 0 && !contains(f.Options, value) {
			return fmt.Errorf("%s must be one of %s", f.Label, strings.Join(f.Options, ", "))
		}
		args = append(args, f.Key+"="+value)
	}
	args = append(args, "--obscure", "--non-interactive")
	if _, err := m.run(ctx, 30*time.Second, args...); err != nil {
		return err
	}
	return nil
}

// DeleteRemote removes a remote the server created.
func (m *Manager) DeleteRemote(ctx context.Context, name string) error {
	_, err := m.run(ctx, 15*time.Second, "config", "delete", name)
	return err
}

// Check tries a target for real: the folder must exist on the server and take a file, or
// the rclone remote must accept the folder (created if needed). Free space is filled in
// where the remote reports it.
func (m *Manager) Check(ctx context.Context, t Target) Status {
	s := Status{Target: t}
	switch t.Kind {
	case KindLocal, KindPath:
		info, err := os.Stat(t.Path)
		switch {
		case err != nil:
			s.Error = fmt.Sprintf("%s isn't reachable from the server (is the share mounted?)", t.Path)
		case !info.IsDir():
			s.Error = t.Path + " isn't a folder"
		case !writable(t.Path):
			s.Error = "the server can't write to " + t.Path
		default:
			s = m.describe(t)
		}
	case KindRclone:
		if _, err := m.run(ctx, 90*time.Second, "mkdir", t.Path); err != nil {
			s.Error = err.Error()
			return s
		}
		s.Online = true
		remote, _, _ := strings.Cut(t.Path, ":")
		if out, err := m.run(ctx, 30*time.Second, "about", remote+":", "--json"); err == nil {
			var about struct {
				Total *uint64 `json:"total"`
				Free  *uint64 `json:"free"`
			}
			if json.Unmarshal([]byte(out), &about) == nil {
				if about.Total != nil {
					s.TotalBytes = *about.Total
				}
				if about.Free != nil {
					s.FreeBytes = *about.Free
				}
			}
		}
	}
	return s
}

// run runs rclone, returning its output; errors carry rclone's last message.
func (m *Manager) run(ctx context.Context, timeout time.Duration, args ...string) (string, error) {
	if _, err := exec.LookPath(m.rclone()); err != nil {
		return "", errors.New("rclone is not installed on the server")
	}
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	cmd := exec.CommandContext(ctx, m.rclone(), args...)
	var stderr strings.Builder
	cmd.Stderr = &stderr
	out, err := cmd.Output()
	if err != nil {
		if ctx.Err() != nil {
			return "", fmt.Errorf("rclone %s timed out", args[0])
		}
		return "", fmt.Errorf("rclone %s: %s", args[0], lastLine(stderr.String(), err.Error()))
	}
	return string(out), nil
}

var (
	logStamp   = regexp.MustCompile(`^\d{4}/\d{2}/\d{2} \d{2}:\d{2}:\d{2} (ERROR|NOTICE|INFO|CRITICAL)?\s*:?\s*`)
	fsCreation = regexp.MustCompile(`^Failed to create file system for "[^"]*": `)
)

// lastLine is rclone's final log line without its timestamp, level and "Failed to create
// file system" preamble.
func lastLine(text, fallback string) string {
	lines := strings.Split(strings.TrimSpace(text), "\n")
	line := strings.TrimSpace(lines[len(lines)-1])
	if line == "" {
		return fallback
	}
	line = logStamp.ReplaceAllString(line, "")
	if i := strings.Index(line, " : "); i >= 0 && i < 60 {
		line = line[i+3:] // "remote:path : message"
	}
	return fsCreation.ReplaceAllString(line, "")
}

func contains(list []string, v string) bool {
	for _, x := range list {
		if x == v {
			return true
		}
	}
	return false
}
