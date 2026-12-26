package auth

import (
	"errors"
	"testing"
	"time"

	"github.com/Zedtel-Software/transfuse/server/internal/store"
)

func TestLoginSessionsAndPasswordChange(t *testing.T) {
	dir := t.TempDir()
	st, _ := store.Open(dir)
	a := New("hunter2", st)
	if _, err := a.Login("nope", "test", "1.2.3.4"); !errors.Is(err, ErrWrongPassword) {
		t.Fatalf("err = %v", err)
	}
	s, err := a.Login("hunter2", "test", "1.2.3.4")
	if err != nil {
		t.Fatal(err)
	}
	if !a.Valid(s.Token) || a.Valid("") || a.Valid("bogus") {
		t.Error("token validation wrong")
	}

	// Sessions expire after 30 days.
	a.now = func() time.Time { return time.Now().Add(31 * 24 * time.Hour) }
	if a.Valid(s.Token) {
		t.Error("session should expire")
	}

	// Changing the password ends existing sessions.
	b := New("new-password", st)
	if b.Valid(s.Token) {
		t.Error("old password's session must not work")
	}

	open := New("", st)
	if !open.Valid("") {
		t.Error("open server accepts anyone")
	}
}

func TestRateLimit(t *testing.T) {
	st, _ := store.Open(t.TempDir())
	a := New("pw", st)
	now := time.Now()
	a.now = func() time.Time { return now }
	for i := 0; i < 5; i++ {
		a.Login("wrong", "", "9.9.9.9")
	}
	if _, err := a.Login("pw", "", "9.9.9.9"); !errors.Is(err, ErrRateLimited) {
		t.Fatalf("should be paused, got %v", err)
	}
	if _, err := a.Login("pw", "", "8.8.8.8"); err != nil {
		t.Errorf("other addresses unaffected: %v", err)
	}
	now = now.Add(61 * time.Second)
	if _, err := a.Login("pw", "", "9.9.9.9"); err != nil {
		t.Errorf("pause should lift after a minute: %v", err)
	}
}
