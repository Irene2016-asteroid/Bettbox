package outbound

// tsubasa outbound: native streams client (github.com/AFK-in-RL/tsubasa/relay)
// embedded in the mihomo core. TCP goes over relay streams (OpenStream),
// UDP over datagram flows (OpenUDP). The wire sockets are opened by the
// relay client itself; on Android they must bypass the VPN tunnel, which is
// what relay.Config.Control is for: it has the same signature as
// dialer.DefaultSocketHook, the hook lib_android.go installs to call
// VpnService.protect(fd). Passing it through is the whole anti-loop story
// for the UDP transport (faketcp does not route through Control, so this
// outbound only accepts udp/auto-with-udp semantics for now).

import (
	"context"
	"fmt"
	"net"
	"net/netip"
	"strconv"
	"sync"
	"syscall"
	"time"

	"github.com/AFK-in-RL/tsubasa/crypto"
	"github.com/AFK-in-RL/tsubasa/relay"

	"github.com/metacubex/mihomo/component/dialer"
	"github.com/metacubex/mihomo/component/resolver"
	C "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/log"
	stdlog "log"
	"os"
)

type Tsubasa struct {
	*Base
	option *TsubasaOption

	mu     sync.Mutex
	client *relay.Client
	cancel context.CancelFunc
}

type TsubasaOption struct {
	BasicOption
	Name     string `proxy:"name"`
	Server   string `proxy:"server"`
	Port     int    `proxy:"port"`
	Password string `proxy:"password"`
	UDP      bool   `proxy:"udp,omitempty"`
	// Transport: "" / "udp" (default). "faketcp"/"auto" are rejected for
	// now: fake-TCP wire sockets do not pass through Config.Control, so on
	// Android they would loop into the tunnel.
	Transport  string `proxy:"transport,omitempty"`
	Obfs       *bool  `proxy:"obfs,omitempty"`
	ObfsPrefix string `proxy:"obfs-prefix,omitempty"`
	Look       string `proxy:"look,omitempty"`
	LookName   string `proxy:"look-name,omitempty"`
	FEC        *bool  `proxy:"fec,omitempty"`
	HARQ       *bool  `proxy:"harq,omitempty"`
	Streams    *bool  `proxy:"streams,omitempty"`
	Paths      int    `proxy:"paths,omitempty"`
	MTU        int    `proxy:"mtu,omitempty"`
	Window     string `proxy:"window,omitempty"`
	Policy     string `proxy:"policy,omitempty"`
}

func boolOr(p *bool, def bool) bool {
	if p == nil {
		return def
	}
	return *p
}

// noopPacketIO is the application side of a streams-only client: no TUN, no
// packet forwarding, streams/datagrams only. ReadPacket parks until woken.
type noopPacketIO struct {
	wake chan struct{}
	once sync.Once
}

func newNoopPacketIO() *noopPacketIO {
	return &noopPacketIO{wake: make(chan struct{}, 1)}
}

func (n *noopPacketIO) ReadPacket() ([]byte, error) {
	select {
	case <-n.wake:
		return nil, relay.ErrNoPacket
	case <-time.After(30 * time.Second):
		return nil, relay.ErrNoPacket
	}
}

func (n *noopPacketIO) WritePacket(pkt []byte) error { return nil }

func (n *noopPacketIO) Close() error {
	n.once.Do(func() { close(n.wake) })
	return nil
}

func (n *noopPacketIO) WakeRead() {
	select {
	case n.wake <- struct{}{}:
	default:
	}
}

func (t *Tsubasa) startLocked(ctx context.Context) (*relay.Client, error) {
	if t.client != nil {
		return t.client, nil
	}
	opt := t.option

	serverIP, err := netip.ParseAddr(opt.Server)
	if err != nil {
		serverIP, err = resolveIPWithResolver(ctx, opt.Server, t.prefer, resolver.ProxyServerHostResolver)
		if err != nil {
			return nil, fmt.Errorf("tsubasa %s: resolve server: %w", opt.Name, err)
		}
	}
	server := &net.UDPAddr{IP: serverIP.AsSlice(), Port: opt.Port}

	paths := opt.Paths
	if paths <= 0 {
		paths = 4
	}
	winStr := opt.Window
	if winStr == "" {
		winStr = "auto"
	}
	win, err := relay.ParseWindowIPTotal(winStr)
	if err != nil {
		return nil, fmt.Errorf("tsubasa %s: window: %w", opt.Name, err)
	}
	polStr := opt.Policy
	if polStr == "" {
		polStr = "auto"
	}
	pol, err := relay.ParsePolicy(polStr)
	if err != nil {
		return nil, fmt.Errorf("tsubasa %s: policy: %w", opt.Name, err)
	}
	mtu := opt.MTU
	if mtu <= 0 {
		mtu = 1452
	}
	cfg := relay.Config{
		PSK:        crypto.DerivePSK(opt.Password),
		Win:        win,
		MaxWire:    mtu,
		Policy:     pol,
		Calibrate:  true,
		FEC:        relay.FECConfig{Enabled: boolOr(opt.FEC, true), HARQ: boolOr(opt.HARQ, true)},
		Obfs:       boolOr(opt.Obfs, false),
		ObfsPrefix: opt.ObfsPrefix,
		Look:       opt.Look,
		LookName:   opt.LookName,
		Transport:  "udp",
		Paths:      paths,
		Logger:     stdlog.New(os.Stderr, "[tsubasa-relay] ", stdlog.LstdFlags),
		OnSession: func(server string, streams bool) {
			log.Infoln("[Tsubasa] %s session with %s streams=%v", opt.Name, server, streams)
		},
	}
	// Android anti-loop: DefaultSocketHook is VpnService.protect on Android,
	// nil on desktop. relay calls Control on every wire socket it opens.
	if hook := dialer.DefaultSocketHook; hook != nil {
		cfg.Control = func(network, address string, c syscall.RawConn) error {
			return hook(network, address, c)
		}
	}
	if err := cfg.Validate(); err != nil {
		return nil, fmt.Errorf("tsubasa %s: %w", opt.Name, err)
	}

	client := relay.NewPacketClient(newNoopPacketIO(), []*net.UDPAddr{server}, cfg, 15*time.Second)
	runCtx, cancel := context.WithCancel(context.Background())
	// Start blocks until the first session is made; run it aside so a dead
	// server surfaces as waitStreams timeout instead of a hung DialContext.
	go func() {
		if err := client.Start(runCtx); err != nil {
			log.Warnln("[Tsubasa] %s start: %v", opt.Name, err)
		}
	}()
	t.client = client
	t.cancel = cancel
	return client, nil
}

// waitStreams blocks until the session carries streams or ctx/timeout hits.
func (t *Tsubasa) waitStreams(ctx context.Context, client *relay.Client) error {
	deadline := time.Now().Add(20 * time.Second)
	for {
		if client.StreamsAvailable() {
			return nil
		}
		if time.Now().After(deadline) {
			return fmt.Errorf("tsubasa %s: session not established within 20s (server unreachable or password/params mismatch)", t.option.Name)
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(100 * time.Millisecond):
		}
	}
}

func (t *Tsubasa) DialContext(ctx context.Context, metadata *C.Metadata) (C.Conn, error) {
	t.mu.Lock()
	client, err := t.startLocked(ctx)
	t.mu.Unlock()
	if err != nil {
		return nil, err
	}
	if err := t.waitStreams(ctx, client); err != nil {
		return nil, err
	}
	conn, err := client.OpenStream(metadata.RemoteAddress())
	if err != nil {
		return nil, fmt.Errorf("tsubasa %s: open stream to %s: %w", t.option.Name, metadata.RemoteAddress(), err)
	}
	return NewConn(conn, t), nil
}

func (t *Tsubasa) ListenPacketContext(ctx context.Context, metadata *C.Metadata) (C.PacketConn, error) {
	if err := t.ResolveUDP(ctx, metadata); err != nil {
		return nil, err
	}
	t.mu.Lock()
	client, err := t.startLocked(ctx)
	t.mu.Unlock()
	if err != nil {
		return nil, err
	}
	if err := t.waitStreams(ctx, client); err != nil {
		return nil, err
	}
	flow, err := client.OpenUDP(metadata.RemoteAddress())
	if err != nil {
		return nil, fmt.Errorf("tsubasa %s: open udp to %s: %w", t.option.Name, metadata.RemoteAddress(), err)
	}
	return NewPacketConn(&tsubasaPacketConn{flow: flow, remote: metadata.UDPAddr()}, t), nil
}

type tsubasaPacketConn struct {
	flow   relay.DatagramFlow
	remote *net.UDPAddr
}

func (p *tsubasaPacketConn) ReadFrom(b []byte) (int, net.Addr, error) {
	pkt, err := p.flow.ReadDatagram()
	if err != nil {
		return 0, nil, err
	}
	return copy(b, pkt), p.remote, nil
}

func (p *tsubasaPacketConn) WriteTo(b []byte, addr net.Addr) (int, error) {
	if err := p.flow.SendDatagram(b); err != nil {
		return 0, err
	}
	return len(b), nil
}

func (p *tsubasaPacketConn) Close() error                       { return p.flow.Close() }
func (p *tsubasaPacketConn) LocalAddr() net.Addr                { return &net.UDPAddr{} }
func (p *tsubasaPacketConn) SetDeadline(t time.Time) error      { return p.flow.SetReadDeadline(t) }
func (p *tsubasaPacketConn) SetReadDeadline(t time.Time) error  { return p.flow.SetReadDeadline(t) }
func (p *tsubasaPacketConn) SetWriteDeadline(t time.Time) error { return nil }

func (t *Tsubasa) Close() error {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.cancel != nil {
		t.cancel()
		t.cancel = nil
		t.client = nil
	}
	return nil
}

func NewTsubasa(option TsubasaOption) (*Tsubasa, error) {
	if option.Server == "" || option.Port <= 0 || option.Port > 0xffff {
		return nil, fmt.Errorf("tsubasa %s requires a valid server and port", option.Name)
	}
	if option.Password == "" {
		return nil, fmt.Errorf("tsubasa %s requires a password", option.Name)
	}
	switch option.Transport {
	case "", "udp":
	default:
		return nil, fmt.Errorf("tsubasa %s: transport %q not supported yet (udp only; faketcp wire sockets bypass Android protect)", option.Name, option.Transport)
	}
	if option.Streams != nil && !*option.Streams {
		return nil, fmt.Errorf("tsubasa %s: streams=false not supported (this outbound is streams-only, no TUN packet mode)", option.Name)
	}
	addr := net.JoinHostPort(option.Server, strconv.Itoa(option.Port))
	return &Tsubasa{
		Base: NewBase(BaseOption{
			Name:         option.Name,
			Addr:         addr,
			Type:         C.Tsubasa,
			ProviderName: option.ProviderName,
			UDP:          option.UDP,
			TFO:          option.TFO,
			MPTCP:        option.MPTCP,
			Interface:    option.Interface,
			RoutingMark:  option.RoutingMark,
			Prefer:       option.IPVersion,
		}),
		option: &option,
	}, nil
}
