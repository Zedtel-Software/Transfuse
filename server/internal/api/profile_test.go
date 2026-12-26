package api

import (
	"net/http"
	"testing"
	"time"
)

func TestProfilesFilterRecordingsAndSeries(t *testing.T) {
	h := newHarness(t, "", 2)
	start := time.Now().Add(time.Hour).UTC().Format(time.RFC3339)
	for _, body := range []string{
		`{"title":"Alex's","streamUrl":"http://x/1","start":"` + start + `","durationSeconds":60,"profile":"Alex","force":true}`,
		`{"title":"Sam's","streamUrl":"http://x/2","start":"` + start + `","durationSeconds":60,"profile":"Sam","force":true}`,
		`{"title":"Shared","streamUrl":"http://x/3","start":"` + start + `","durationSeconds":60,"force":true}`,
	} {
		if resp := h.do("POST", "/api/v1/recordings", body, nil); resp.StatusCode != http.StatusCreated {
			t.Fatalf("schedule = %d", resp.StatusCode)
		}
	}
	titles := func(path string) map[string]bool {
		var out []struct{ Title, Profile string }
		h.do("GET", path, "", &out)
		m := map[string]bool{}
		for _, r := range out {
			m[r.Title] = true
		}
		return m
	}
	if all := titles("/api/v1/recordings"); len(all) != 3 {
		t.Fatalf("all = %v", all)
	}
	if alex := titles("/api/v1/recordings?profile=alex"); len(alex) != 2 || !alex["Alex's"] || !alex["Shared"] {
		t.Fatalf("alex = %v", alex)
	}

	// Move Sam's to everyone's.
	var recs []struct{ ID, Title string }
	h.do("GET", "/api/v1/recordings?profile=Sam", "", &recs)
	for _, r := range recs {
		if r.Title == "Sam's" {
			if resp := h.do("PATCH", "/api/v1/recordings/"+r.ID, `{"profile":""}`, nil); resp.StatusCode != http.StatusOK {
				t.Fatalf("patch = %d", resp.StatusCode)
			}
		}
	}
	if alex := titles("/api/v1/recordings?profile=Alex"); !alex["Sam's"] {
		t.Fatalf("moved recording should be everyone's: %v", alex)
	}

	series := `{"title":"Kids Club","streamUrl":"http://x/4","weekdays":[1],"startLocal":"08:00","durationSeconds":1800,"timeZone":"UTC","profile":"Mia","keepLatest":3}`
	var created struct {
		ID         string
		KeepLatest int
	}
	if resp := h.do("POST", "/api/v1/series", series, &created); resp.StatusCode != http.StatusCreated || created.KeepLatest != 3 {
		t.Fatalf("series = %d %+v", resp.StatusCode, created)
	}
	if mia := titles("/api/v1/series?profile=Mia"); !mia["Kids Club"] {
		t.Fatalf("mia's series = %v", mia)
	}
	if alex := titles("/api/v1/series?profile=Alex"); alex["Kids Club"] {
		t.Fatal("Alex shouldn't see Mia's series")
	}
	// Edit through the API: only the fields sent change.
	var edited struct {
		Title      string
		StartLocal string
		KeepLatest int
		Profile    string
	}
	if resp := h.do("PATCH", "/api/v1/series/"+created.ID, `{"startLocal":"09:15","keepLatest":0}`, &edited); resp.StatusCode != http.StatusOK {
		t.Fatalf("edit = %d", resp.StatusCode)
	}
	if edited.Title != "Kids Club" || edited.StartLocal != "09:15" || edited.KeepLatest != 0 || edited.Profile != "Mia" {
		t.Fatalf("edited = %+v", edited)
	}
	if resp := h.do("PATCH", "/api/v1/series/"+created.ID, `{"channelId":"missing"}`, nil); resp.StatusCode != http.StatusBadRequest {
		t.Fatalf("bad channel = %d", resp.StatusCode)
	}
}
