//go:build with_gvisor

package profiles

import (
	"bytes"
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"strings"
	"sync"
	"time"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/egress"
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

func isLoopbackServer(host string) bool {
	h := strings.TrimSpace(host)
	if h == "localhost" {
		return true
	}
	if ip := net.ParseIP(h); ip != nil && ip.IsLoopback() {
		return true
	}
	return false
}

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
	if p.Protocol == ProtoWARP || port <= 0 || port == 2408 || port == 500 || port == 4500 || port == 1701 {
		port = defaultMASQUEPort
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
		eng *Engine
		err error
	}
	raceCtx, cancelRace := context.WithTimeout(ctx, dialTimeout)
	defer cancelRace()

	pEff := p
	pEff.Server = server
	pEff.Port = port
	ch := make(chan raceRes, 2)
	go func() {
		eng, err := startMASQUEH2Engine(raceCtx, pEff, tlsCfg, port, dialTimeout)
		ch <- raceRes{eng: eng, err: err}
	}()
	go func() {
		eng, err := startMASQUEH3Engine(raceCtx, pEff, tlsCfg, net.JoinHostPort(server, fmt.Sprintf("%d", port)), dialTimeout)
		ch <- raceRes{eng: eng, err: err}
	}()

	var firstErr error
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
		} else if r.err != nil && firstErr == nil {
			firstErr = r.err
		}
	}
	if winner != nil {
		return winner, nil
	}
	return nil, firstErr
}

func initMASQUEStack(p Profile) (*channel.Endpoint, *stack.Stack, bool, bool, error) {
	mtu := p.MASQUE.MTU
	if mtu == 0 {
		mtu = 1280
	}
	linkEp := channel.New(256, mtu, "")
	ipStack, err := tun.NewGVisorStack(linkEp)
	if err != nil {
		return nil, nil, false, false, fmt.Errorf("profiles: MASQUE netstack: %w", err)
	}

	localAddrs := p.MASQUE.LocalAddresses
	if len(localAddrs) == 0 {
		localAddrs = []string{"172.16.0.2/32"}
	}
	var hasV4, hasV6 bool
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
		if pref.Addr().Is4() {
			protoAddr.Protocol = ipv4.ProtocolNumber
			hasV4 = true
		} else {
			protoAddr.Protocol = ipv6.ProtocolNumber
			hasV6 = true
		}
		_ = ipStack.AddProtocolAddress(tun.DefaultNIC, protoAddr, stack.AddressProperties{})
	}
	if !hasV4 {
		pref := netip.MustParsePrefix("172.16.0.2/32")
		_ = ipStack.AddProtocolAddress(tun.DefaultNIC, tcpip.ProtocolAddress{
			Protocol: ipv4.ProtocolNumber,
			AddressWithPrefix: tcpip.AddressWithPrefix{
				Address:   tun.AddressFromAddr(pref.Addr()),
				PrefixLen: pref.Bits(),
			},
		}, stack.AddressProperties{})
		hasV4 = true
	}
	return linkEp, ipStack, hasV4, hasV6, nil
}

func startMASQUEH2Engine(ctx context.Context, p Profile, baseTLS *tls.Config, port int, dialTimeout time.Duration) (*Engine, error) {
	h2Host := mapMASQUEH2Host(p.Server)
	candidates := []string{h2Host}
	if h2Host != "162.159.198.2" {
		candidates = append(candidates, "162.159.198.2")
	}
	if h2Host != "162.159.199.2" {
		candidates = append(candidates, "162.159.199.2")
	}

	h2TLS := baseTLS.Clone()
	h2TLS.NextProtos = []string{"h2"}

	var tlsConn *tls.Conn
	var lastErr error
	for _, host := range candidates {
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		remote := net.JoinHostPort(host, fmt.Sprintf("%d", port))
		rawConn, err := egress.ClientDialer(dialTimeout).DialContext(ctx, "tcp", remote)
		if err != nil {
			lastErr = fmt.Errorf("profiles: MASQUE H2 tcp dial %s: %w", remote, err)
			continue
		}
		if tc, ok := rawConn.(*net.TCPConn); ok {
			_ = tc.SetNoDelay(true)
			_ = tc.SetKeepAlive(true)
			_ = tc.SetKeepAlivePeriod(20 * time.Second)
		}
		tc := tls.Client(rawConn, h2TLS)
		if err := tc.HandshakeContext(ctx); err != nil {
			_ = rawConn.Close()
			lastErr = fmt.Errorf("profiles: MASQUE H2 tls handshake %s: %w", remote, err)
			continue
		}
		tlsConn = tc
		break
	}
	if tlsConn == nil {
		if lastErr == nil {
			lastErr = errors.New("profiles: MASQUE H2 no reachable endpoints")
		}
		return nil, lastErr
	}

	if deadline, ok := ctx.Deadline(); ok {
		_ = tlsConn.SetDeadline(deadline)
	}
	if _, err := io.WriteString(tlsConn, http2.ClientPreface); err != nil {
		_ = tlsConn.Close()
		return nil, fmt.Errorf("profiles: MASQUE H2 preface: %w", err)
	}
	fr := http2.NewFramer(tlsConn, tlsConn)
	fr.ReadMetaHeaders = hpack.NewDecoder(4096, nil)

	var writeMu sync.Mutex
	if err := fr.WriteSettings(
		http2.Setting{ID: http2.SettingEnablePush, Val: 0},
		http2.Setting{ID: http2.SettingInitialWindowSize, Val: 4 * 1024 * 1024},
	); err != nil {
		_ = tlsConn.Close()
		return nil, fmt.Errorf("profiles: MASQUE H2 settings: %w", err)
	}
	if err := fr.WriteWindowUpdate(0, 8*1024*1024); err != nil {
		_ = tlsConn.Close()
		return nil, fmt.Errorf("profiles: MASQUE H2 window: %w", err)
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
		_ = tlsConn.Close()
		return nil, fmt.Errorf("profiles: MASQUE H2 CONNECT headers: %w", err)
	}

	status := ""
	for status == "" {
		f, err := fr.ReadFrame()
		if err != nil {
			_ = tlsConn.Close()
			return nil, fmt.Errorf("profiles: MASQUE H2 CONNECT response: %w", err)
		}
		switch ff := f.(type) {
		case *http2.SettingsFrame:
			if !ff.IsAck() {
				_ = fr.WriteSettingsAck()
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
				_ = tlsConn.Close()
				return nil, fmt.Errorf("profiles: MASQUE H2 stream reset: %v", ff.ErrCode)
			}
		case *http2.GoAwayFrame:
			_ = tlsConn.Close()
			return nil, fmt.Errorf("profiles: MASQUE H2 goaway: %v", ff.ErrCode)
		}
	}
	if !strings.HasPrefix(status, "2") {
		_ = tlsConn.Close()
		return nil, fmt.Errorf("profiles: MASQUE H2 CONNECT HTTP %s", status)
	}
	_ = tlsConn.SetDeadline(time.Time{})

	linkEp, ipStack, hasV4, hasV6, err := initMASQUEStack(p)
	if err != nil {
		_ = tlsConn.Close()
		return nil, err
	}

	runCtx, cancelRun := context.WithCancel(context.Background())
	dialer := &masqueDialer{
		stack: ipStack,
		hasV4: hasV4,
		hasV6: hasV6,
	}

	var wg sync.WaitGroup
	// Outbound L3 packet pump: gVisor channel -> HTTP/2 DATA DATAGRAM capsules.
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
			capBuf := make([]byte, 0, len(raw)+16)
			capBuf = quicvarint.Append(capBuf, 0) // DATAGRAM capsule type = 0
			capBuf = quicvarint.Append(capBuf, uint64(len(raw)))
			capBuf = append(capBuf, raw...)
			view.Release()
			pkt.DecRef()

			writeMu.Lock()
			err := fr.WriteData(1, false, capBuf)
			writeMu.Unlock()
			if err != nil {
				return
			}
		}
	}()

	// Inbound L3 packet pump: HTTP/2 DATA capsules -> gVisor channel.
	wg.Add(1)
	go func() {
		defer wg.Done()
		var buf []byte
		for runCtx.Err() == nil {
			f, err := fr.ReadFrame()
			if err != nil {
				return
			}
			switch ff := f.(type) {
			case *http2.PingFrame:
				if !ff.IsAck() {
					writeMu.Lock()
					_ = fr.WritePing(true, ff.Data)
					writeMu.Unlock()
				}
			case *http2.SettingsFrame:
				if !ff.IsAck() {
					writeMu.Lock()
					_ = fr.WriteSettingsAck()
					writeMu.Unlock()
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
					writeMu.Lock()
					_ = fr.WriteWindowUpdate(0, n)
					_ = fr.WriteWindowUpdate(1, n)
					writeMu.Unlock()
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
					buf = buf[total:]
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
							continue
						}
						pkt := stack.NewPacketBuffer(stack.PacketBufferOptions{
							Payload: buffer.MakeWithData(ipBytes),
						})
						linkEp.InjectInbound(netProto, pkt)
						pkt.DecRef()
					}
				}
				if len(buf) == 0 {
					buf = buf[:0]
				}
				if ff.StreamEnded() {
					return
				}
			}
		}
	}()

	// Periodic HTTP/2 PING keepalive so NAT/ISP firewalls never drop idle H2 tunnels.
	wg.Add(1)
	go func() {
		defer wg.Done()
		ticker := time.NewTicker(15 * time.Second)
		defer ticker.Stop()
		var pingData [8]byte
		for {
			select {
			case <-runCtx.Done():
				return
			case <-ticker.C:
				writeMu.Lock()
				err := fr.WritePing(false, pingData)
				writeMu.Unlock()
				if err != nil {
					return
				}
			}
		}
	}()

	var closeOnce sync.Once
	closeFn := func() error {
		closeOnce.Do(func() {
			cancelRun()
			linkEp.Close()
			_ = tlsConn.Close()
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
		_ = quicConn.CloseWithError(0, "send CONNECT header failed")
		_ = udpConn.Close()
		return nil, fmt.Errorf("profiles: MASQUE CONNECT header: %w", err)
	}
	resp, err := reqStream.ReadResponse()
	if err != nil {
		_ = quicConn.CloseWithError(0, "read CONNECT response failed")
		_ = udpConn.Close()
		return nil, fmt.Errorf("profiles: MASQUE CONNECT response: %w", err)
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		_ = quicConn.CloseWithError(0, "CONNECT rejected")
		_ = udpConn.Close()
		return nil, fmt.Errorf("profiles: MASQUE CONNECT HTTP %d", resp.StatusCode)
	}

	mtu := p.MASQUE.MTU
	if mtu == 0 {
		mtu = 1280
	}
	linkEp := channel.New(256, mtu, "")
	ipStack, err := tun.NewGVisorStack(linkEp)
	if err != nil {
		_ = quicConn.CloseWithError(0, "gvisor stack init failed")
		_ = udpConn.Close()
		return nil, fmt.Errorf("profiles: MASQUE netstack: %w", err)
	}

	localAddrs := p.MASQUE.LocalAddresses
	if len(localAddrs) == 0 {
		localAddrs = []string{"172.16.0.2/32"}
	}
	var hasV4, hasV6 bool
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
		if pref.Addr().Is4() {
			protoAddr.Protocol = ipv4.ProtocolNumber
			hasV4 = true
		} else {
			protoAddr.Protocol = ipv6.ProtocolNumber
			hasV6 = true
		}
		_ = ipStack.AddProtocolAddress(tun.DefaultNIC, protoAddr, stack.AddressProperties{})
	}
	if !hasV4 {
		pref := netip.MustParsePrefix("172.16.0.2/32")
		_ = ipStack.AddProtocolAddress(tun.DefaultNIC, tcpip.ProtocolAddress{
			Protocol: ipv4.ProtocolNumber,
			AddressWithPrefix: tcpip.AddressWithPrefix{
				Address:   tun.AddressFromAddr(pref.Addr()),
				PrefixLen: pref.Bits(),
			},
		}, stack.AddressProperties{})
		hasV4 = true
	}

	runCtx, cancelRun := context.WithCancel(context.Background())
	dialer := &masqueDialer{
		stack:  ipStack,
		hasV4:  hasV4,
		hasV6:  hasV6,
		stream: reqStream,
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
	stack  *stack.Stack
	hasV4  bool
	hasV6  bool
	stream *http3.RequestStream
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

func (d *masqueDialer) resolveDNSOverTunnel(ctx context.Context, host string) (netip.Addr, error) {
	if ip, err := netip.ParseAddr(host); err == nil {
		return ip, nil
	}
	// Resolve over tunnel using Cloudflare 1.1.1.1 DNS-over-UDP first (no DNS leak).
	var msg dnsmessage.Message
	msg.Header.ID = 0x4219
	msg.Header.RecursionDesired = true
	qName, err := dnsmessage.NewName(strings.TrimSuffix(host, ".") + ".")
	if err == nil {
		qType := dnsmessage.TypeA
		if !d.hasV4 && d.hasV6 {
			qType = dnsmessage.TypeAAAA
		}
		msg.Questions = []dnsmessage.Question{{
			Name:  qName,
			Type:  qType,
			Class: dnsmessage.ClassINET,
		}}
		if wire, err := msg.Pack(); err == nil {
			dnsAddr := tcpip.FullAddress{
				NIC:  tun.DefaultNIC,
				Addr: tun.AddressFromAddr(netip.MustParseAddr("1.1.1.1")),
				Port: 53,
			}
			if uc, err := gonet.DialUDP(d.stack, nil, &dnsAddr, ipv4.ProtocolNumber); err == nil {
				_ = uc.SetDeadline(time.Now().Add(3 * time.Second))
				_, _ = uc.Write(wire)
				respBuf := make([]byte, 1500)
				if n, err := uc.Read(respBuf); err == nil && n > 0 {
					var ans dnsmessage.Message
					if err := ans.Unpack(respBuf[:n]); err == nil {
						for _, rr := range ans.Answers {
							switch body := rr.Body.(type) {
							case *dnsmessage.AResource:
								return netip.AddrFrom4(body.A), nil
							case *dnsmessage.AAAAResource:
								return netip.AddrFrom16(body.AAAA), nil
							}
						}
					}
				}
				_ = uc.Close()
			}
		}
	}

	// Host resolver fallback (for offline/test targets).
	ips, err := net.DefaultResolver.LookupNetIP(ctx, "ip4", host)
	if err != nil || len(ips) == 0 {
		ips, err = net.DefaultResolver.LookupNetIP(ctx, "ip", host)
	}
	if err != nil || len(ips) == 0 {
		return netip.Addr{}, fmt.Errorf("profiles: resolve %q: %w", host, err)
	}
	return ips[0].Unmap(), nil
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
