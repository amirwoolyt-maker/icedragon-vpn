package profiles

import (
	"context"
	"net"
	"net/netip"
	"strings"
	"syscall"
	"time"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/egress"
	mDNS "github.com/miekg/dns"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/adapter/outbound"
	"github.com/sagernet/sing-box/dns"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
)

const (
	typeEgressOutbound = "egress"
	tagEgressDirect    = "egress-direct"
	typeEgressDNS      = "egress-dns"
	tagEgressDNS       = "egress-dns"
)

type egressOutboundOptions struct {
	option.DialerOptions
}

func registerEgressOutbound(registry *outbound.Registry) {
	outbound.Register[egressOutboundOptions](registry, typeEgressOutbound, newEgressOutbound)
}

// egressOutbound sends profile/tunnel sockets out of the physical network
// interface via egress.Control so desktop TUN mode never captures V2Ray, WARP,
// WireGuard, OpenVPN, or AmneziaWG upstream traffic into a routing loop.
type egressOutbound struct {
	outbound.Adapter
}

func newEgressOutbound(_ context.Context, _ adapter.Router, _ log.ContextLogger, tag string, _ egressOutboundOptions) (adapter.Outbound, error) {
	return &egressOutbound{
		Adapter: outbound.NewAdapter(typeEgressOutbound, tag, []string{N.NetworkTCP, N.NetworkUDP}, nil),
	}, nil
}

func (o *egressOutbound) DialContext(ctx context.Context, network string, destination M.Socksaddr) (net.Conn, error) {
	target := destination.String()
	if destination.IsDomain() {
		if addrs, err := egress.LookupNetIP(ctx, destination.Fqdn); err == nil && len(addrs) > 0 {
			for _, a := range addrs {
				if a.Is4() {
					target = netip.AddrPortFrom(a, destination.Port).String()
					break
				}
			}
			if target == destination.String() {
				target = netip.AddrPortFrom(addrs[0], destination.Port).String()
			}
		}
	}
	return egress.ClientDialer(12*time.Second).DialContext(ctx, network, target)
}

func (o *egressOutbound) ListenPacket(ctx context.Context, destination M.Socksaddr) (net.PacketConn, error) {
	controlAddr := destination.String()
	netName := "udp4"
	if destination.IsIP() && destination.Addr.Is6() {
		netName = "udp6"
	} else if destination.IsDomain() {
		if addrs, err := egress.LookupNetIP(ctx, destination.Fqdn); err == nil && len(addrs) > 0 {
			controlAddr = netip.AddrPortFrom(addrs[0], destination.Port).String()
			if addrs[0].Is6() && !addrs[0].Is4In6() {
				netName = "udp6"
			}
		}
	}
	lc := net.ListenConfig{
		Control: func(network, _ string, c syscall.RawConn) error {
			return egress.Control(network, controlAddr, c)
		},
	}
	return lc.ListenPacket(ctx, netName, ":0")
}

type egressDNSOptions struct {
	option.LocalDNSServerOptions
}

func registerEgressDNS(registry *dns.TransportRegistry) {
	dns.RegisterTransport[egressDNSOptions](registry, typeEgressDNS, newEgressDNSTransport)
}

type egressDNSTransport struct {
	dns.TransportAdapter
}

func newEgressDNSTransport(_ context.Context, _ log.ContextLogger, tag string, _ egressDNSOptions) (adapter.DNSTransport, error) {
	return &egressDNSTransport{
		TransportAdapter: dns.NewTransportAdapterWithLocalOptions(typeEgressDNS, tag, option.LocalDNSServerOptions{}),
	}, nil
}

func (t *egressDNSTransport) Start(_ adapter.StartStage, _ *adapter.Scope) error { return nil }
func (t *egressDNSTransport) Reset()                                          {}

func (t *egressDNSTransport) Exchange(ctx context.Context, message *mDNS.Msg) (*mDNS.Msg, error) {
	resp := new(mDNS.Msg)
	resp.SetReply(message)
	for _, q := range message.Question {
		domain := strings.TrimSuffix(q.Name, ".")
		addrs, err := egress.LookupNetIP(ctx, domain)
		if err != nil {
			return nil, err
		}
		for _, raw := range addrs {
			addr := raw.Unmap()
			switch q.Qtype {
			case mDNS.TypeA:
				if addr.Is4() {
					a4 := addr.As4()
					resp.Answer = append(resp.Answer, &mDNS.A{
						Hdr: mDNS.RR_Header{Name: q.Name, Rrtype: mDNS.TypeA, Class: mDNS.ClassINET, Ttl: 60},
						A:   net.IP(a4[:]),
					})
				}
			case mDNS.TypeAAAA:
				if addr.Is6() {
					a16 := addr.As16()
					resp.Answer = append(resp.Answer, &mDNS.AAAA{
						Hdr:  mDNS.RR_Header{Name: q.Name, Rrtype: mDNS.TypeAAAA, Class: mDNS.ClassINET, Ttl: 60},
						AAAA: net.IP(a16[:]),
					})
				}
			}
		}
	}
	return resp, nil
}

func (t *egressDNSTransport) ExchangeAsync(ctx context.Context, message *mDNS.Msg, callback func(response *mDNS.Msg, err error)) {
	go func() {
		resp, err := t.Exchange(ctx, message)
		callback(resp, err)
	}()
}
