package outbound

import (
	"context"
	"errors"
	"net"
	"testing"
	"time"

	"github.com/AFK-in-RL/tsubasa/relay"
)

func fakeTsubasa(t *testing.T) (*Tsubasa, *relay.Client, *bool) {
	t.Helper()
	out, err := NewTsubasa(TsubasaOption{Name: "t", Server: "127.0.0.1", Port: 15300, Password: "x"})
	if err != nil {
		t.Fatal(err)
	}
	client := relay.NewPacketClient(newNoopPacketIO(), []*net.UDPAddr{{IP: net.IPv4(127, 0, 0, 1), Port: 15300}}, relay.Config{}, time.Second)
	cancelled := false
	out.client = client
	out.cancel = func() { cancelled = true }
	out.createdAt = time.Now()
	return out, client, &cancelled
}

func TestTsubasaInvalidatePointerChecked(t *testing.T) {
	out, client, cancelled := fakeTsubasa(t)
	other := relay.NewPacketClient(newNoopPacketIO(), nil, relay.Config{}, time.Second)
	out.invalidate(other) // stale pointer: must not drop current
	if out.client != client || *cancelled {
		t.Fatal("invalidate with stale pointer dropped current client")
	}
	out.invalidate(client)
	if out.client != nil || !*cancelled {
		t.Fatal("invalidate did not drop and cancel current client")
	}
}

func TestTsubasaCloseIdleDropsSession(t *testing.T) {
	out, _, cancelled := fakeTsubasa(t)
	out.idle.acquire() // active conn: idle-only close would no-op, force must not
	out.CloseIdle()
	if out.client != nil || !*cancelled {
		t.Fatal("CloseIdle did not force-drop the cached session")
	}
	var _ IdleCloser = out
}

func TestTsubasaWithRetryOnce(t *testing.T) {
	out, client, _ := fakeTsubasa(t)
	attempts := 0
	err := out.withRetry(context.Background(), func() (bool, error) {
		attempts++
		if attempts == 1 {
			return true, errors.New("dead session")
		}
		return false, nil
	})
	if err != nil || attempts != 2 {
		t.Fatalf("retry: err=%v attempts=%d", err, attempts)
	}
	if out.client == client {
		t.Fatal("withRetry did not invalidate the dead client before retrying")
	}

	// Non-retryable failures are not retried.
	attempts = 0
	err = out.withRetry(context.Background(), func() (bool, error) {
		attempts++
		return false, errors.New("unreachable")
	})
	if err == nil || attempts != 1 {
		t.Fatalf("non-retryable: err=%v attempts=%d", err, attempts)
	}

	// Retryable twice still stops after one retry (no storm).
	attempts = 0
	err = out.withRetry(context.Background(), func() (bool, error) {
		attempts++
		return true, errors.New("still dead")
	})
	if err == nil || attempts != 2 {
		t.Fatalf("retry cap: err=%v attempts=%d", err, attempts)
	}
}

func TestTsubasaClientAge(t *testing.T) {
	out, client, _ := fakeTsubasa(t)
	out.createdAt = time.Now().Add(-time.Minute)
	if out.clientAge(client) <= staleAfter {
		t.Fatal("old client not reported stale")
	}
	other := relay.NewPacketClient(newNoopPacketIO(), nil, relay.Config{}, time.Second)
	if out.clientAge(other) != 0 {
		t.Fatal("unknown client age must be 0 (not retryable)")
	}
}

func TestTsubasaObfsForms(t *testing.T) {
	for in, want := range map[string][2]any{"true": {true, ""}, "tls": {true, "tls"}, "none": {true, "none"}, "false": {false, ""}} {
		var o tsubasaObfs
		if err := o.UnmarshalText([]byte(in)); err != nil {
			t.Fatal(in, err)
		}
		if o.Enabled != want[0] || o.Prefix != want[1] {
			t.Fatalf("%s: got %+v", in, o)
		}
	}
	var o tsubasaObfs
	if err := o.UnmarshalText([]byte("bogus")); err == nil {
		t.Fatal("bogus obfs accepted")
	}
}

func TestNewTsubasaValidation(t *testing.T) {
	base := TsubasaOption{Name: "t", Server: "127.0.0.1", Port: 15300, Password: "x"}
	if _, err := NewTsubasa(base); err != nil {
		t.Fatal(err)
	}
	for _, mut := range []func(*TsubasaOption){
		func(o *TsubasaOption) { o.Password = "" },
		func(o *TsubasaOption) { o.Transport = "faketcp" },
		func(o *TsubasaOption) { o.Paths = 99 },
		func(o *TsubasaOption) { o.Look = "tls" },
		func(o *TsubasaOption) { o.ObfsPrefix = "bogus" },
	} {
		o := base
		mut(&o)
		if _, err := NewTsubasa(o); err == nil {
			t.Fatalf("invalid option accepted: %+v", o)
		}
	}
}
