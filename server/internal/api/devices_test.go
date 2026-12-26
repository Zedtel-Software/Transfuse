package api

import (
	"net/http"
	"testing"
)

func TestDeviceRegistration(t *testing.T) {
	h := newHarness(t, "", 2)
	var dev struct {
		Token, Environment, Profile string
		Events                      []string
	}
	body := `{"token":"00FC13ADFF785122B4AD28809A3420982341241421348097878E577C991DE8F0","environment":"development","name":"Alex's iPhone","profile":"Alex","events":["finished","failed"]}`
	if resp := h.do("POST", "/api/v1/devices", body, &dev); resp.StatusCode != http.StatusOK {
		t.Fatalf("register = %d", resp.StatusCode)
	}
	if dev.Token != "00fc13adff785122b4ad28809a3420982341241421348097878e577c991de8f0" || dev.Environment != "development" || len(dev.Events) != 2 {
		t.Fatalf("device = %+v", dev)
	}
	// Registering again updates it.
	var updated struct {
		Token, Environment, Profile string
		Events                      []string
	}
	h.do("POST", "/api/v1/devices", `{"token":"00fc13adff785122b4ad28809a3420982341241421348097878e577c991de8f0","events":[]}`, &updated)
	if updated.Environment != "production" || len(updated.Events) != 0 || updated.Profile != "" {
		t.Fatalf("updated = %+v", updated)
	}
	var all []struct{ Token string }
	h.do("GET", "/api/v1/devices", "", &all)
	if len(all) != 1 {
		t.Fatalf("devices = %d", len(all))
	}

	for _, bad := range []string{
		`{"token":"not-hex"}`,
		`{"token":"00fc13adff785122","environment":"staging"}`,
		`{"token":"00fc13adff785122","events":["deleted"]}`,
	} {
		if resp := h.do("POST", "/api/v1/devices", bad, nil); resp.StatusCode != http.StatusBadRequest {
			t.Errorf("%s = %d", bad, resp.StatusCode)
		}
	}

	// This server has no APNs key: the test button says so.
	var e struct{ Error string }
	if resp := h.do("POST", "/api/v1/devices/00fc13adff785122b4ad28809a3420982341241421348097878e577c991de8f0/test", "", &e); resp.StatusCode != http.StatusBadGateway {
		t.Fatalf("test without push = %d %q", resp.StatusCode, e.Error)
	}
	var status struct{ PushNotifications bool }
	h.do("GET", "/api/v1/status", "", &status)
	if status.PushNotifications {
		t.Error("status should say push is off")
	}
	if resp := h.do("DELETE", "/api/v1/devices/00fc13adff785122b4ad28809a3420982341241421348097878e577c991de8f0", "", nil); resp.StatusCode != http.StatusNoContent {
		t.Fatalf("delete = %d", resp.StatusCode)
	}
}
