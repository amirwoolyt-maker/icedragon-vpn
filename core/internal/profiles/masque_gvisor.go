//go:build with_gvisor

package profiles

import (
	"context"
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
)

func startMASQUEEngine(ctx context.Context, p Profile, opts EngineOptions) (*Engine, error) {
	if p.MASQUE == nil {
		return nil, errors.New("profiles: missing MASQUE configuration")
	}
	tlsCfg, err := buildMASQUETLSConfig(p.MASQUE)
	if err != nil {
		return nil, err
	}

	port := p.Port
	if port <= 0 {
		port = defaultMASQUEPort
	}
	remoteAddr := net.JoinHostPort(p.Server, fmt.Sprintf("%d", port))
	dialTimeout := opts.DialTimeout
	if dialTimeout <= 0 {
		dialTimeout = 10 * time.Second
	}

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
