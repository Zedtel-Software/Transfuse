// Package store holds the server's data model and a small JSON-file database.
package store

import "time"

// Status of a recording.
type Status string

const (
	StatusScheduled Status = "scheduled"
	StatusRecording Status = "recording"
	StatusCompleted Status = "completed"
	StatusStopped   Status = "stopped" // stopped early by a user
	StatusFailed    Status = "failed"
	StatusCancelled Status = "cancelled" // cancelled before it started
)

// Finished reports whether the recording will never record again.
func (s Status) Finished() bool {
	return s == StatusCompleted || s == StatusStopped || s == StatusFailed || s == StatusCancelled
}

// Channel is a live channel imported from an M3U playlist or added by hand.
type Channel struct {
	ID        string `json:"id"`
	Number    string `json:"number,omitempty"`
	Name      string `json:"name"`
	Group     string `json:"group,omitempty"`
	Logo      string `json:"logo,omitempty"`
	TVGID     string `json:"tvgId,omitempty"`
	StreamURL string `json:"streamUrl"`
	Source    string `json:"source,omitempty"` // e.g. "m3u", "manual"
	// Exit is the VPN exit the stream is fetched through ("" = directly).
	Exit string `json:"exit,omitempty"`
}

// Exit kinds.
const (
	ExitWireGuard = "wireguard"
	ExitSOCKS5    = "socks5"
	ExitHTTP      = "http"
)

// Exit is a VPN location streams can be routed through: a WireGuard tunnel run inside the
// server, or a SOCKS5 / HTTP proxy (an OpenVPN location is a Gluetun container's proxy).
type Exit struct {
	ID      string `json:"id"`
	Name    string `json:"name"`
	Country string `json:"country,omitempty"` // ISO code shown in the apps, e.g. "US"
	Kind    string `json:"kind"`
	// WireGuard is a wg-quick config ([Interface] / [Peer]); it holds a private key.
	WireGuard string `json:"wireguard,omitempty"`
	// ProxyURL is socks5://[user:pass@]host:port or http://[user:pass@]host:port.
	ProxyURL  string    `json:"proxyUrl,omitempty"`
	CreatedAt time.Time `json:"createdAt"`
}

// Programme is one guide entry imported from XMLTV.
type Programme struct {
	ID          string    `json:"id"`
	ChannelID   string    `json:"channelId"`
	Title       string    `json:"title"`
	SubTitle    string    `json:"subTitle,omitempty"`
	Description string    `json:"description,omitempty"`
	Category    string    `json:"category,omitempty"`
	Episode     string    `json:"episode,omitempty"`
	Start       time.Time `json:"start"`
	Stop        time.Time `json:"stop"`
}

// Segment is a [Start, End) range in seconds from the start of a recording.
type Segment struct {
	Kind  string  `json:"kind"` // "commercial"
	Start float64 `json:"start"`
	End   float64 `json:"end"`
}

// Series is a recurring rule. The scheduler keeps one upcoming Recording per series.
type Series struct {
	ID              string         `json:"id"`
	Title           string         `json:"title"`
	ChannelID       string         `json:"channelId,omitempty"`
	StreamURL       string         `json:"streamUrl"`
	Weekdays        []time.Weekday `json:"weekdays"`   // 0 = Sunday
	StartLocal      string         `json:"startLocal"` // "HH:MM" in TimeZone
	DurationSeconds int            `json:"durationSeconds"`
	TimeZone        string         `json:"timeZone"` // IANA name from the device that scheduled it
	Target          string         `json:"target,omitempty"`
	Exit            string         `json:"exit,omitempty"` // when the series has no channel
	// Profile is whose series it is in the apps ("" = everyone's).
	Profile string `json:"profile,omitempty"`
	// KeepLatest keeps only this many finished episodes, deleting older ones (0 = all).
	KeepLatest int       `json:"keepLatest,omitempty"`
	CreatedAt  time.Time `json:"createdAt"`
	Cancelled  bool      `json:"cancelled,omitempty"`
}

// Recording is one scheduled, running or finished recording.
type Recording struct {
	ID          string `json:"id"`
	Title       string `json:"title"`
	ChannelID   string `json:"channelId,omitempty"`
	ChannelName string `json:"channelName,omitempty"`
	StreamURL   string `json:"streamUrl"`
	Exit        string `json:"exit,omitempty"` // used when the recording has no channel
	SeriesID    string `json:"seriesId,omitempty"`
	ProgrammeID string `json:"programmeId,omitempty"` // when scheduled from the guide
	// Profile is whose recording it is in the apps ("" = everyone's).
	Profile         string    `json:"profile,omitempty"`
	Description     string    `json:"description,omitempty"`
	Start           time.Time `json:"start"`
	DurationSeconds int       `json:"durationSeconds"`
	Status          Status    `json:"status"`
	Error           string    `json:"error,omitempty"`

	// Where the files live: Target is the storage target id, Dir is relative to it.
	Target string `json:"target"`
	Dir    string `json:"dir,omitempty"`

	CapturedSeconds float64 `json:"capturedSeconds"`
	Bytes           int64   `json:"bytes"`

	Commercials      []Segment `json:"commercials,omitempty"`
	CommercialStatus string    `json:"commercialStatus,omitempty"` // pending, running, done, failed, disabled
	UploadStatus     string    `json:"uploadStatus,omitempty"`     // for rclone targets

	CreatedAt time.Time  `json:"createdAt"`
	StartedAt *time.Time `json:"startedAt,omitempty"`
	EndedAt   *time.Time `json:"endedAt,omitempty"`
}

// End is the scheduled end time.
func (r Recording) End() time.Time {
	return r.Start.Add(time.Duration(r.DurationSeconds) * time.Second)
}

// Session is a signed-in client.
type Session struct {
	Token       string    `json:"token"`
	CreatedAt   time.Time `json:"createdAt"`
	PasswordTag string    `json:"passwordTag"` // sessions end when the password changes
	Client      string    `json:"client,omitempty"`
}

// Export is a single-file copy of a recording made for download.
type Export struct {
	ID          string    `json:"id"`
	RecordingID string    `json:"recordingId"`
	Format      string    `json:"format"` // mp4, mkv, 720p
	Status      string    `json:"status"` // queued, running, ready, failed
	Error       string    `json:"error,omitempty"`
	Path        string    `json:"-"`
	Bytes       int64     `json:"bytes"`
	CreatedAt   time.Time `json:"createdAt"`
}
