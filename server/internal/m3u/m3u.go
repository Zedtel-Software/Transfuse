// Package m3u parses extended M3U / M3U8 channel playlists (IPTV).
package m3u

import (
	"bufio"
	"crypto/sha1"
	"encoding/hex"
	"fmt"
	"io"
	"regexp"
	"strings"

	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

var attrRE = regexp.MustCompile(`([A-Za-z0-9_-]+)="([^"]*)"`)

// Parse reads an extended M3U playlist into channels. Entries without a URL are skipped.
func Parse(r io.Reader) ([]store.Channel, error) {
	scanner := bufio.NewScanner(r)
	scanner.Buffer(make([]byte, 0, 64*1024), 4*1024*1024)

	var (
		channels []store.Channel
		pending  *store.Channel
		seen     = map[string]int{}
		lineNo   int
		sawHead  bool
	)
	for scanner.Scan() {
		lineNo++
		line := strings.TrimSpace(strings.TrimPrefix(scanner.Text(), "\ufeff"))
		switch {
		case line == "":
			continue
		case strings.HasPrefix(line, "#EXTM3U"):
			sawHead = true
		case strings.HasPrefix(line, "#EXTINF:"):
			c := parseExtinf(line)
			pending = &c
		case strings.HasPrefix(line, "#EXTGRP:"):
			if pending != nil && pending.Group == "" {
				pending.Group = strings.TrimSpace(strings.TrimPrefix(line, "#EXTGRP:"))
			}
		case strings.HasPrefix(line, "#"):
			continue // other directives (#EXTVLCOPT, comments)
		default:
			c := store.Channel{Name: line}
			if pending != nil {
				c = *pending
			}
			c.StreamURL = line
			if c.Name == "" {
				c.Name = fmt.Sprintf("Channel %d", len(channels)+1)
			}
			c.ID = channelID(c)
			if n := seen[c.ID]; n > 0 {
				c.ID = fmt.Sprintf("%s-%d", c.ID, n)
			}
			seen[channelID(c)]++
			channels = append(channels, c)
			pending = nil
		}
	}
	if err := scanner.Err(); err != nil {
		return nil, err
	}
	if !sawHead && len(channels) == 0 {
		return nil, fmt.Errorf("not an M3U playlist")
	}
	return channels, nil
}

func parseExtinf(line string) store.Channel {
	body := strings.TrimPrefix(line, "#EXTINF:")
	// The display name follows the last comma that is outside quotes.
	name := ""
	inQuote := false
	split := -1
	for i, r := range body {
		switch r {
		case '"':
			inQuote = !inQuote
		case ',':
			if !inQuote {
				split = i
			}
		}
	}
	attrs := body
	if split >= 0 {
		name = strings.TrimSpace(body[split+1:])
		attrs = body[:split]
	}
	c := store.Channel{Name: name}
	for _, m := range attrRE.FindAllStringSubmatch(attrs, -1) {
		key, value := strings.ToLower(m[1]), strings.TrimSpace(m[2])
		switch key {
		case "tvg-id":
			c.TVGID = value
		case "tvg-name":
			if c.Name == "" {
				c.Name = value
			}
		case "tvg-logo":
			c.Logo = value
		case "group-title":
			c.Group = value
		case "tvg-chno", "channel-number", "tvg-num":
			c.Number = value
		}
	}
	return c
}

// channelID is stable across re-imports so recordings keep pointing at the right channel.
func channelID(c store.Channel) string {
	key := c.TVGID
	if key == "" {
		key = c.Name + "|" + c.StreamURL
	}
	sum := sha1.Sum([]byte(key))
	return hex.EncodeToString(sum[:6])
}
