// Package xmltv parses XMLTV guide data.
package xmltv

import (
	"crypto/sha1"
	"encoding/hex"
	"encoding/xml"
	"fmt"
	"io"
	"strings"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

type document struct {
	Channels   []xChannel   `xml:"channel"`
	Programmes []xProgramme `xml:"programme"`
}

type xChannel struct {
	ID    string   `xml:"id,attr"`
	Names []string `xml:"display-name"`
}

type xProgramme struct {
	Start      string     `xml:"start,attr"`
	Stop       string     `xml:"stop,attr"`
	Channel    string     `xml:"channel,attr"`
	Titles     []string   `xml:"title"`
	SubTitles  []string   `xml:"sub-title"`
	Desc       []string   `xml:"desc"`
	Categories []string   `xml:"category"`
	Episodes   []xEpisode `xml:"episode-num"`
}

type xEpisode struct {
	System string `xml:"system,attr"`
	Value  string `xml:",chardata"`
}

// Guide is the parsed result. Programme.ChannelID holds the XMLTV channel id (tvg-id).
type Guide struct {
	ChannelNames map[string]string
	Programmes   []store.Programme
}

// Parse reads an XMLTV document.
func Parse(r io.Reader) (Guide, error) {
	var doc document
	dec := xml.NewDecoder(r)
	dec.Strict = false
	if err := dec.Decode(&doc); err != nil {
		return Guide{}, fmt.Errorf("xmltv: %w", err)
	}
	g := Guide{ChannelNames: map[string]string{}}
	for _, c := range doc.Channels {
		if len(c.Names) > 0 {
			g.ChannelNames[c.ID] = strings.TrimSpace(c.Names[0])
		}
	}
	for _, p := range doc.Programmes {
		start, err := ParseTime(p.Start)
		if err != nil {
			continue
		}
		stop, err := ParseTime(p.Stop)
		if err != nil || !stop.After(start) {
			stop = start.Add(30 * time.Minute)
		}
		prog := store.Programme{
			ChannelID:   p.Channel,
			Title:       first(p.Titles),
			SubTitle:    first(p.SubTitles),
			Description: first(p.Desc),
			Category:    first(p.Categories),
			Start:       start,
			Stop:        stop,
		}
		for _, e := range p.Episodes {
			if e.System == "onscreen" || prog.Episode == "" {
				prog.Episode = strings.TrimSpace(e.Value)
			}
		}
		sum := sha1.Sum([]byte(p.Channel + "|" + p.Start))
		prog.ID = hex.EncodeToString(sum[:8])
		g.Programmes = append(g.Programmes, prog)
	}
	return g, nil
}

// ParseTime reads XMLTV times like "20260710200000 +0000" (offset optional, UTC if missing).
func ParseTime(s string) (time.Time, error) {
	s = strings.TrimSpace(s)
	if s == "" {
		return time.Time{}, fmt.Errorf("empty time")
	}
	parts := strings.Fields(s)
	stamp := parts[0]
	layouts := []string{"20060102150405", "200601021504", "2006010215", "20060102"}
	for _, layout := range layouts {
		if len(stamp) < len(layout) {
			continue
		}
		t, err := time.Parse(layout, stamp[:len(layout)])
		if err != nil {
			continue
		}
		if len(parts) > 1 {
			if off, err := time.Parse("-0700", parts[1]); err == nil {
				_, seconds := off.Zone()
				t = time.Date(t.Year(), t.Month(), t.Day(), t.Hour(), t.Minute(), t.Second(), 0, time.FixedZone("", seconds))
			}
		}
		return t.UTC(), nil
	}
	return time.Time{}, fmt.Errorf("bad xmltv time %q", s)
}

func first(values []string) string {
	for _, v := range values {
		if v = strings.TrimSpace(v); v != "" {
			return v
		}
	}
	return ""
}
