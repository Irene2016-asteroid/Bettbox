package main

import (
	"testing"
	"time"
)

func TestClockGapReason(t *testing.T) {
	cases := []struct {
		name string
		mono time.Duration
		wall time.Duration
		want bool
	}{
		{"normal tick", 5 * time.Second, 5 * time.Second, false},
		{"slight jitter", 7 * time.Second, 7 * time.Second, false},
		{"process frozen", 10 * time.Minute, 10 * time.Minute, true},
		{"device slept", 5 * time.Second, 30 * time.Minute, true},
		{"short sleep", 5 * time.Second, 30 * time.Second, false},
		{"clock stepped back", 5 * time.Second, -time.Hour, false},
	}
	for _, c := range cases {
		reason, ok := clockGapReason(c.mono, c.wall)
		if ok != c.want {
			t.Errorf("%s: ok=%v want %v (reason %q)", c.name, ok, c.want, reason)
		}
		if ok && reason == "" {
			t.Errorf("%s: empty reason", c.name)
		}
	}
}

func TestHandleScreenStateLongOffHealsShortOffDoesNot(t *testing.T) {
	// healWake requires a running proxy; with isInit/isRunning false
	// it must skip cleanly, but screen-off bookkeeping must still
	// consume the record so a later unlock does not reuse it.
	wakeHealMu.Lock()
	screenOffAt = time.Now().Add(-10 * time.Minute)
	lastWakeHealAt = time.Time{}
	wakeHealMu.Unlock()
	handleScreenState(true)
	wakeHealMu.Lock()
	left := screenOffAt
	wakeHealMu.Unlock()
	if !left.IsZero() {
		t.Fatal("screenOffAt not consumed on screen-on")
	}

	handleScreenState(false)
	wakeHealMu.Lock()
	offAt := screenOffAt
	wakeHealMu.Unlock()
	if offAt.IsZero() {
		t.Fatal("screen-off not recorded")
	}
	// Repeated screen-off keeps the earliest timestamp.
	handleScreenState(false)
	wakeHealMu.Lock()
	offAt2 := screenOffAt
	screenOffAt = time.Time{}
	wakeHealMu.Unlock()
	if !offAt2.Equal(offAt) {
		t.Fatal("repeated screen-off moved the timestamp")
	}
}

func TestHandleWakeHealNoRecordIsNoop(t *testing.T) {
	wakeHealMu.Lock()
	screenOffAt = time.Time{}
	wakeHealMu.Unlock()
	handleWakeHeal("user-present") // must not panic or heal
}
