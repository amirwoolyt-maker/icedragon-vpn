//go:build with_gvisor

package profiles

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/tls"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/egress"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/hellosplit"
	"github.com/quic-go/quic-go"
	"github.com/quic-go/quic-go/http3"
	"github.com/quic-go/quic-go/quicvarint"
	"github.com/sagernet/gvisor/pkg/buffer"
	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/adapters/gonet"
	"github.com/sagernet/gvisor/pkg/tcpip/header"
	"github.com/sagernet/gvisor/pkg/tcpip/link/channel"
	"github.com/sagernet/gvisor/pkg/tcpip/network/ipv4"
	"github.com/sagernet/gvisor/pkg/tcpip/network/ipv6"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"
	"github.com/sagernet/sing-tun"
	M "github.com/sagernet/sing/common/metadata"
	"golang.org/x/net/dns/dnsmessage"
	"golang.org/x/net/http2"
	"golang.org/x/net/http2/hpack"
)

func mapMASQUEH2Host(host string) string {
	switch strings.TrimSpace(host) {
	case "", "162.159.198.1":
		return "162.159.198.2"
	case "162.159.199.1":
		return "162.159.199.2"
	default:
		return strings.TrimSpace(host)
	}
}

func startMASQUEEngine(ctx context.Context, p Profile, opts EngineOptions) (*Engine, error) {
	if p.MASQUE == nil {
		return nil, errors.New("profiles: missing MASQUE configuration")
	}
	tlsCfg, err := buildMASQUETLSConfig(p.MASQUE)
	if err != nil {
		return nil, err
	}

	server := p.Server
	port := p.Port
	if !isLoopbackServer(server) && !isCommonMASQUEPort(port) {
		port = defaultMASQUEPort
	}
	if p.Protocol == ProtoWARP || (!isLoopbackServer(server) && !strings.HasPrefix(server, "162.159.198.") && !strings.HasPrefix(server, "162.159.199.")) {
		if !isLoopbackServer(server) && !strings.HasPrefix(server, "162.159.198.") && !strings.HasPrefix(server, "162.159.199.") {
			server = defaultMASQUEHost
		}
	}
	dialTimeout := opts.DialTimeout
	if dialTimeout <= 0 {
		dialTimeout = 10 * time.Second
	}

	// Loopback unit tests run an HTTP/3 QUIC mock server directly.
	if isLoopbackServer(server) {
		return startMASQUEH3Engine(ctx, p, tlsCfg, net.JoinHostPort(server, fmt.Sprintf("%d", port)), dialTimeout)
	}

	// Real Cloudflare WARP MASQUE: race HTTP/2 (TCP/443 — bypasses UDP/QUIC blocks
	// on filtered ISPs, matching Mirrly usque-transport) alongside HTTP/3 (UDP/443).
	type raceRes struct {
		proto string
		eng   *Engine
		err   error
	}
	raceCtx, cancelRace := context.WithTimeout(ctx, dialTimeout)
	defer cancelRace()

	// ISP DPI resets unsplit ClientHellos as well as SNI/first-byte TCP segmentation
	// on Cloudflare MASQUE. Record-layer ClientHello splitting is RFC-compliant and
	// safe on unfiltered networks too, so always enable it for non-loopback H2.
	useSplit := !isLoopbackServer(server) || opts.TLSFragment || p.TLSFragment
	pEff := p
	pEff.Server = server
	pEff.Port = port
	ch := make(chan raceRes, 2)
	go func() {
		eng, err := startMASQUEH2Engine(raceCtx, pEff, tlsCfg, port, dialTimeout, useSplit)
		ch <- raceRes{proto: "h2", eng: eng, err: err}
	}()
	go func() {
		eng, err := startMASQUEH3Engine(raceCtx, pEff, tlsCfg, net.JoinHostPort(server, fmt.Sprintf("%d", port)), dialTimeout)
		ch <- raceRes{proto: "h3", eng: eng, err: err}
	}()

	var h2Err, h3Err error
	var winner *Engine
	for i := 0; i < 2; i++ {
		r := <-ch
		if r.err == nil && r.eng != nil {
			if winner == nil {
				winner = r.eng
				cancelRace()
			} else {
				_ = r.eng.Close()
			}
		} else if r.err != nil {
			if r.proto == "h2" {
				h2Err = r.err
				if errors.Is(r.err, errMASQUESPKIPinMismatch) {
					cancelRace()
				}
			} else {
				h3Err = r.err
			}
		}
	}
	if winner != nil {
		return winner, nil
	}
	// Prioritize the H2 (TCP/443) error because H3 frequently fails immediately
	// with ICMP unreachable on UDP-blocked ISPs, masking H2's real diagnostic.
	if h2Err != nil && h3Err != nil {
		return nil, fmt.Errorf("profiles: MASQUE H2 failed (%w); H3 failed (%v)", h2Err, h3Err)
	}
	if h2Err != nil {
		return nil, h2Err
	}
	return nil, h3Err
}

func initMASQUEStack(p Profile) (*channel.Endpoint, *stack.Stack, bool, bool, error) {
	return initGVisorL3Stack(p.MASQUE.MTU, p.MASQUE.LocalAddresses)
}

func initGVisorL3Stack(mtu uint32, localAddrs []string) (*channel.Endpoint, *stack.Stack, bool, bool, error) {
	if mtu == 0 {
		mtu = 1280
	}
	linkEp := channel.New(256, mtu, "")
	ipStack, err := tun.NewGVisorStack(linkEp)
	if err != nil {
		return nil, nil, false, false, fmt.Errorf("profiles: netstack: %w", err)
	}

	if len(localAddrs) == 0 {
		localAddrs = []string{"172.16.0.2/32"}
	}
	var hasV4, hasV6 bool
	var lastAddrErr string
	for _, rawAddr := range localAddrs {
		s := strings.TrimSpace(rawAddr)
		if !strings.Contains(s, "/") {
			if strings.Contains(s, ":") {
				s += "/128"
			} else {
				s += "/32"
			}
		}
		pref, err := netip.ParsePrefix(s)
		if err != nil {
			continue
		}
		protoAddr := tcpip.ProtocolAddress{
			AddressWithPrefix: tcpip.AddressWithPrefix{
				Address:   tun.AddressFromAddr(pref.Addr()),
				PrefixLen: pref.Bits(),
			},
		}
		isV4 := pref.Addr().Is4()
		if isV4 {
			protoAddr.Protocol = ipv4.ProtocolNumber
		} else {
			protoAddr.Protocol = ipv6.ProtocolNumber
		}
		if tErr := ipStack.AddProtocolAddress(tun.DefaultNIC, protoAddr, stack.AddressProperties{}); tErr != nil {
			lastAddrErr = fmt.Sprintf("%s: %s", s, tErr)
			continue
		}
		if isV4 {
			hasV4 = true
		} else {
			hasV6 = true
		}
	}
	if !hasV4 {
		pref := netip.MustParsePrefix("172.16.0.2/32")
		if tErr := ipStack.AddProtocolAddress(tun.DefaultNIC, tcpip.ProtocolAddress{
			Protocol: ipv4.ProtocolNumber,
			AddressWithPrefix: tcpip.AddressWithPrefix{
				Address:   tun.AddressFromAddr(pref.Addr()),
				PrefixLen: pref.Bits(),
			},
		}, stack.AddressProperties{}); tErr != nil {
			if !hasV6 {
				ipStack.Close()
				if lastAddrErr != "" {
					return nil, nil, false, false, fmt.Errorf("profiles: add tunnel IP address (%s; fallback 172.16.0.2/32: %s)", lastAddrErr, tErr)
				}
				return nil, nil, false, false, fmt.Errorf("profiles: add tunnel IPv4 address: %s", tErr)
			}
		} else {
			hasV4 = true
		}
	}
	return linkEp, ipStack, hasV4, hasV6, nil
}

type masqueH2Conn struct {
	tlsConn *tls.Conn
	fr      *http2.Framer
	writeMu sync.Mutex
	closed  atomic.Bool

	winMu            sync.Mutex
	winCond          *sync.Cond
	connSendWindow   int64
	streamSendWindow int64
	peerInitialWin   int64
	maxFrameSize     uint32
}

func newMasqueH2Conn(tlsConn *tls.Conn, fr *http2.Framer) *masqueH2Conn {
	c := &masqueH2Conn{
		tlsConn:          tlsConn,
		fr:               fr,
		connSendWindow:   65535,
		streamSendWindow: 65535,
		peerInitialWin:   65535,
		maxFrameSize:     16384,
	}
	c.winCond = sync.NewCond(&c.winMu)
	return c
}

const maxH2Window = int64(0x7fffffff)

func (c *masqueH2Conn) applyPeerSettings(sf *http2.SettingsFrame) error {
	c.winMu.Lock()
	var flowErr error
	_ = sf.ForeachSetting(func(s http2.Setting) error {
		switch s.ID {
		case http2.SettingInitialWindowSize:
			if int64(s.Val) > maxH2Window {
				flowErr = fmt.Errorf("profiles: MASQUE H2 invalid SETTINGS_INITIAL_WINDOW_SIZE %d", s.Val)
				return flowErr
			}
			delta := int64(s.Val) - c.peerInitialWin
			nextStreamWin := c.streamSendWindow + delta
			if nextStreamWin > maxH2Window {
				flowErr = fmt.Errorf("profiles: MASQUE H2 stream window overflow %d", nextStreamWin)
				return flowErr
			}
			c.peerInitialWin = int64(s.Val)
			c.streamSendWindow = nextStreamWin
		case http2.SettingMaxFrameSize:
			if s.Val >= 16384 && s.Val <= 16777215 {
				c.maxFrameSize = s.Val
			}
		}
		return nil
	})
	c.winCond.Broadcast()
	c.winMu.Unlock()
	return flowErr
}

func (c *masqueH2Conn) applyWindowUpdate(wf *http2.WindowUpdateFrame) error {
	if wf.Increment == 0 {
		return nil
	}
	c.winMu.Lock()
	defer c.winMu.Unlock()
	switch wf.StreamID {
	case 0:
		next := c.connSendWindow + int64(wf.Increment)
		if next > maxH2Window {
			return fmt.Errorf("profiles: MASQUE H2 connection window overflow %d", next)
		}
		c.connSendWindow = next
	case 1:
		next := c.streamSendWindow + int64(wf.Increment)
		if next > maxH2Window {
			return fmt.Errorf("profiles: MASQUE H2 stream window overflow %d", next)
		}
		c.streamSendWindow = next
	}
	c.winCond.Broadcast()
	return nil
}

func (c *masqueH2Conn) writeDataFlowControlled(streamID uint32, payload []byte) error {
	for len(payload) > 0 {
		c.winMu.Lock()
		for !c.closed.Load() && (c.connSendWindow <= 0 || c.streamSendWindow <= 0) {
			c.winCond.Wait()
		}
		if c.closed.Load() {
			c.winMu.Unlock()
			return net.ErrClosed
		}
		chunk := int64(len(payload))
		if chunk > c.connSendWindow {
			chunk = c.connSendWindow
		}
		if chunk > c.streamSendWindow {
			chunk = c.streamSendWindow
		}
		maxFrame := int64(c.maxFrameSize)
		if maxFrame < 16384 {
			maxFrame = 16384
		}
		if chunk > maxFrame {
			chunk = maxFrame
		}
		c.connSendWindow -= chunk
		c.streamSendWindow -= chunk
		c.winMu.Unlock()

		c.writeMu.Lock()
		werr := c.fr.WriteData(streamID, false, payload[:chunk])
		c.writeMu.Unlock()
		if werr != nil {
			return werr
		}
		payload = payload[chunk:]
	}
	return nil
}

func (c *masqueH2Conn) Close() error {
	if c.closed.Swap(true) {
		return nil
	}
	c.winMu.Lock()
	c.winCond.Broadcast()
	c.winMu.Unlock()
	return c.tlsConn.Close()
}

func buildMASQUEH2Candidates(primary string) []string {
	seen := make(map[string]struct{}, 12)
	var out []string
	add := func(h string) {
		h = strings.TrimSpace(h)
		if h == "" || h == "162.159.198.1" || h == "162.159.199.1" {
			return
		}
		if _, ok := seen[h]; ok {
			return
		}
		seen[h] = struct{}{}
		out = append(out, h)
	}
	add(mapMASQUEH2Host(primary))
	add("162.159.198.2")
	add("162.159.199.2")

	// Mirrly usque-core endpoint pool: Cloudflare MASQUE HTTP/2 serves enrolled
	// client certs across 162.159.198.{2..254} and 162.159.199.{2..254} (never .1).
	var rnd [6]byte
	_, _ = rand.Read(rnd[:])
	for i, b := range rnd {
		octet := 3 + int(b)%250
		prefix := "162.159.198"
		if i%2 == 1 {
			prefix = "162.159.199"
		}
		add(fmt.Sprintf("%s.%d", prefix, octet))
	}
	return out
}

func dialSingleMASQUEH2(ctx context.Context, h2TLS *tls.Config, host string, port int, useSplit bool) (*masqueH2Conn, error) {
	remote := net.JoinHostPort(host, fmt.Sprintf("%d", port))
	rawConn, err := egress.ClientDialer(4 * time.Second).DialContext(ctx, "tcp", remote)
	if err != nil {
		return nil, fmt.Errorf("profiles: MASQUE H2 tcp dial %s: %w", remote, err)
	}
	if tc, ok := rawConn.(*net.TCPConn); ok {
		_ = tc.SetNoDelay(true)
		_ = tc.SetKeepAlive(true)
		_ = tc.SetKeepAlivePeriod(15 * time.Second)
	}
	conn := rawConn
	if useSplit {
		conn = hellosplit.WrapWithMode(rawConn, hellosplit.Record)
	}
	tlsConn := tls.Client(conn, h2TLS)
	if err := tlsConn.HandshakeContext(ctx); err != nil {
		_ = conn.Close()
		return nil, fmt.Errorf("profiles: MASQUE H2 tls handshake %s: %w", remote, err)
	}
	if neg := tlsConn.ConnectionState().NegotiatedProtocol; neg != "" && neg != "h2" {
		_ = tlsConn.Close()
		return nil, fmt.Errorf("profiles: MASQUE H2 %s negotiated unsupported ALPN %q", remote, neg)
	}

	if deadline, ok := ctx.Deadline(); ok {
		_ = tlsConn.SetDeadline(deadline)
	} else {
		_ = tlsConn.SetDeadline(time.Now().Add(5 * time.Second))
	}
	// Cancel blocked frame reads immediately if batchCtx is cancelled by a faster candidate.
	stopCancel := context.AfterFunc(ctx, func() {
		_ = tlsConn.SetDeadline(time.Now())
		_ = tlsConn.Close()
	})
	if _, err := io.WriteString(tlsConn, http2.ClientPreface); err != nil {
		stopCancel()
		_ = tlsConn.Close()
		return nil, fmt.Errorf("profiles: MASQUE H2 preface %s: %w", remote, err)
	}
	fr := http2.NewFramer(tlsConn, tlsConn)
	fr.ReadMetaHeaders = hpack.NewDecoder(4096, nil)
	mc := newMasqueH2Conn(tlsConn, fr)

	if err := fr.WriteSettings(
		http2.Setting{ID: http2.SettingEnablePush, Val: 0},
		http2.Setting{ID: http2.SettingInitialWindowSize, Val: 4 * 1024 * 1024},
	); err != nil {
		stopCancel()
		_ = mc.Close()
		return nil, fmt.Errorf("profiles: MASQUE H2 settings %s: %w", remote, err)
	}
	if err := fr.WriteWindowUpdate(0, 8*1024*1024); err != nil {
		stopCancel()
		_ = mc.Close()
		return nil, fmt.Errorf("profiles: MASQUE H2 window %s: %w", remote, err)
	}

	var hbuf bytes.Buffer
	henc := hpack.NewEncoder(&hbuf)
	for _, hf := range []hpack.HeaderField{
		{Name: ":method", Value: http.MethodConnect},
		{Name: ":authority", Value: "cloudflareaccess.com"},
		{Name: "user-agent", Value: ""},
		{Name: "cf-connect-proto", Value: "cf-connect-ip"},
		{Name: "pq-enabled", Value: "false"},
	} {
		_ = henc.WriteField(hf)
	}
	if err := fr.WriteHeaders(http2.HeadersFrameParam{
		StreamID:      1,
		BlockFragment: hbuf.Bytes(),
		EndStream:     false,
		EndHeaders:    true,
	}); err != nil {
		stopCancel()
		_ = mc.Close()
		return nil, fmt.Errorf("profiles: MASQUE H2 CONNECT headers %s: %w", remote, err)
	}

	status := ""
	for status == "" {
		f, err := fr.ReadFrame()
		if err != nil {
			stopCancel()
			_ = mc.Close()
			if ctx.Err() != nil {
				return nil, ctx.Err()
			}
			return nil, fmt.Errorf("profiles: MASQUE H2 CONNECT response %s: %w", remote, err)
		}
		switch ff := f.(type) {
		case *http2.SettingsFrame:
			if !ff.IsAck() {
				if err := mc.applyPeerSettings(ff); err != nil {
					stopCancel()
					_ = mc.Close()
					return nil, err
				}
				_ = fr.WriteSettingsAck()
			}
		case *http2.WindowUpdateFrame:
			if err := mc.applyWindowUpdate(ff); err != nil {
				stopCancel()
				_ = mc.Close()
				return nil, err
			}
		case *http2.PingFrame:
			if !ff.IsAck() {
				_ = fr.WritePing(true, ff.Data)
			}
		case *http2.MetaHeadersFrame:
			if ff.StreamID == 1 {
				for _, hf := range ff.Fields {
					if hf.Name == ":status" {
						status = hf.Value
					}
				}
			}
		case *http2.RSTStreamFrame:
			if ff.StreamID == 1 {
				stopCancel()
				_ = mc.Close()
				return nil, fmt.Errorf("profiles: MASQUE H2 stream reset %s: %v", remote, ff.ErrCode)
			}
		case *http2.GoAwayFrame:
			stopCancel()
			_ = mc.Close()
			return nil, fmt.Errorf("profiles: MASQUE H2 goaway %s: %v", remote, ff.ErrCode)
		}
	}
	if !stopCancel() || ctx.Err() != nil {
		_ = mc.Close()
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		return nil, context.Canceled
	}
	if !strings.HasPrefix(status, "2") {
		_ = mc.Close()
		return nil, fmt.Errorf("profiles: MASQUE H2 CONNECT %s HTTP %s", remote, status)
	}
	_ = tlsConn.SetDeadline(time.Time{})
	return mc, nil
}

func dialMASQUEH2Race(ctx context.Context, h2TLS *tls.Config, primaryHost string, port int, useSplit bool) (*masqueH2Conn, int, error) {
	candidates := buildMASQUEH2Candidates(primaryHost)
	const batchSize = 4

	type dialBatch struct {
		port  int
		hosts []string
	}
	var batches []dialBatch
	if isCommonMASQUEPort(port) && len(candidates) > 0 {
		core := candidates[:min(3, len(candidates))]
		firstCount := min(batchSize, len(candidates))
		batches = append(batches, dialBatch{port: port, hosts: candidates[:firstCount]})
		for _, altPort := range []int{defaultMASQUEPort, 4443, 8443} {
			if altPort != port {
				batches = append(batches, dialBatch{port: altPort, hosts: core})
			}
		}
		for start := firstCount; start < len(candidates); start += batchSize {
			end := min(start+batchSize, len(candidates))
			batches = append(batches, dialBatch{port: port, hosts: candidates[start:end]})
		}
	} else {
		for start := 0; start < len(candidates); start += batchSize {
			end := min(start+batchSize, len(candidates))
			batches = append(batches, dialBatch{port: port, hosts: candidates[start:end]})
		}
	}

	var lastErr error
	var fatalErr error
	for _, b := range batches {
		if ctx.Err() != nil {
			break
		}
		batchTimeout := 2200 * time.Millisecond
		if b.port != port {
			batchTimeout = 2 * time.Second
		}
		if dl, ok := ctx.Deadline(); ok {
			if rem := time.Until(dl); rem > 0 && rem < batchTimeout {
				batchTimeout = rem
			}
		}
		batchCtx, cancelBatch := context.WithTimeout(ctx, batchTimeout)
		type res struct {
			conn *masqueH2Conn
			err  error
		}
		ch := make(chan res, len(b.hosts))
		for idx, host := range b.hosts {
			go func(delay time.Duration, h string, pt int) {
				if delay > 0 {
					timer := time.NewTimer(delay)
					select {
					case <-batchCtx.Done():
						timer.Stop()
						ch <- res{err: batchCtx.Err()}
						return
					case <-timer.C:
					}
				}
				c, err := dialSingleMASQUEH2(batchCtx, h2TLS, h, pt, useSplit)
				ch <- res{conn: c, err: err}
			}(time.Duration(idx)*80*time.Millisecond, host, b.port)
		}

		var winner *masqueH2Conn
		for range b.hosts {
			r := <-ch
			if r.err == nil && r.conn != nil {
				if winner == nil {
					winner = r.conn
					cancelBatch()
				} else {
					_ = r.conn.Close()
				}
			} else if r.err != nil && !errors.Is(r.err, context.Canceled) {
				if errors.Is(r.err, errMASQUESPKIPinMismatch) {
					fatalErr = r.err
					cancelBatch()
				} else if lastErr == nil || errors.Is(lastErr, context.DeadlineExceeded) || !errors.Is(r.err, context.DeadlineExceeded) {
					lastErr = r.err
				}
			}
		}
		cancelBatch()
		if winner != nil {
			return winner, b.port, nil
		}
		if fatalErr != nil {
			return nil, b.port, fatalErr
		}
	}
	if lastErr == nil {
		lastErr = errors.New("profiles: MASQUE H2 no reachable endpoints")
	}
	return nil, port, lastErr
}

func startMASQUEH2Engine(ctx context.Context, p Profile, baseTLS *tls.Config, port int, dialTimeout time.Duration, useSplit bool) (*Engine, error) {
	h2TLS := baseTLS.Clone()
	h2TLS.NextProtos = []string{"h2"}

	initialConn, activePort, err := dialMASQUEH2Race(ctx, h2TLS, p.Server, port, useSplit)
	if err != nil {
		return nil, err
	}

	linkEp, ipStack, hasV4, hasV6, err := initMASQUEStack(p)
	if err != nil {
		_ = initialConn.Close()
		return nil, err
	}

	runCtx, cancelRun := context.WithCancel(context.Background())
	dialer := &masqueDialer{
		stack:        ipStack,
		hasV4:        hasV4,
		hasV6:        hasV6,
		allowHostDNS: isLoopbackServer(p.Server),
	}

	var activeMu sync.RWMutex
	activeConn := initialConn
	rebindReqCh := make(chan chan error, 2)

	var wg sync.WaitGroup

	// Outbound L3 packet pump: gVisor channel -> current active HTTP/2 DATAGRAM stream.
	wg.Add(1)
	go func() {
		defer wg.Done()
		for {
			pkt := linkEp.ReadContext(runCtx)
			if pkt == nil {
				return
			}
			view := pkt.ToView()
			raw := view.AsSlice()
			// NOTE: This H2 tunnel uses Cloudflare's proprietary `cf-connect-proto: cf-connect-ip`
			// (NOT RFC 9484 Extended CONNECT), where outbound DATAGRAM capsules (type 0) carry raw
			// IP packets without a 0x00 Context ID prefix. Do NOT prepend 0x00 here unless proven
			// by a live authenticated echo test against Cloudflare's MASQUE edge.
			capBuf := make([]byte, 0, len(raw)+16)
			capBuf = quicvarint.Append(capBuf, 0) // DATAGRAM capsule type = 0
			capBuf = quicvarint.Append(capBuf, uint64(len(raw)))
			capBuf = append(capBuf, raw...)
			view.Release()
			pkt.DecRef()

			activeMu.RLock()
			cur := activeConn
			activeMu.RUnlock()
			if cur == nil || cur.closed.Load() {
				continue
			}
			if werr := cur.writeDataFlowControlled(1, capBuf); werr != nil {
				_ = cur.Close()
			}
		}
	}()

	// Self-healing H2 transport supervisor: pumps inbound capsules & PING keepalives,
	// automatically re-dialing if the TCP stream drops or when Reconnect() is requested
	// (e.g. right after Wintun egress.SetTun binds sockets outside the TUN adapter).
	runOneReader := func(mc *masqueH2Conn, stopConn <-chan struct{}) {
		var lastRxUnix atomic.Int64
		lastRxUnix.Store(time.Now().Unix())

		pingDone := make(chan struct{})
		go func() {
			defer close(pingDone)
			ticker := time.NewTicker(10 * time.Second)
			defer ticker.Stop()
			var pingData [8]byte
			for {
				select {
				case <-runCtx.Done():
					return
				case <-stopConn:
					return
				case <-ticker.C:
					if time.Now().Unix()-lastRxUnix.Load() > 25 {
						_ = mc.Close()
						return
					}
					binary.LittleEndian.PutUint64(pingData[:], uint64(time.Now().UnixNano()))
					mc.writeMu.Lock()
					perr := mc.fr.WritePing(false, pingData)
					mc.writeMu.Unlock()
					if perr != nil {
						_ = mc.Close()
						return
					}
				}
			}
		}()
		defer func() {
			_ = mc.Close()
			<-pingDone
		}()

		var buf []byte
		for runCtx.Err() == nil {
			f, rerr := mc.fr.ReadFrame()
			if rerr != nil {
				return
			}
			lastRxUnix.Store(time.Now().Unix())
			switch ff := f.(type) {
			case *http2.PingFrame:
				if !ff.IsAck() {
					mc.writeMu.Lock()
					_ = mc.fr.WritePing(true, ff.Data)
					mc.writeMu.Unlock()
				}
			case *http2.SettingsFrame:
				if !ff.IsAck() {
					if err := mc.applyPeerSettings(ff); err != nil {
						return
					}
					mc.writeMu.Lock()
					_ = mc.fr.WriteSettingsAck()
					mc.writeMu.Unlock()
				}
			case *http2.WindowUpdateFrame:
				if err := mc.applyWindowUpdate(ff); err != nil {
					return
				}
			case *http2.RSTStreamFrame:
				if ff.StreamID == 1 {
					return
				}
			case *http2.GoAwayFrame:
				return
			case *http2.DataFrame:
				if ff.StreamID != 1 {
					continue
				}
				data := ff.Data()
				if len(data) > 0 {
					n := uint32(len(data))
					mc.writeMu.Lock()
					_ = mc.fr.WriteWindowUpdate(0, n)
					_ = mc.fr.WriteWindowUpdate(1, n)
					mc.writeMu.Unlock()
					buf = append(buf, data...)
				}
				for len(buf) > 0 {
					cType, n1, err1 := quicvarint.Parse(buf)
					if err1 != nil {
						break
					}
					cLen, n2, err2 := quicvarint.Parse(buf[n1:])
					if err2 != nil {
						break
					}
					if cLen > 65535 {
						return
					}
					total := n1 + n2 + int(cLen)
					if len(buf) < total {
						break
					}
					payload := buf[n1+n2 : total]
					if cType == 0 && len(payload) > 0 {
						ipBytes := payload
						ver := header.IPVersion(ipBytes)
						if ver != header.IPv4Version && ver != header.IPv6Version && ipBytes[0] == 0x00 && len(ipBytes) > 1 {
							ipBytes = ipBytes[1:]
							ver = header.IPVersion(ipBytes)
						}
						var netProto tcpip.NetworkProtocolNumber
						switch ver {
						case header.IPv4Version:
							netProto = ipv4.ProtocolNumber
						case header.IPv6Version:
							netProto = ipv6.ProtocolNumber
						default:
							rem := copy(buf, buf[total:])
							buf = buf[:rem]
							continue
						}
						pkt := stack.NewPacketBuffer(stack.PacketBufferOptions{
							Payload: buffer.MakeWithData(ipBytes),
						})
						linkEp.InjectInbound(netProto, pkt)
						pkt.DecRef()
					}
					rem := copy(buf, buf[total:])
					buf = buf[:rem]
				}
				if len(buf) == 0 {
					buf = buf[:0]
				}
				if ff.StreamEnded() {
					return
				}
			}
		}
	}

	wg.Add(1)
	go func() {
		defer wg.Done()
		cur := initialConn
		backoff := 250 * time.Millisecond
		for runCtx.Err() == nil {
			if cur != nil {
				stopConn := make(chan struct{})
				readerDone := make(chan struct{})
				go func(c *masqueH2Conn) {
					defer close(readerDone)
					runOneReader(c, stopConn)
				}(cur)

				var pendingReply chan error
				select {
				case <-runCtx.Done():
					close(stopConn)
					_ = cur.Close()
					<-readerDone
					return
				case <-readerDone:
					close(stopConn)
				case pendingReply = <-rebindReqCh:
					close(stopConn)
					_ = cur.Close()
					<-readerDone
				}

				activeMu.Lock()
				if activeConn == cur {
					activeConn = nil
				}
				activeMu.Unlock()
				cur = nil

				if runCtx.Err() != nil {
					if pendingReply != nil {
						pendingReply <- net.ErrClosed
					}
					return
				}

				dctx, dcancel := context.WithTimeout(runCtx, 10*time.Second)
				nextConn, nextPort, derr := dialMASQUEH2Race(dctx, h2TLS, p.Server, activePort, useSplit)
				dcancel()
				if derr == nil {
					activePort = nextPort
					activeMu.Lock()
					activeConn = nextConn
					activeMu.Unlock()
					cur = nextConn
					backoff = 250 * time.Millisecond
				}
				if pendingReply != nil {
					pendingReply <- derr
				}
				if cur != nil {
					continue
				}
			}

			// Reconnect backoff when network is momentarily transitioning.
			timer := time.NewTimer(backoff)
			var pendingReply chan error
			select {
			case <-runCtx.Done():
				timer.Stop()
				return
			case pendingReply = <-rebindReqCh:
				timer.Stop()
			case <-timer.C:
			}
			dctx, dcancel := context.WithTimeout(runCtx, 10*time.Second)
			nextConn, nextPort, derr := dialMASQUEH2Race(dctx, h2TLS, p.Server, activePort, useSplit)
			dcancel()
			if derr == nil {
				activePort = nextPort
				activeMu.Lock()
				activeConn = nextConn
				activeMu.Unlock()
				cur = nextConn
				backoff = 250 * time.Millisecond
			} else if backoff < 4*time.Second {
				backoff *= 2
			}
			if pendingReply != nil {
				pendingReply <- derr
			}
		}
	}()

	reconnectFn := func() error {
		if runCtx.Err() != nil {
			return net.ErrClosed
		}
		reply := make(chan error, 1)
		select {
		case rebindReqCh <- reply:
		case <-runCtx.Done():
			return net.ErrClosed
		}
		select {
		case err := <-reply:
			return err
		case <-runCtx.Done():
			return net.ErrClosed
		case <-time.After(11 * time.Second):
			return errors.New("profiles: MASQUE H2 rebind timed out")
		}
	}

	var closeOnce sync.Once
	closeFn := func() error {
		closeOnce.Do(func() {
			cancelRun()
			linkEp.Close()
			activeMu.Lock()
			cur := activeConn
			activeConn = nil
			activeMu.Unlock()
			if cur != nil {
				_ = cur.Close()
			}
			ipStack.Close()
			for _, ep := range ipStack.CleanupEndpoints() {
				ep.Abort()
			}
			wg.Wait()
		})
		return nil
	}

	return &Engine{
		profile:     p,
		dialer:      dialer,
		closeFn:     closeFn,
		reconnectFn: reconnectFn,
		timeout:     dialTimeout,
	}, nil
}

func startMASQUEH3Engine(ctx context.Context, p Profile, tlsCfg *tls.Config, remoteAddr string, dialTimeout time.Duration) (*Engine, error) {
	dialCtx, cancelDial := context.WithTimeout(ctx, dialTimeout)
	defer cancelDial()

	quicCfg := &quic.Config{
		EnableDatagrams: true,
		MaxIdleTimeout:  90 * time.Second,
		KeepAlivePeriod: 20 * time.Second,
	}
	rAddr, err := net.ResolveUDPAddr("udp", remoteAddr)
	if err != nil {
		return nil, fmt.Errorf("profiles: resolve MASQUE server %q: %w", remoteAddr, err)
	}
	udpConn, err := egress.ListenUDP(rAddr.AddrPort().Addr())
	if err != nil {
		return nil, fmt.Errorf("profiles: MASQUE udp socket: %w", err)
	}

	quicConn, err := quic.DialEarly(dialCtx, udpConn, rAddr, tlsCfg, quicCfg)
	if err != nil {
		_ = udpConn.Close()
		return nil, fmt.Errorf("profiles: MASQUE QUIC dial %s: %w", remoteAddr, err)
	}

	h3Transport := &http3.Transport{
		EnableDatagrams:    true,
		DisableCompression: true,
	}
	h3Conn := h3Transport.NewClientConn(quicConn)
	reqStream, err := h3Conn.OpenRequestStream(dialCtx)
	if err != nil {
		_ = h3Transport.Close()
		_ = quicConn.CloseWithError(0, "open stream failed")
		_ = udpConn.Close()
		return nil, fmt.Errorf("profiles: MASQUE H3 stream: %w", err)
	}

	connectReq := &http.Request{
		Method: http.MethodConnect,
		Proto:  "cf-connect-ip",
		URL: &url.URL{
			Scheme: "https",
			Host:   "cloudflareaccess.com",
			Path:   "/",
		},
		Host: "cloudflareaccess.com",
		Header: http.Header{
			http3.CapsuleProtocolHeader: {"?1"},
			"User-Agent":                {""},
		},
	}
	if err := reqStream.SendRequestHeader(connectReq); err != nil {
		_ = h3Transport.Close()
		_ = quicConn.CloseWithError(0, "send CONNECT header failed")
		_ = udpConn.Close()
		return nil, fmt.Errorf("profiles: MASQUE CONNECT header: %w", err)
	}
	stopCancel := context.AfterFunc(dialCtx, func() {
		reqStream.CancelRead(0)
		_ = quicConn.CloseWithError(0, "timeout")
	})
	resp, err := reqStream.ReadResponse()
	stopCancel()
	if err != nil {
		_ = h3Transport.Close()
		_ = quicConn.CloseWithError(0, "read CONNECT response failed")
		_ = udpConn.Close()
		return nil, fmt.Errorf("profiles: MASQUE CONNECT response: %w", err)
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		_ = h3Transport.Close()
		_ = quicConn.CloseWithError(0, "CONNECT rejected")
		_ = udpConn.Close()
		return nil, fmt.Errorf("profiles: MASQUE CONNECT HTTP %d", resp.StatusCode)
	}

	linkEp, ipStack, hasV4, hasV6, err := initMASQUEStack(p)
	if err != nil {
		_ = h3Transport.Close()
		_ = quicConn.CloseWithError(0, "gvisor stack init failed")
		_ = udpConn.Close()
		return nil, fmt.Errorf("profiles: MASQUE netstack: %w", err)
	}

	runCtx, cancelRun := context.WithCancel(context.Background())
	dialer := &masqueDialer{
		stack:        ipStack,
		hasV4:        hasV4,
		hasV6:        hasV6,
		stream:       reqStream,
		allowHostDNS: isLoopbackServer(p.Server),
	}

	// Outbound L3 packet pump: gVisor channel.Endpoint -> HTTP/3 CONNECT-IP datagrams (Context ID 0).
	var wg sync.WaitGroup
	wg.Add(1)
	go func() {
		defer wg.Done()
		for {
			pkt := linkEp.ReadContext(runCtx)
			if pkt == nil {
				return
			}
			view := pkt.ToView()
			raw := view.AsSlice()
			payload := make([]byte, 1+len(raw))
			payload[0] = 0x00 // Context ID = 0
			copy(payload[1:], raw)
			view.Release()
			pkt.DecRef()
			if err := reqStream.SendDatagram(payload); err != nil {
				return
			}
		}
	}()

	// Inbound L3 packet pump: HTTP/3 CONNECT-IP datagrams -> gVisor channel.Endpoint.
	wg.Add(1)
	go func() {
		defer wg.Done()
		for {
			dg, err := reqStream.ReceiveDatagram(runCtx)
			if err != nil {
				return
			}
			ctxID, n, err := quicvarint.Parse(dg)
			if err != nil || ctxID != 0 || n >= len(dg) {
				continue
			}
			ipBytes := dg[n:]
			ver := header.IPVersion(ipBytes)
			var netProto tcpip.NetworkProtocolNumber
			switch ver {
			case header.IPv4Version:
				netProto = ipv4.ProtocolNumber
			case header.IPv6Version:
				netProto = ipv6.ProtocolNumber
			default:
				continue
			}
			pkt := stack.NewPacketBuffer(stack.PacketBufferOptions{
				Payload: buffer.MakeWithData(ipBytes),
			})
			linkEp.InjectInbound(netProto, pkt)
			pkt.DecRef()
		}
	}()

	// Drain CONNECT-IP capsules cleanly to keep H3 flow open.
	wg.Add(1)
	go func() {
		defer wg.Done()
		br := capsuleByteReader{r: resp.Body}
		for runCtx.Err() == nil {
			_, r, err := http3.ParseCapsule(br)
			if err != nil {
				return
			}
			_, _ = io.Copy(io.Discard, r)
		}
	}()

	var closeOnce sync.Once
	closeFn := func() error {
		closeOnce.Do(func() {
			cancelRun()
			linkEp.Close()
			_ = reqStream.Close()
			_ = h3Transport.Close()
			_ = quicConn.CloseWithError(0, "closing")
			_ = udpConn.Close()
			ipStack.Close()
			for _, ep := range ipStack.CleanupEndpoints() {
				ep.Abort()
			}
			wg.Wait()
		})
		return nil
	}

	return &Engine{
		profile: p,
		dialer:  dialer,
		closeFn: closeFn,
		timeout: dialTimeout,
	}, nil
}

type capsuleByteReader struct {
	r io.Reader
}

func (c capsuleByteReader) Read(p []byte) (int, error) {
	return c.r.Read(p)
}

func (c capsuleByteReader) ReadByte() (byte, error) {
	var b [1]byte
	_, err := io.ReadFull(c.r, b[:])
	return b[0], err
}

type masqueDialer struct {
	stack        *stack.Stack
	hasV4        bool
	hasV6        bool
	stream       *http3.RequestStream
	dnsServers   []string
	allowHostDNS bool
}

func (d *masqueDialer) DialContext(ctx context.Context, network string, destination M.Socksaddr) (net.Conn, error) {
	addr, netProto, err := d.resolveTarget(ctx, destination)
	if err != nil {
		return nil, err
	}
	return gonet.DialContextTCP(ctx, d.stack, addr, netProto)
}

func (d *masqueDialer) ListenPacket(ctx context.Context, destination M.Socksaddr) (net.PacketConn, error) {
	addr, netProto, err := d.resolveTarget(ctx, destination)
	if err != nil {
		return nil, err
	}
	uc, err := gonet.DialUDP(d.stack, nil, &addr, netProto)
	if err != nil {
		return nil, err
	}
	return &masquePacketConn{UDPConn: uc}, nil
}

func (d *masqueDialer) resolveTarget(ctx context.Context, dst M.Socksaddr) (tcpip.FullAddress, tcpip.NetworkProtocolNumber, error) {
	ip := dst.Addr
	if !ip.IsValid() && dst.Fqdn != "" {
		resolved, err := d.resolveDNSOverTunnel(ctx, dst.Fqdn)
		if err != nil {
			return tcpip.FullAddress{}, 0, err
		}
		ip = resolved
	}
	if !ip.IsValid() {
		return tcpip.FullAddress{}, 0, fmt.Errorf("profiles: invalid MASQUE destination %v", dst)
	}
	ip = ip.Unmap()
	var proto tcpip.NetworkProtocolNumber
	if ip.Is6() {
		proto = ipv6.ProtocolNumber
	} else {
		proto = ipv4.ProtocolNumber
	}
	return tcpip.FullAddress{
		NIC:  tun.DefaultNIC,
		Addr: tun.AddressFromAddr(ip),
		Port: dst.Port,
	}, proto, nil
}

func unpackDNSAnswerIP(wireResp []byte, wantID uint16, wantV6 bool) (netip.Addr, bool) {
	var ans dnsmessage.Message
	if err := ans.Unpack(wireResp); err != nil {
		return netip.Addr{}, false
	}
	if !ans.Response || ans.Header.ID != wantID || ans.RCode != dnsmessage.RCodeSuccess {
		return netip.Addr{}, false
	}
	for _, rr := range ans.Answers {
		switch body := rr.Body.(type) {
		case *dnsmessage.AResource:
			if !wantV6 {
				return netip.AddrFrom4(body.A), true
			}
		case *dnsmessage.AAAAResource:
			if wantV6 {
				return netip.AddrFrom16(body.AAAA), true
			}
		}
	}
	return netip.Addr{}, false
}

func buildTunnelDNSList(configured []string) []string {
	var out []string
	seen := make(map[string]struct{}, len(configured)+2)
	add := func(s string) {
		s = strings.TrimSpace(s)
		if s == "" {
			return
		}
		addr, err := netip.ParseAddr(s)
		if err != nil || !addr.Unmap().Is4() {
			return
		}
		canon := addr.Unmap().String()
		if _, ok := seen[canon]; ok {
			return
		}
		seen[canon] = struct{}{}
		out = append(out, canon)
	}
	for _, s := range configured {
		add(s)
	}
	add("1.1.1.1")
	add("8.8.8.8")
	return out
}

func buildTunnelDNSv6List(configured []string) []string {
	var out []string
	seen := make(map[string]struct{}, len(configured)+2)
	add := func(s string) {
		s = strings.TrimSpace(s)
		if s == "" {
			return
		}
		addr, err := netip.ParseAddr(s)
		if err != nil || !addr.Unmap().Is6() {
			return
		}
		canon := addr.Unmap().String()
		if _, ok := seen[canon]; ok {
			return
		}
		seen[canon] = struct{}{}
		out = append(out, canon)
	}
	for _, s := range configured {
		add(s)
	}
	add("2606:4700:4700::1111")
	add("2001:4860:4860::8888")
	return out
}

func (d *masqueDialer) resolveDNSOverTunnel(ctx context.Context, host string) (netip.Addr, error) {
	if ip, err := netip.ParseAddr(host); err == nil {
		return ip, nil
	}
	if strings.EqualFold(host, "localhost") {
		return netip.MustParseAddr("127.0.0.1"), nil
	}

	// Bound total tunnel DNS time so sequential UDP/TCP fallbacks fit inside
	// the 12s engine DialTimeout even when multiple resolvers are configured.
	dnsCtx, cancelDNS := context.WithTimeout(ctx, 8*time.Second)
	defer cancelDNS()

	var txID [2]byte
	_, _ = rand.Read(txID[:])
	wantID := binary.BigEndian.Uint16(txID[:])

	useV6 := !d.hasV4 && d.hasV6
	netProto := ipv4.ProtocolNumber
	qType := dnsmessage.TypeA
	resolvers := buildTunnelDNSList(d.dnsServers)
	if useV6 {
		netProto = ipv6.ProtocolNumber
		qType = dnsmessage.TypeAAAA
		resolvers = buildTunnelDNSv6List(d.dnsServers)
	}

	var msg dnsmessage.Message
	msg.Header.ID = wantID
	msg.Header.RecursionDesired = true
	qName, err := dnsmessage.NewName(strings.TrimSuffix(host, ".") + ".")
	if err == nil {
		msg.Questions = []dnsmessage.Question{{
			Name:  qName,
			Type:  qType,
			Class: dnsmessage.ClassINET,
		}}
		if wire, err := msg.Pack(); err == nil {
			clampDeadline := func(maxWait time.Duration) time.Time {
				dl := time.Now().Add(maxWait)
				if ctxDL, ok := dnsCtx.Deadline(); ok && ctxDL.Before(dl) {
					return ctxDL
				}
				return dl
			}
			// 1. Fast DNS-over-UDP inside tunnel (no ISP DNS leak).
			for _, srv := range resolvers {
				if dnsCtx.Err() != nil {
					break
				}
				dnsAddr := tcpip.FullAddress{
					NIC:  tun.DefaultNIC,
					Addr: tun.AddressFromAddr(netip.MustParseAddr(srv)),
					Port: 53,
				}
				if uc, err := gonet.DialUDP(d.stack, nil, &dnsAddr, netProto); err == nil {
					_ = uc.SetDeadline(clampDeadline(1200 * time.Millisecond))
					_, _ = uc.Write(wire)
					respBuf := make([]byte, 1500)
					n, rerr := uc.Read(respBuf)
					_ = uc.Close()
					if rerr == nil && n > 0 {
						if ip, ok := unpackDNSAnswerIP(respBuf[:n], wantID, useV6); ok {
							return ip, nil
						}
					}
				}
			}

			// 2. Reliable DNS-over-TCP inside tunnel (RFC 1035 2-byte length prefix)
			// so packet loss never causes fallback to poisoned ISP DNS.
			for _, srv := range resolvers {
				if dnsCtx.Err() != nil {
					break
				}
				dnsAddr := tcpip.FullAddress{
					NIC:  tun.DefaultNIC,
					Addr: tun.AddressFromAddr(netip.MustParseAddr(srv)),
					Port: 53,
				}
				tctx, tcancel := context.WithDeadline(dnsCtx, clampDeadline(1500*time.Millisecond))
				tc, derr := gonet.DialContextTCP(tctx, d.stack, dnsAddr, netProto)
				tcancel()
				if derr != nil {
					continue
				}
				_ = tc.SetDeadline(clampDeadline(1500 * time.Millisecond))
				tcpQuery := make([]byte, 2+len(wire))
				binary.BigEndian.PutUint16(tcpQuery[:2], uint16(len(wire)))
				copy(tcpQuery[2:], wire)
				if _, werr := tc.Write(tcpQuery); werr == nil {
					var lenHdr [2]byte
					if _, rerr := io.ReadFull(tc, lenHdr[:]); rerr == nil {
						rlen := int(binary.BigEndian.Uint16(lenHdr[:]))
						if rlen > 0 && rlen <= 65535 {
							respBuf := make([]byte, rlen)
							if _, rerr2 := io.ReadFull(tc, respBuf); rerr2 == nil {
								_ = tc.Close()
								if ip, ok := unpackDNSAnswerIP(respBuf, wantID, useV6); ok {
									return ip, nil
								}
								continue
							}
						}
					}
				}
				_ = tc.Close()
			}
		}
	}

	// Host resolver fallback ONLY for loopback mock tests; never leak or trust
	// poisoned ISP DNS on live Cloudflare MASQUE tunnels.
	if d.allowHostDNS {
		ips, err := net.DefaultResolver.LookupNetIP(ctx, "ip4", host)
		if err != nil || len(ips) == 0 {
			ips, err = net.DefaultResolver.LookupNetIP(ctx, "ip", host)
		}
		if err == nil && len(ips) > 0 {
			return ips[0].Unmap(), nil
		}
	}
	return netip.Addr{}, fmt.Errorf("profiles: tunnel DNS resolution failed for %q", host)
}

// masquePacketConn safely accepts non-*net.UDPAddr values (such as M.Socksaddr)
// from PacketTunnel without triggering gonet.UDPConn's strict type assertion.
type masquePacketConn struct {
	*gonet.UDPConn
}

func (c *masquePacketConn) WriteTo(b []byte, addr net.Addr) (int, error) {
	if addr == nil {
		return c.UDPConn.Write(b)
	}
	if _, ok := addr.(*net.UDPAddr); ok {
		return c.UDPConn.WriteTo(b, addr)
	}
	if sa, ok := addr.(M.Socksaddr); ok && sa.Addr.IsValid() {
		return c.UDPConn.WriteTo(b, sa.UDPAddr())
	}
	return c.UDPConn.Write(b)
}
