package m3u

import (
	"strings"
	"testing"
)

func TestParse(t *testing.T) {
	src := "\ufeff#EXTM3U x-tvg-url=\"http://example/epg.xml\"\n" +
		`#EXTINF:-1 tvg-id="apex.one" tvg-chno="2" tvg-logo="http://l/a.png" group-title="Drama",Apex One` + "\n" +
		"http://streams.example/apex.m3u8\n" +
		"\n" +
		`#EXTINF:-1 tvg-name="Lumen, Sports" group-title="Sports, Live",Lumen Sports` + "\n" +
		"#EXTVLCOPT:http-user-agent=Transfuse\n" +
		"http://streams.example/lumen.ts\n" +
		"#EXTINF:-1,\n" +
		"#EXTGRP:News\n" +
		"http://streams.example/vertex\n" +
		"http://streams.example/bare\n"

	channels, err := Parse(strings.NewReader(src))
	if err != nil {
		t.Fatal(err)
	}
	if len(channels) != 4 {
		t.Fatalf("got %d channels, want 4", len(channels))
	}
	a := channels[0]
	if a.Name != "Apex One" || a.TVGID != "apex.one" || a.Number != "2" || a.Group != "Drama" || a.Logo != "http://l/a.png" {
		t.Errorf("first channel = %+v", a)
	}
	if a.StreamURL != "http://streams.example/apex.m3u8" {
		t.Errorf("url = %q", a.StreamURL)
	}
	if b := channels[1]; b.Name != "Lumen Sports" || b.Group != "Sports, Live" {
		t.Errorf("quoted commas: %+v", b)
	}
	if c := channels[2]; c.Group != "News" || c.Name == "" {
		t.Errorf("EXTGRP / default name: %+v", c)
	}
	if d := channels[3]; d.Name != "http://streams.example/bare" {
		t.Errorf("bare url entry: %+v", d)
	}

	again, _ := Parse(strings.NewReader(src))
	for i := range channels {
		if channels[i].ID != again[i].ID {
			t.Errorf("ids not stable across imports: %s vs %s", channels[i].ID, again[i].ID)
		}
	}
}

func TestParseRejectsNonPlaylist(t *testing.T) {
	if _, err := Parse(strings.NewReader("")); err == nil {
		t.Error("empty input should fail")
	}
}

func TestDuplicateIDs(t *testing.T) {
	src := "#EXTM3U\n#EXTINF:-1,Same\nhttp://a\n#EXTINF:-1,Same\nhttp://a\n"
	channels, err := Parse(strings.NewReader(src))
	if err != nil {
		t.Fatal(err)
	}
	if channels[0].ID == channels[1].ID {
		t.Error("duplicate entries must get distinct ids")
	}
}
