package main

// Wake-up self-heal for lock-screen / Doze / process-freeze deaths.
//
// Why this exists: after a long lock the tsubasa session's NAT mapping
// is gone, but the cached client still believes it is alive
// (StreamsAvailable stays true, OpenStream returns instantly, writes
// go nowhere), so user traffic hangs until a manual VPN toggle. The
// old paths only kicked the session when Doze suspend had actually
// been entered and exited through SuspendModule; if the process was
// frozen before the suspend callback ran, if Doze never engaged
// (OEM freezer instead), or if dozeSuspend was turned off, wake-up
// triggered nothing at all (onUpdateNetwork no-ops on the same Wi-Fi).
//
// Three independent triggers now converge on healWake, deduped:
//  1. Screen off >= 45s then SCREEN_ON / USER_PRESENT (Android JNI).
//  2. Doze/smart suspend resume (handleSuspend) marks + pre-dials.
//  3. A clock-gap watchdog: a 5s ticker that notices it was frozen
//     (monotonic gap) or the device slept (wall clock ran ahead of
//     monotonic, which pauses in suspend-to-RAM). This catches OEM
//     freezers that swallow broadcasts, and desktop sleep/resume.
//
// healWake closes stale tracked connections (apps reconnect at once
// instead of hanging on dead sockets, same net effect as the manual
// toggle users resorted to), drops idle outbounds, resets DNS, and
// pre-dials the currently selected tsubasa node(s) with retries so
// the session is already live when the user starts tapping.

import (
	"context"
	"fmt"
	"sort"
	"sync"
	"time"

	"github.com/metacubex/mihomo/adapter/outbound"
	"github.com/metacubex/mihomo/component/resolver"
	cProxy "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/log"
	"github.com/metacubex/mihomo/tunnel"
)

const (
	// Screen-off shorter than this keeps the session: NAT mappings
	// and keepalives normally survive, and killing live conns on
	// every glance at the lock screen would be worse than the cure.
	wakeHealMinScreenOff = 45 * time.Second
	// SCREEN_ON, USER_PRESENT, Doze-exit and the watchdog can all
	// fire within seconds of one unlock; only the first heals.
	wakeHealDedupe = 30 * time.Second

	wakeWatchdogInterval = 5 * time.Second
	// Ticker expected every 5s; a monotonic gap beyond this means
	// the process itself was frozen/not scheduled (OEM freezer).
	wakeWatchdogMonoGap = 20 * time.Second
	// Wall clock ahead of monotonic by this much means the device
	// slept (monotonic pauses in suspend) or the clock stepped.
	wakeWatchdogWallGap = 45 * time.Second

	// Total budget for one node's wake pre-dial (attempts+backoff
	// inside PrewarmWake). Wi-Fi often needs seconds after unlock.
	wakePrewarmBudget = 40 * time.Second
	// Cap pre-dialed nodes: selected chain(s) only, never the whole
	// profile (traffic/battery/server load).
	wakePrewarmMaxNodes = 4
)

var (
	wakeHealMu     sync.Mutex
	lastWakeHealAt time.Time
	screenOffAt    time.Time
	wakeWatchdogMu sync.Once
)

// handleScreenState records screen off/on from Android. A long
// screen-off followed by screen-on heals unconditionally: it does
// not depend on Doze having engaged or on the network changing.
func handleScreenState(on bool) {
	now := time.Now()
	wakeHealMu.Lock()
	if !on {
		if screenOffAt.IsZero() {
			screenOffAt = now
		}
		wakeHealMu.Unlock()
		return
	}
	offAt := screenOffAt
	screenOffAt = time.Time{}
	wakeHealMu.Unlock()
	if offAt.IsZero() {
		return
	}
	if off := now.Sub(offAt); off >= wakeHealMinScreenOff {
		healWake(fmt.Sprintf("screen-on after %s off", off.Round(time.Second)))
	}
}

// handleWakeHeal is the explicit unlock signal (USER_PRESENT). If
// SCREEN_ON was missed, the recorded screen-off still proves a long
// lock; if SCREEN_ON already healed, dedupe absorbs this. With no
// recorded screen-off it does not force a heal (short unlocks must
// not kill live conns); the watchdog covers frozen-process cases.
func handleWakeHeal(reason string) {
	now := time.Now()
	wakeHealMu.Lock()
	offAt := screenOffAt
	if !offAt.IsZero() {
		screenOffAt = time.Time{}
	}
	wakeHealMu.Unlock()
	if offAt.IsZero() {
		log.Infoln("[APP] Wake heal signal %q with no recorded screen-off, relying on watchdog/dedupe", reason)
		return
	}
	if off := now.Sub(offAt); off >= wakeHealMinScreenOff {
		healWake(fmt.Sprintf("%s after %s off", reason, off.Round(time.Second)))
	}
}

// markWakeHeal records that a resume path already healed, so the
// other triggers dedupe instead of re-killing the fresh session.
func markWakeHeal() {
	wakeHealMu.Lock()
	lastWakeHealAt = time.Now()
	wakeHealMu.Unlock()
}

// healWake runs one self-heal if running, not suspended, and not
// deduped. Returns whether it ran.
func healWake(reason string) bool {
	if !isInit || !isProxyRunning() {
		log.Infoln("[APP] Wake heal (%s) skipped: proxy not running", reason)
		return false
	}
	if isCoreSuspended() {
		log.Infoln("[APP] Wake heal (%s) skipped: core suspended, resume path will pre-dial", reason)
		return false
	}
	now := time.Now()
	wakeHealMu.Lock()
	if now.Sub(lastWakeHealAt) < wakeHealDedupe {
		wakeHealMu.Unlock()
		log.Infoln("[APP] Wake heal (%s) deduped (healed %s ago)", reason, now.Sub(lastWakeHealAt).Round(time.Second))
		return false
	}
	lastWakeHealAt = now
	wakeHealMu.Unlock()

	log.Infoln("[APP] Wake heal (%s): closing stale connections/idle outbounds, pre-dialing selected tsubasa", reason)
	closeConnections()
	closeIdleOutbounds(tunnel.Proxies(), tunnel.Providers())
	resolver.ResetConnection()
	prewarmSelectedAsync(reason)
	return true
}

// prewarmSelectedAsync pre-dials the tsubasa node(s) currently
// selected through proxy groups. Async: callers are broadcast/JNI
// paths that must not block on handshakes.
func prewarmSelectedAsync(reason string) {
	targets := collectSelectedPrewarmers(tunnel.Proxies())
	if len(targets) == 0 {
		log.Infoln("[APP] Wake heal (%s): no selected tsubasa node to pre-dial", reason)
		return
	}
	for name, prewarmer := range targets {
		go func(name string, prewarmer outbound.WakePrewarmer) {
			ctx, cancel := context.WithTimeout(context.Background(), wakePrewarmBudget)
			defer cancel()
			if err := prewarmer.PrewarmWake(ctx); err != nil {
				log.Warnln("[APP] Wake heal (%s): pre-dial %s failed: %v", reason, name, err)
			}
		}(name, prewarmer)
	}
}

// collectSelectedPrewarmers follows each group's Now() selection
// (recursively through nested groups) and collects leaf adapters
// that can pre-dial. Deduped by adapter, capped, deterministic.
func collectSelectedPrewarmers(proxies map[string]cProxy.Proxy) map[string]outbound.WakePrewarmer {
	found := map[string]outbound.WakePrewarmer{}
	seenAdapter := map[outbound.WakePrewarmer]bool{}
	var visit func(p cProxy.Proxy, depth int, seenGroups map[string]bool)
	visit = func(p cProxy.Proxy, depth int, seenGroups map[string]bool) {
		if p == nil || depth > 8 {
			return
		}
		if prewarmer, ok := p.Adapter().(outbound.WakePrewarmer); ok && !seenAdapter[prewarmer] {
			// autoClose/SingMux wrappers forward PrewarmWake and
			// report nil for non-tsubasa leaves; only collect
			// adapters whose type is actually tsubasa, otherwise
			// every selected node would count against the cap.
			if p.Type() == cProxy.Tsubasa {
				seenAdapter[prewarmer] = true
				found[p.Name()] = prewarmer
			}
		}
		_, group, ok := proxyGroupOf(p)
		if !ok || seenGroups[p.Name()] {
			return
		}
		seenGroups[p.Name()] = true
		now := group.Now()
		for _, member := range group.Proxies() {
			if member.Name() == now {
				visit(member, depth+1, seenGroups)
				return
			}
		}
	}
	for _, p := range proxies {
		if _, _, ok := proxyGroupOf(p); ok {
			visit(p, 0, map[string]bool{})
		}
	}
	if len(found) > wakePrewarmMaxNodes {
		names := make([]string, 0, len(found))
		for name := range found {
			names = append(names, name)
		}
		sort.Strings(names)
		log.Infoln("[APP] Wake heal: %d selected tsubasa nodes, pre-dialing first %d", len(found), wakePrewarmMaxNodes)
		for _, name := range names[wakePrewarmMaxNodes:] {
			delete(found, name)
		}
	}
	return found
}

// startWakeWatchdog launches the clock-gap watchdog once. It runs
// for the process lifetime; each tick is trivial and healWake
// itself checks running/suspended/dedupe, so idle cost is nil.
func startWakeWatchdog() {
	wakeWatchdogMu.Do(func() {
		go func() {
			ticker := time.NewTicker(wakeWatchdogInterval)
			defer ticker.Stop()
			prev := time.Now()
			for now := range ticker.C {
				mono := now.Sub(prev)
				wall := time.Duration(now.UnixNano() - prev.UnixNano())
				prev = now
				if reason, ok := clockGapReason(mono, wall); ok {
					healWake(reason)
				}
			}
		}()
	})
}

// clockGapReason decides whether one watchdog tick proves the
// process/device was away long enough for sessions to be dead.
func clockGapReason(mono, wall time.Duration) (string, bool) {
	if mono > wakeWatchdogMonoGap {
		return fmt.Sprintf("clock gap: process frozen/slept, ticker gap %s (wall %s)", mono.Round(time.Second), wall.Round(time.Second)), true
	}
	if wall-mono > wakeWatchdogWallGap {
		return fmt.Sprintf("clock gap: device slept, wall ran %s ahead of monotonic", (wall - mono).Round(time.Second)), true
	}
	return "", false
}
