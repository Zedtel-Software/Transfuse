package xmltv

import (
	"strings"
	"testing"
	"time"
)

const sample = `<?xml version="1.0" encoding="UTF-8"?>
<tv>
  <channel id="apex.one"><display-name>Apex One</display-name></channel>
  <programme start="20260710200000 -0400" stop="20260710211500 -0400" channel="apex.one">
    <title lang="en">Midnight Frequency</title>
    <sub-title>Static Bloom</sub-title>
    <desc>A late-night radio host starts receiving broadcasts that haven't happened yet.</desc>
    <category>Drama</category>
    <episode-num system="xmltv_ns">2.0.</episode-num>
    <episode-num system="onscreen">S3E1</episode-num>
  </programme>
  <programme start="20260710211500" stop="bad" channel="apex.one"><title>The Signal</title></programme>
  <programme start="nonsense" channel="apex.one"><title>Skipped</title></programme>
</tv>`

func TestParse(t *testing.T) {
	g, err := Parse(strings.NewReader(sample))
	if err != nil {
		t.Fatal(err)
	}
	if g.ChannelNames["apex.one"] != "Apex One" {
		t.Errorf("channel names = %v", g.ChannelNames)
	}
	if len(g.Programmes) != 2 {
		t.Fatalf("got %d programmes, want 2", len(g.Programmes))
	}
	p := g.Programmes[0]
	if p.Title != "Midnight Frequency" || p.SubTitle != "Static Bloom" || p.Category != "Drama" || p.Episode != "S3E1" {
		t.Errorf("programme = %+v", p)
	}
	if want := time.Date(2026, 7, 11, 0, 0, 0, 0, time.UTC); !p.Start.Equal(want) {
		t.Errorf("start = %v, want %v (offset applied)", p.Start, want)
	}
	if p.Stop.Sub(p.Start) != 75*time.Minute {
		t.Errorf("duration = %v", p.Stop.Sub(p.Start))
	}
	if q := g.Programmes[1]; q.Stop.Sub(q.Start) != 30*time.Minute {
		t.Errorf("bad stop should default to 30 min, got %v", q.Stop.Sub(q.Start))
	}
	if g.Programmes[0].ID == g.Programmes[1].ID {
		t.Error("ids should differ")
	}
}

func TestParseTime(t *testing.T) {
	cases := map[string]time.Time{
		"20260710200000 +0000": time.Date(2026, 7, 10, 20, 0, 0, 0, time.UTC),
		"20260710200000 +0200": time.Date(2026, 7, 10, 18, 0, 0, 0, time.UTC),
		"202607102000":         time.Date(2026, 7, 10, 20, 0, 0, 0, time.UTC),
	}
	for in, want := range cases {
		got, err := ParseTime(in)
		if err != nil || !got.Equal(want) {
			t.Errorf("ParseTime(%q) = %v, %v; want %v", in, got, err, want)
		}
	}
}
