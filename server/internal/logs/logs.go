// Package logs keeps recent log lines in memory for the web admin and streams new ones.
package logs

import (
	"context"
	"fmt"
	"io"
	"log/slog"
	"regexp"
	"strings"
	"sync"
	"time"
)

// Entry is one log line.
type Entry struct {
	Seq     int64     `json:"seq"`
	Time    time.Time `json:"time"`
	Level   string    `json:"level"`
	Message string    `json:"message"`
}

// Buffer is a fixed-size ring of entries with live subscribers.
type Buffer struct {
	mu      sync.Mutex
	entries []Entry
	size    int
	seq     int64
	subs    map[chan Entry]struct{}
}

func NewBuffer(size int) *Buffer {
	return &Buffer{size: size, subs: map[chan Entry]struct{}{}}
}

var secretRE = regexp.MustCompile(`((?:token|password|access_token)=)[^&\s"]+`)

// Redact hides session tokens and passwords that appear in URLs.
func Redact(s string) string { return secretRE.ReplaceAllString(s, "${1}•••") }

func (b *Buffer) add(level, msg string) {
	b.mu.Lock()
	b.seq++
	e := Entry{Seq: b.seq, Time: time.Now(), Level: level, Message: Redact(msg)}
	b.entries = append(b.entries, e)
	if len(b.entries) > b.size {
		b.entries = b.entries[len(b.entries)-b.size:]
	}
	subs := make([]chan Entry, 0, len(b.subs))
	for c := range b.subs {
		subs = append(subs, c)
	}
	b.mu.Unlock()
	for _, c := range subs {
		select {
		case c <- e:
		default: // slow reader: drop rather than block logging
		}
	}
}

// Query returns entries at or above minLevel that contain text (case-insensitive).
func (b *Buffer) Query(minLevel, text string, limit int) []Entry {
	b.mu.Lock()
	defer b.mu.Unlock()
	want := levelRank(minLevel)
	text = strings.ToLower(text)
	var out []Entry
	for i := len(b.entries) - 1; i >= 0 && (limit <= 0 || len(out) < limit); i-- {
		e := b.entries[i]
		if levelRank(e.Level) < want {
			continue
		}
		if text != "" && !strings.Contains(strings.ToLower(e.Message), text) {
			continue
		}
		out = append(out, e)
	}
	for i, j := 0, len(out)-1; i < j; i, j = i+1, j-1 {
		out[i], out[j] = out[j], out[i]
	}
	return out
}

// Subscribe returns a channel of new entries; call the cancel func when done.
func (b *Buffer) Subscribe() (<-chan Entry, func()) {
	c := make(chan Entry, 64)
	b.mu.Lock()
	b.subs[c] = struct{}{}
	b.mu.Unlock()
	return c, func() {
		b.mu.Lock()
		delete(b.subs, c)
		b.mu.Unlock()
	}
}

func levelRank(level string) int {
	switch strings.ToUpper(level) {
	case "DEBUG":
		return 0
	case "", "INFO":
		return 1
	case "WARN", "WARNING":
		return 2
	case "ERROR":
		return 3
	}
	return 1
}

// Handler is a slog.Handler that writes text to w and records into the buffer.
type Handler struct {
	inner slog.Handler
	buf   *Buffer
	attrs []slog.Attr
	group string
}

func NewHandler(w io.Writer, buf *Buffer, level slog.Level) *Handler {
	return &Handler{inner: slog.NewTextHandler(w, &slog.HandlerOptions{Level: level, ReplaceAttr: func(_ []string, a slog.Attr) slog.Attr {
		if a.Value.Kind() == slog.KindString {
			a.Value = slog.StringValue(Redact(a.Value.String()))
		}
		return a
	}}), buf: buf}
}

func (h *Handler) Enabled(ctx context.Context, l slog.Level) bool { return h.inner.Enabled(ctx, l) }

func (h *Handler) Handle(ctx context.Context, r slog.Record) error {
	var sb strings.Builder
	sb.WriteString(r.Message)
	write := func(a slog.Attr) bool {
		key := a.Key
		if h.group != "" {
			key = h.group + "." + key
		}
		fmt.Fprintf(&sb, " %s=%v", key, a.Value.Any())
		return true
	}
	for _, a := range h.attrs {
		write(a)
	}
	r.Attrs(write)
	h.buf.add(r.Level.String(), sb.String())
	return h.inner.Handle(ctx, r)
}

func (h *Handler) WithAttrs(attrs []slog.Attr) slog.Handler {
	return &Handler{inner: h.inner.WithAttrs(attrs), buf: h.buf, attrs: append(append([]slog.Attr{}, h.attrs...), attrs...), group: h.group}
}

func (h *Handler) WithGroup(name string) slog.Handler {
	return &Handler{inner: h.inner.WithGroup(name), buf: h.buf, attrs: h.attrs, group: name}
}
