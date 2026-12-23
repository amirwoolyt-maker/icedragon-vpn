//go:build with_gvisor

package profiles

import (
	"context"
	"fmt"
	"net"
	"net/netip"
	"strings"
	"sync"
	"time"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/egress"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/ikev2"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/resolver"
	"github.com/sagernet/gvisor/pkg/buffer"
	"github.com/sagernet/gvisor/pkg/tcpip/header"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"
	"github.com/sagernet/gvisor/pkg/tcpip/network/ipv4"
)

func buildIKEv2ClientConfig(p Profile, opts EngineOptions) (ikev2.Config, error) {
	if err := validateIKEv2Profile(p); err != nil {
		return ikev2.Config{}, err
	}
	dialTimeout := opts.DialTimeout
	if dialTimeout <= 0 {
		dialTimeout = 20 * time.Second
	}

	remoteHost := strings.TrimSpace(p.IKEv2.RemoteHost)
	if remoteHost == "" {
		remoteHost = strings.TrimSpace(p.Server)
	}
	remoteIP := strings.TrimSpace(p.IKEv2.RemoteIP)

	serverTarget := remoteHost
	if ip, err := netip.ParseAddr(remoteIP); err == nil && ip.Unmap().Is4() && !resolver.IsBlockPage(ip.Unmap()) {
		serverTarget = ip.Unmap().String()
	} else if ip, err := netip.ParseAddr(strings.TrimSpace(p.Server)); err == nil && ip.Unmap().Is4() && !resolver.IsBlockPage(ip.Unmap()) {
		serverTarget = ip.Unmap().String()
	}

	ikePort := 500
	nattPort := 4500
	directNATT := false
	if p.Port == 4500 {
		directNATT = true
	} else if p.Port > 0 && p.Port != 500 {
		ikePort = p.Port
	}

	return ikev2.Config{
		Server:             serverTarget,
		IKEPort:            ikePort,
		NATTPort:           nattPort,
		DirectNATT:         directNATT,
		ForceEncapsulation: true,
		ListenUDP: func(dst *net.UDPAddr) (*net.UDPConn, error) {
			if dst != nil {
				if addr, ok := netip.AddrFromSlice(dst.IP); ok {
					return egress.ListenUDP(addr.Unmap())
				}
			}
			return net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4zero})
		},
		LocalIPv4: func(dst *net.UDPAddr) (net.IP, error) {
			if dst != nil {
				if addr, ok := netip.AddrFromSlice(dst.IP); ok {
					return egress.LocalIPv4(addr.Unmap())
				}
			}
			return nil, fmt.Errorf("profiles: invalid IKEv2 destination address")
		},
		ResolveIPv4: func(rctx context.Context, host string) (net.IP, error) {
			addrs, err := resolver.LookupNetIP(rctx, host)
			if err != nil {
				return nil, err
			}
			for _, a := range addrs {
				a = a.Unmap()
				if a.Is4() && !resolver.IsBlockPage(a) {
					return net.IP(a.AsSlice()), nil
				}
			}
			return nil, fmt.Errorf("profiles: no clean IPv4 address resolved for IKEv2 host %q", host)
		},
		LocalID:    strings.TrimSpace(p.IKEv2.Username),
		RemoteID:   remoteHost,
		Username:   strings.TrimSpace(p.IKEv2.Username),
		Password:   p.IKEv2.Password,
		ServerName: remoteHost,
		Timeout:    dialTimeout,
	}, nil
}

func startUserspaceIKEv2Engine(ctx context.Context, p Profile, opts EngineOptions) (*Engine, error) {
	cfg, err := buildIKEv2ClientConfig(p, opts)
	if err != nil {
		return nil, err
	}
	return startUserspaceIKEv2EngineWithConfig(ctx, p, cfg, opts)
}

func startUserspaceIKEv2EngineWithConfig(ctx context.Context, p Profile, cfg ikev2.Config, opts EngineOptions) (*Engine, error) {
	sess, err := ikev2.NewClient(cfg).Start(ctx)
	if err != nil {
		return nil, err
	}

	var localAddrs []string
	if sess.LocalPrefix.Addr().IsValid() {
		localAddrs = []string{sess.LocalPrefix.Addr().Unmap().String() + "/32"}
	}
	mtu := sess.MTU
	if mtu < 1200 {
		mtu = 1400
	}

	linkEp, ipStack, hasV4, hasV6, err := initGVisorL3Stack(uint32(mtu), localAddrs)
	if err != nil {
		_ = sess.Close()
		return nil, err
	}

	var dnsServers []string
	for _, ip := range sess.DNSServers {
		if ip4 := ip.To4(); ip4 != nil {
			dnsServers = append(dnsServers, ip4.String())
		}
	}

	runCtx, cancelRun := context.WithCancel(context.Background())
	dialer := &masqueDialer{
		stack:        ipStack,
		hasV4:        hasV4,
		hasV6:        hasV6,
		dnsServers:   dnsServers,
		allowHostDNS: isLoopbackServer(p.Server) || isLoopbackServer(cfg.Server),
	}

	var wg sync.WaitGroup

	// Monitor unexpected IKEv2 transport failure so packet pumps exit promptly.
	wg.Add(1)
	go func() {
		defer wg.Done()
		select {
		case <-runCtx.Done():
		case <-sess.Done():
			cancelRun()
			linkEp.Close()
		}
	}()

	// Outbound L3 packet pump: gVisor channel -> pure-Go IKEv2/ESP session.
	wg.Add(1)
	go func() {
		defer wg.Done()
		for {
			pkt := linkEp.ReadContext(runCtx)
			if pkt == nil {
				return
			}
			view := pkt.ToView()
			raw := append([]byte(nil), view.AsSlice()...)
			view.Release()
			pkt.DecRef()
			if len(raw) == 0 {
				continue
			}
			if werr := sess.WriteOutbound(runCtx, raw); werr != nil {
				return
			}
		}
	}()

	// Inbound L3 packet pump: pure-Go IKEv2/ESP session -> gVisor channel.
	wg.Add(1)
	go func() {
		defer wg.Done()
		for runCtx.Err() == nil {
			raw, rerr := sess.ReadInbound(runCtx)
			if rerr != nil {
				return
			}
			if len(raw) < 20 || header.IPVersion(raw) != header.IPv4Version {
				continue
			}
			pkt := stack.NewPacketBuffer(stack.PacketBufferOptions{
				Payload: buffer.MakeWithData(raw),
			})
			linkEp.InjectInbound(ipv4.ProtocolNumber, pkt)
			pkt.DecRef()
		}
	}()

	var closeOnce sync.Once
	closeFn := func() error {
		closeOnce.Do(func() {
			cancelRun()
			linkEp.Close()
			_ = sess.Close()
			ipStack.Close()
			for _, ep := range ipStack.CleanupEndpoints() {
				ep.Abort()
			}
			wg.Wait()
		})
		return nil
	}

	dialTimeout := opts.DialTimeout
	if dialTimeout <= 0 {
		dialTimeout = cfg.Timeout
	}
	return &Engine{
		profile: p,
		dialer:  dialer,
		closeFn: closeFn,
		timeout: dialTimeout,
	}, nil
}
