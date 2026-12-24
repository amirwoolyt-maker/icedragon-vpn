package profiles

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"sort"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/egress"
	box "github.com/sagernet/sing-box"
	boxAdapter "github.com/sagernet/sing-box/adapter"
	boxCertificate "github.com/sagernet/sing-box/adapter/certificate"
	"github.com/sagernet/sing-box/adapter/endpoint"
	"github.com/sagernet/sing-box/adapter/inbound"
	"github.com/sagernet/sing-box/adapter/outbound"
	boxService "github.com/sagernet/sing-box/adapter/service"
	"github.com/sagernet/sing-box/dns"
	"github.com/sagernet/sing-box/dns/transport"
	"github.com/sagernet/sing-box/dns/transport/local"
	"github.com/sagernet/sing-box/dns/transport/quic"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-box/protocol/anytls"
	"github.com/sagernet/sing-box/protocol/block"
	"github.com/sagernet/sing-box/protocol/direct"
	"github.com/sagernet/sing-box/protocol/group"
	boxhttp "github.com/sagernet/sing-box/protocol/http"
	"github.com/sagernet/sing-box/protocol/hysteria"
	"github.com/sagernet/sing-box/protocol/hysteria2"
	"github.com/sagernet/sing-box/protocol/openvpn"
	"github.com/sagernet/sing-box/protocol/shadowsocks"
	"github.com/sagernet/sing-box/protocol/shadowtls"
	"github.com/sagernet/sing-box/protocol/socks"
	"github.com/sagernet/sing-box/protocol/ssh"
	"github.com/sagernet/sing-box/protocol/trojan"
	"github.com/sagernet/sing-box/protocol/tuic"
	"github.com/sagernet/sing-box/protocol/vless"
	"github.com/sagernet/sing-box/protocol/vmess"
	"github.com/sagernet/sing-box/protocol/wireguard"
	_ "github.com/sagernet/sing-box/transport/v2rayquic"
	"github.com/sagernet/sing/common/json/badoption"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
)

// PacketTunnel adapts a connected sing-box PacketConn to a single target destination.
type PacketTunnel struct {
	pc     net.PacketConn
	target M.Socksaddr
	closed atomic.Bool
}

// ReadPacket reads a single UDP payload sent back from the destination.
func (pt *PacketTunnel) ReadPacket(p []byte) (int, error) {
	if pt.closed.Load() {
		return 0, net.ErrClosed
	}
	n, _, err := pt.pc.ReadFrom(p)
	return n, err
}

// WritePacket writes one UDP datagram to the target destination.
func (pt *PacketTunnel) WritePacket(p []byte) error {
	if pt.closed.Load() {
		return net.ErrClosed
	}
	_, err := pt.pc.WriteTo(p, pt.target)
	return err
}

// Close closes the underlying packet connection.
func (pt *PacketTunnel) Close() error {
	pt.closed.Store(true)
	return pt.pc.Close()
}

// EngineOptions controls sing-box multi-protocol execution.
type EngineOptions struct {
	TLSFragment         bool
	DialTimeout         time.Duration
	DisableMASQUEEnroll bool
}

// Engine hosts a single active Profile inside an embedded sing-box instance,
// providing TCP OpenTunnel and UDP OpenUDP directly to IceDragon's RoutedOpener.
type Engine struct {
	profile     Profile
	boxInst     *box.Box
	dialer      N.Dialer
	closeFn     func() error
	reconnectFn func() error
	timeout     time.Duration
	mu          sync.RWMutex
	closed      bool
}

func newBoxContext(base context.Context) context.Context {
	inReg := inbound.NewRegistry()

	outReg := outbound.NewRegistry()
	direct.RegisterOutbound(outReg)
	block.RegisterOutbound(outReg)
	group.RegisterSelector(outReg)
	group.RegisterURLTest(outReg)
	socks.RegisterOutbound(outReg)
	boxhttp.RegisterOutbound(outReg)
	shadowsocks.RegisterOutbound(outReg)
	shadowtls.RegisterOutbound(outReg)
	vmess.RegisterOutbound(outReg)
	trojan.RegisterOutbound(outReg)
	vless.RegisterOutbound(outReg)
	ssh.RegisterOutbound(outReg)
	anytls.RegisterOutbound(outReg)
	hysteria.RegisterOutbound(outReg)
	hysteria2.RegisterOutbound(outReg)
	tuic.RegisterOutbound(outReg)
	registerAWGOutbound(outReg)
	registerOVPNWrapOutbound(outReg)
	registerEgressOutbound(outReg)

	epReg := endpoint.NewRegistry()
	wireguard.RegisterEndpoint(epReg)
	openvpn.RegisterEndpoint(epReg)

	dnsReg := dns.NewTransportRegistry()
	local.RegisterTransport(dnsReg)
	registerEgressDNS(dnsReg)
	transport.RegisterTCP(dnsReg)
	transport.RegisterUDP(dnsReg)
	transport.RegisterTLS(dnsReg)
	transport.RegisterHTTPS(dnsReg)
	quic.RegisterTransport(dnsReg)
	quic.RegisterHTTP3Transport(dnsReg)
	openvpn.RegisterDNSTransport(dnsReg)

	svcReg := boxService.NewRegistry()
	certReg := boxCertificate.NewRegistry()

	return box.Context(base, inReg, outReg, epReg, dnsReg, svcReg, certReg)
}

// IsCloudflareWARPServer reports whether host belongs to Cloudflare WARP Anycast endpoints.
func IsCloudflareWARPServer(host string) bool {
	return isCloudflareWARPServer(host)
}

func isCloudflareWARPServer(host string) bool {
	h := strings.TrimSpace(strings.ToLower(host))
	return strings.HasPrefix(h, "162.159.") ||
		strings.HasPrefix(h, "188.114.") ||
		strings.Contains(h, "cloudflareclient.com")
}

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

// StartEngine launches a sing-box, MASQUE, or OS-native IKEv2 Core for p and resolves its dialer.
func StartEngine(ctx context.Context, p Profile, opts EngineOptions) (*Engine, error) {
	if p.Protocol == ProtoIKEv2 {
		return startIKEv2Engine(ctx, p, opts)
	}
	if p.Protocol == ProtoMASQUE {
		return startMASQUEEngine(ctx, p, opts)
	}
	var masqueFirstErr error
	if p.Protocol == ProtoWARP && p.MASQUE != nil && !isLoopbackServer(p.Server) {
		// Race MASQUE (HTTP/2 TCP + HTTP/3) first when enrolled on a WARP profile
		// so UDP-blocked ISPs connect immediately over TCP/443 without hitting /reg.
		mEng, err := startMASQUEEngine(ctx, p, opts)
		if err == nil {
			mEng.profile = p
			return mEng, nil
		}
		masqueFirstErr = err
	}
	boxCtx := newBoxContext(ctx)
	sbOpts, err := BuildSingBoxOptions(boxCtx, p, opts)
	if err != nil {
		if masqueFirstErr != nil {
			return nil, fmt.Errorf("profiles: MASQUE connect failed (%w); WireGuard fallback failed: %v", masqueFirstErr, err)
		}
		return nil, err
	}
	b, err := box.New(box.Options{
		Options: sbOpts,
		Context: boxCtx,
	})
	if err != nil {
		if masqueFirstErr != nil {
			return nil, fmt.Errorf("profiles: MASQUE connect failed (%w); init sing-box engine: %v", masqueFirstErr, err)
		}
		return nil, fmt.Errorf("profiles: init sing-box engine: %w", err)
	}
	if err := b.Start(); err != nil {
		_ = b.Close()
		if masqueFirstErr != nil {
			return nil, fmt.Errorf("profiles: MASQUE connect failed (%w); start sing-box engine: %v", masqueFirstErr, err)
		}
		return nil, fmt.Errorf("profiles: start sing-box engine: %w", err)
	}

	var d N.Dialer
	if ob, ok := b.Outbound().Outbound("proxy"); ok {
		d = ob
	} else if ep, ok := b.Endpoint().Get("proxy"); ok {
		d = ep
	}
	if d == nil {
		_ = b.Close()
		return nil, errors.New("profiles: proxy dialer not registered in sing-box")
	}

	timeout := opts.DialTimeout
	if timeout <= 0 {
		timeout = 12 * time.Second
	}
	eng := &Engine{
		profile: p,
		boxInst: b,
		dialer:  d,
		timeout: timeout,
		reconnectFn: func() error {
			if r := b.Router(); r != nil {
				r.ResetNetwork()
			}
			return nil
		},
	}

	// Automatic UDP-block bypass for legacy/saved Cloudflare WARP WireGuard profiles:
	// verify if WireGuard UDP actually passes traffic; if the ISP drops WireGuard UDP,
	// transparently enroll & switch to Cloudflare MASQUE over HTTP/2 TCP/443.
	if p.Protocol == ProtoWARP && isCloudflareWARPServer(p.Server) && !isLoopbackServer(p.Server) && !opts.DisableMASQUEEnroll {
		probeCtx, cancelProbe := context.WithTimeout(ctx, 2200*time.Millisecond)
		probeConn, probeErr := d.DialContext(probeCtx, N.NetworkTCP, M.ParseSocksaddr("1.1.1.1:443"))
		cancelProbe()
		if probeErr == nil {
			_ = probeConn.Close()
			return eng, nil
		}
		if p.MASQUE != nil {
			_ = eng.Close()
			if masqueFirstErr != nil {
				// Avoid dialing MASQUE a second time; report the preserved error alongside the WG probe error.
				return nil, fmt.Errorf("profiles: MASQUE connect failed (%w) and WARP UDP blocked: %w", masqueFirstErr, probeErr)
			}
			dialCtx, cancelDial := context.WithTimeout(ctx, 12*time.Second)
			mEng, mErr := startMASQUEEngine(dialCtx, p, opts)
			cancelDial()
			if mErr == nil {
				mEng.profile = p
				return mEng, nil
			}
			return nil, fmt.Errorf("profiles: WARP UDP blocked (%v) and MASQUE connect failed: %w", probeErr, mErr)
		}
		// WireGuard UDP is unreachable and legacy profile lacks MASQUE credentials ->
		// enroll MASQUE with an independent 20s budget so registration never starves dialing.
		regCtx, cancelReg := context.WithTimeout(ctx, 20*time.Second)
		mProf, regErr := RegisterMASQUE(regCtx, nil, "", "")
		cancelReg()
		if regErr != nil {
			_ = eng.Close()
			return nil, fmt.Errorf("profiles: WARP UDP blocked (%v) and MASQUE enrollment failed: %w", probeErr, regErr)
		}
		upgraded := p
		upgraded.MASQUE = mProf.MASQUE
		dialCtx, cancelDial := context.WithTimeout(ctx, 12*time.Second)
		mEng, mErr := startMASQUEEngine(dialCtx, upgraded, opts)
		cancelDial()
		if mErr != nil {
			_ = eng.Close()
			return nil, fmt.Errorf("profiles: WARP UDP blocked (%v) and MASQUE tunnel failed: %w", probeErr, mErr)
		}
		_ = eng.Close()
		mEng.profile = upgraded
		return mEng, nil
	}

	return eng, nil
}

// Profile returns the active profile configuration.
func (e *Engine) Profile() Profile {
	e.mu.RLock()
	defer e.mu.RUnlock()
	return e.profile
}

// Reconnect rebinds active transport sockets in place (e.g. after TUN egress activation)
// when supported by the underlying engine without tearing down the netstack.
func (e *Engine) Reconnect() error {
	e.mu.RLock()
	closed := e.closed
	rf := e.reconnectFn
	e.mu.RUnlock()
	if closed {
		return net.ErrClosed
	}
	if rf == nil {
		return errors.New("profiles: in-place reconnect not supported")
	}
	return rf()
}

// Close shuts down the underlying sing-box instance cleanly.
func (e *Engine) Close() error {
	e.mu.Lock()
	if e.closed {
		e.mu.Unlock()
		return nil
	}
	e.closed = true
	b := e.boxInst
	cf := e.closeFn
	e.mu.Unlock()
	if cf != nil {
		return cf()
	}
	if b != nil {
		return b.Close()
	}
	return nil
}

// OpenTunnel opens a TCP connection through the active profile to authority ("host:port").
func (e *Engine) OpenTunnel(authority string) (net.Conn, error) {
	e.mu.RLock()
	timeout := e.timeout
	e.mu.RUnlock()
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	return e.OpenTunnelContext(ctx, authority)
}

// WaitReady blocks until asynchronous endpoints (specifically OpenVPN control
// channels) reach Connected state or fail, returning immediately for synchronous protocols.
func (e *Engine) WaitReady(ctx context.Context) error {
	e.mu.RLock()
	closed := e.closed
	b := e.boxInst
	e.mu.RUnlock()
	if closed {
		return net.ErrClosed
	}
	if b == nil {
		return nil
	}
	ep, ok := b.Endpoint().Get("proxy")
	if !ok {
		return nil
	}
	ovEp, ok := ep.(boxAdapter.OpenVPNEndpoint)
	if !ok {
		return nil
	}
	for {
		ch := ovEp.StatusUpdated()
		st := ovEp.OpenVPNStatus()
		switch st.State {
		case boxAdapter.OpenVPNStateConnected:
			return nil
		case boxAdapter.OpenVPNStateError:
			msg := strings.TrimSpace(st.Error)
			if msg == "" {
				msg = "connection failed"
			}
			return errors.New("openvpn: " + msg)
		case boxAdapter.OpenVPNStateAuthPending:
			return errors.New("openvpn: server requested interactive authentication challenge")
		}
		select {
		case <-ch:
		case <-ctx.Done():
			return ctx.Err()
		}
		e.mu.RLock()
		stillClosed := e.closed
		e.mu.RUnlock()
		if stillClosed {
			return net.ErrClosed
		}
	}
}

// OpenTunnelContext opens a TCP connection through the active profile honoring ctx.
func (e *Engine) OpenTunnelContext(ctx context.Context, authority string) (net.Conn, error) {
	if err := e.WaitReady(ctx); err != nil {
		return nil, err
	}
	e.mu.RLock()
	closed := e.closed
	dialer := e.dialer
	e.mu.RUnlock()
	if closed || dialer == nil {
		return nil, net.ErrClosed
	}
	dst := M.ParseSocksaddr(authority)
	if !dst.IsValid() {
		return nil, fmt.Errorf("profiles: invalid authority %q", authority)
	}
	return dialer.DialContext(ctx, N.NetworkTCP, dst)
}

// ProbeTunnel verifies that the active profile actually passes TCP traffic to authority.
func (e *Engine) ProbeTunnel(ctx context.Context, authority string) error {
	conn, err := e.OpenTunnelContext(ctx, authority)
	if err != nil {
		return err
	}
	_ = conn.Close()
	return nil
}

// OpenUDP opens a connected UDP packet tunnel through the active profile.
func (e *Engine) OpenUDP(authority, _ string) (*PacketTunnel, error) {
	e.mu.RLock()
	closed := e.closed
	dialer := e.dialer
	timeout := e.timeout
	e.mu.RUnlock()
	if closed || dialer == nil {
		return nil, net.ErrClosed
	}
	dst := M.ParseSocksaddr(authority)
	if !dst.IsValid() {
		return nil, fmt.Errorf("profiles: invalid UDP authority %q", authority)
	}
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	if err := e.WaitReady(ctx); err != nil {
		return nil, err
	}
	pc, err := dialer.ListenPacket(ctx, dst)
	if err != nil {
		return nil, err
	}
	return &PacketTunnel{
		pc:     pc,
		target: dst,
	}, nil
}

// BuildSingBoxOptions translates a Profile into typed sing-box option.Options.
func BuildSingBoxOptions(ctx context.Context, p Profile, engineOpts EngineOptions) (option.Options, error) {
	opts := option.Options{
		Log: &option.LogOptions{Disabled: true},
		DNS: &option.DNSOptions{
			RawDNSOptions: option.RawDNSOptions{
				Servers: []option.DNSServerOptions{
					{
						Type: "udp",
						Tag:  "tunnel-dns",
						Options: &option.RemoteDNSServerOptions{
							RawLocalDNSServerOptions: option.RawLocalDNSServerOptions{
								DialerOptions: option.DialerOptions{
									Detour: "proxy",
								},
							},
							DNSServerAddressOptions: option.DNSServerAddressOptions{
								Server: "1.1.1.1",
							},
						},
					},
					{
						Type:    typeEgressDNS,
						Tag:     tagEgressDNS,
						Options: &egressDNSOptions{},
					},
					{
						Type:    "local",
						Tag:     "local",
						Options: &option.LocalDNSServerOptions{},
					},
				},
				Final: "tunnel-dns",
			},
		},
		Outbounds: []option.Outbound{
			{
				Type:    typeEgressOutbound,
				Tag:     tagEgressDirect,
				Options: &egressOutboundOptions{},
			},
			{
				Type:    "direct",
				Tag:     "direct",
				Options: &option.DirectOutboundOptions{},
			},
		},
		Route: &option.RouteOptions{
			Final: "proxy",
			DefaultDomainResolver: &option.DomainResolveOptions{
				Server: tagEgressDNS,
			},
		},
	}

	// Raw sing-box outbound JSON imported directly. Check RawOutbound regardless
	// of display p.Protocol because parseSingBoxOutbounds preserves readable
	// protocol labels (vless/vmess/trojan/ss/hysteria2/tuic/ssh).
	if rawTrimmed := strings.TrimSpace(string(p.RawOutbound)); rawTrimmed != "" && rawTrimmed != "null" {
		rawJSON := p.RawOutbound
		var rawMap map[string]any
		if json.Unmarshal(rawJSON, &rawMap) == nil {
			if _, hasDetour := rawMap["detour"]; !hasDetour {
				rawMap["detour"] = tagEgressDirect
				if patched, merr := json.Marshal(rawMap); merr == nil {
					rawJSON = patched
				}
			}
		}
		var ob option.Outbound
		if err := ob.UnmarshalJSONContext(ctx, rawJSON); err != nil {
			return option.Options{}, fmt.Errorf("profiles: decode sing-box outbound: %w", err)
		}
		ob.Tag = "proxy"
		opts.Outbounds = append([]option.Outbound{ob}, opts.Outbounds...)
		return opts, nil
	}

	switch p.Protocol {
	case ProtoWireGuard, ProtoWARP:
		ep, err := buildWireGuardEndpoint(p)
		if err != nil {
			return option.Options{}, err
		}
		if p.WireGuard != nil && p.WireGuard.AWG != nil && p.WireGuard.AWG.HasCustomObfuscation() {
			if wgOpts, ok := ep.Options.(*option.WireGuardEndpointOptions); ok {
				wgOpts.DialerOptions.Detour = "awg-obfs"
			}
			opts.Outbounds = append([]option.Outbound{{
				Type: typeAmneziaOutbound,
				Tag:  "awg-obfs",
				Options: &awgOutboundOptions{
					DialerOptions:   option.DialerOptions{Detour: tagEgressDirect},
					AmneziaWGParams: *p.WireGuard.AWG,
				},
			}}, opts.Outbounds...)
		} else if wgOpts, ok := ep.Options.(*option.WireGuardEndpointOptions); ok {
			wgOpts.DialerOptions.Detour = tagEgressDirect
		}
		opts.Endpoints = []option.Endpoint{ep}
		return opts, nil

	case ProtoOpenVPN:
		ep, err := buildOpenVPNEndpoint(p)
		if err != nil {
			return option.Options{}, err
		}
		if ovOpts, ok := ep.Options.(*option.OpenVPNClientEndpointOptions); ok {
			wrapMode := ""
			var wrapHost, wrapPath string
			if p.OpenVPN != nil {
				wrapMode = strings.ToLower(strings.TrimSpace(p.OpenVPN.Transport))
				wrapHost = strings.TrimSpace(p.OpenVPN.TransportHost)
				wrapPath = strings.TrimSpace(p.OpenVPN.TransportPath)
			}
			if wrapMode == "stunnel" || wrapMode == "wstunnel" {
				ovOpts.Network = "tcp"
				for i := range ovOpts.Servers {
					ovOpts.Servers[i].Network = "tcp"
				}
				ovOpts.DialerOptions.Detour = tagOpenVPNWrap
				opts.Outbounds = append([]option.Outbound{{
					Type: typeOpenVPNWrapOutbound,
					Tag:  tagOpenVPNWrap,
					Options: &ovpnWrapOptions{
						DialerOptions: option.DialerOptions{Detour: tagEgressDirect},
						Mode:          wrapMode,
						ServerName:    wrapHost,
						Path:          wrapPath,
					},
				}}, opts.Outbounds...)
			} else {
				ovOpts.DialerOptions.Detour = tagEgressDirect
			}
		}
		opts.Endpoints = []option.Endpoint{ep}
		return opts, nil
	}

	ob, err := buildOutbound(p, engineOpts)
	if err != nil {
		return option.Options{}, err
	}
	opts.Outbounds = append([]option.Outbound{ob}, opts.Outbounds...)
	return opts, nil
}

func buildTLSOptions(p Profile, engineOpts EngineOptions) *option.OutboundTLSOptions {
	if !p.TLS && !p.Reality {
		return nil
	}
	sni := p.SNI
	if sni == "" {
		sni = p.Server
	}
	tlsOpts := &option.OutboundTLSOptions{
		Enabled:    true,
		ServerName: sni,
		Insecure:   p.Insecure,
		Fragment:   p.TLSFragment || engineOpts.TLSFragment,
	}
	if len(p.ALPN) > 0 {
		tlsOpts.ALPN = badoption.Listable[string](p.ALPN)
	}
	if p.Fingerprint != "" {
		tlsOpts.UTLS = &option.OutboundUTLSOptions{
			Enabled:     true,
			Fingerprint: p.Fingerprint,
		}
	}
	if p.Reality {
		tlsOpts.Reality = &option.OutboundRealityOptions{
			Enabled:   true,
			PublicKey: p.PublicKey,
			ShortID:   p.ShortID,
		}
		if tlsOpts.UTLS == nil {
			tlsOpts.UTLS = &option.OutboundUTLSOptions{
				Enabled:     true,
				Fingerprint: "chrome",
			}
		}
	}
	return tlsOpts
}

func buildV2RayTransport(p Profile) (*option.V2RayTransportOptions, error) {
	switch strings.ToLower(strings.TrimSpace(p.Transport)) {
	case "", "tcp", "raw", "none":
		return nil, nil
	case "ws", "websocket":
		wsOpts := option.V2RayWebsocketOptions{Path: p.Path}
		if p.Host != "" {
			wsOpts.Headers = badoption.HTTPHeader{"Host": {p.Host}}
		}
		return &option.V2RayTransportOptions{Type: "ws", WebsocketOptions: wsOpts}, nil
	case "httpupgrade":
		return &option.V2RayTransportOptions{
			Type:               "httpupgrade",
			HTTPUpgradeOptions: option.V2RayHTTPUpgradeOptions{Host: p.Host, Path: p.Path},
		}, nil
	case "grpc":
		svc := p.ServiceName
		if svc == "" {
			svc = p.Path
		}
		return &option.V2RayTransportOptions{
			Type:        "grpc",
			GRPCOptions: option.V2RayGRPCOptions{ServiceName: svc},
		}, nil
	case "http", "h2":
		var hosts badoption.Listable[string]
		if p.Host != "" {
			hosts = badoption.Listable[string]{p.Host}
		}
		return &option.V2RayTransportOptions{
			Type:        "http",
			HTTPOptions: option.V2RayHTTPOptions{Host: hosts, Path: p.Path},
		}, nil
	default:
		return nil, fmt.Errorf("profiles: unsupported transport %q (supported: tcp, ws, httpupgrade, grpc, http/h2)", p.Transport)
	}
}

func buildOutbound(p Profile, engineOpts EngineOptions) (option.Outbound, error) {
	srv := option.ServerOptions{Server: p.Server, ServerPort: uint16(p.Port)}
	tlsCfg := buildTLSOptions(p, engineOpts)
	var tr *option.V2RayTransportOptions
	if p.Protocol == ProtoVLESS || p.Protocol == ProtoVMess || p.Protocol == ProtoTrojan {
		var err error
		tr, err = buildV2RayTransport(p)
		if err != nil {
			return option.Outbound{}, err
		}
	}
	egressDialer := option.DialerOptions{Detour: tagEgressDirect}

	switch p.Protocol {
	case ProtoVLESS:
		return option.Outbound{
			Type: "vless",
			Tag:  "proxy",
			Options: &option.VLESSOutboundOptions{
				DialerOptions:               egressDialer,
				ServerOptions:               srv,
				UUID:                        p.UUID,
				Flow:                        p.Flow,
				OutboundTLSOptionsContainer: option.OutboundTLSOptionsContainer{TLS: tlsCfg},
				Transport:                   tr,
			},
		}, nil

	case ProtoVMess:
		sec := p.Method
		if sec == "" {
			sec = "auto"
		}
		return option.Outbound{
			Type: "vmess",
			Tag:  "proxy",
			Options: &option.VMessOutboundOptions{
				DialerOptions:               egressDialer,
				ServerOptions:               srv,
				UUID:                        p.UUID,
				Security:                    sec,
				AlterId:                     p.AlterID,
				OutboundTLSOptionsContainer: option.OutboundTLSOptionsContainer{TLS: tlsCfg},
				Transport:                   tr,
			},
		}, nil

	case ProtoTrojan:
		return option.Outbound{
			Type: "trojan",
			Tag:  "proxy",
			Options: &option.TrojanOutboundOptions{
				DialerOptions:               egressDialer,
				ServerOptions:               srv,
				Password:                    p.Password,
				OutboundTLSOptionsContainer: option.OutboundTLSOptionsContainer{TLS: tlsCfg},
				Transport:                   tr,
			},
		}, nil

	case ProtoShadowsocks:
		return option.Outbound{
			Type: "shadowsocks",
			Tag:  "proxy",
			Options: &option.ShadowsocksOutboundOptions{
				DialerOptions: egressDialer,
				ServerOptions: srv,
				Method:        p.Method,
				Password:      p.Password,
			},
		}, nil

	case ProtoHysteria2:
		var obfs *option.Hysteria2Obfs
		if p.ObfsType != "" {
			obfs = &option.Hysteria2Obfs{Type: p.ObfsType, Password: p.ObfsPass}
		}
		return option.Outbound{
			Type: "hysteria2",
			Tag:  "proxy",
			Options: &option.Hysteria2OutboundOptions{
				DialerOptions:               egressDialer,
				ServerOptions:               srv,
				UpMbps:                      p.UpMbps,
				DownMbps:                    p.DownMbps,
				Password:                    p.Password,
				Obfs:                        obfs,
				OutboundTLSOptionsContainer: option.OutboundTLSOptionsContainer{TLS: tlsCfg},
			},
		}, nil

	case ProtoTUIC:
		return option.Outbound{
			Type: "tuic",
			Tag:  "proxy",
			Options: &option.TUICOutboundOptions{
				DialerOptions:               egressDialer,
				ServerOptions:               srv,
				UUID:                        p.UUID,
				Password:                    p.Password,
				CongestionControl:           p.Congestion,
				UDPRelayMode:                p.UDPRelay,
				ZeroRTTHandshake:            p.ZeroRTT,
				OutboundTLSOptionsContainer: option.OutboundTLSOptionsContainer{TLS: tlsCfg},
			},
		}, nil

	case ProtoSSH:
		sshOpts := &option.SSHOutboundOptions{
			DialerOptions:        egressDialer,
			ServerOptions:        srv,
			User:                 p.Username,
			Password:             p.Password,
			PrivateKeyPassphrase: p.Passphrase,
		}
		if p.PrivateKey != "" {
			sshOpts.PrivateKey = badoption.Listable[string]{p.PrivateKey}
		}
		return option.Outbound{
			Type:    "ssh",
			Tag:     "proxy",
			Options: sshOpts,
		}, nil

	default:
		return option.Outbound{}, fmt.Errorf("profiles: unsupported protocol %q", p.Protocol)
	}
}

func buildWireGuardEndpoint(p Profile) (option.Endpoint, error) {
	if p.WireGuard == nil {
		return option.Endpoint{}, errors.New("profiles: missing wireguard configuration")
	}
	wg := p.WireGuard
	var prefixes []netip.Prefix
	for _, raw := range wg.LocalAddresses {
		s := strings.TrimSpace(raw)
		if !strings.Contains(s, "/") {
			if strings.Contains(s, ":") {
				s += "/128"
			} else {
				s += "/32"
			}
		}
		if pref, err := netip.ParsePrefix(s); err == nil {
			prefixes = append(prefixes, pref)
		}
	}
	if len(prefixes) == 0 {
		prefixes = []netip.Prefix{netip.MustParsePrefix("172.16.0.2/32")}
	}
	mtu := wg.MTU
	if mtu == 0 {
		mtu = 1280
	}
	return option.Endpoint{
		Type: "wireguard",
		Tag:  "proxy",
		Options: &option.WireGuardEndpointOptions{
			Address:    badoption.Listable[netip.Prefix](prefixes),
			PrivateKey: wg.PrivateKey,
			MTU:        mtu,
			Peers: []option.WireGuardPeer{
				{
					Address:                     p.Server,
					Port:                        uint16(p.Port),
					PublicKey:                   wg.PeerPublicKey,
					PreSharedKey:                wg.PreSharedKey,
					AllowedIPs:                  badoption.Listable[netip.Prefix]{netip.MustParsePrefix("0.0.0.0/0"), netip.MustParsePrefix("::/0")},
					PersistentKeepaliveInterval: wg.Keepalive,
					Reserved:                    wg.Reserved,
				},
			},
		},
	}, nil
}

func buildOpenVPNEndpoint(p Profile) (option.Endpoint, error) {
	if p.OpenVPN == nil {
		return option.Endpoint{}, errors.New("profiles: missing openvpn configuration")
	}
	ov := p.OpenVPN
	var remotes []option.OpenVPNRemoteOptions
	for i, hp := range ov.Servers {
		h, pStr, err := net.SplitHostPort(hp)
		if err != nil {
			continue
		}
		pn, _ := strconv.Atoi(pStr)
		if pn <= 0 {
			pn = 1194
		}
		netProto := ov.Network
		if i < len(ov.ServerNetworks) && ov.ServerNetworks[i] != "" {
			netProto = ov.ServerNetworks[i]
		}
		remotes = append(remotes, option.OpenVPNRemoteOptions{
			ServerOptions: option.ServerOptions{Server: h, ServerPort: uint16(pn)},
			Network:       netProto,
		})
	}
	if len(remotes) == 0 && p.Server != "" {
		remotes = append(remotes, option.OpenVPNRemoteOptions{
			ServerOptions: option.ServerOptions{Server: p.Server, ServerPort: uint16(p.Port)},
			Network:       ov.Network,
		})
	}
	tlsOpts := &option.OpenVPNOutboundTLSOptions{}
	if name := strings.TrimSpace(ov.VerifyX509Name); name != "" {
		tlsOpts.ServerName = name
		nameType := strings.TrimSpace(ov.VerifyX509NameType)
		if nameType == "" {
			nameType = "name"
		}
		tlsOpts.ServerNameType = nameType
	}
	if ov.CA != "" {
		tlsOpts.Certificate = badoption.Listable[string]{ov.CA}
	}
	if ov.Cert != "" {
		tlsOpts.ClientCertificate = badoption.Listable[string]{ov.Cert}
	}
	if ov.Key != "" {
		tlsOpts.ClientKey = badoption.Listable[string]{ov.Key}
	}
	if ov.TLSAuth != "" && ov.TLSAuthType != "" {
		tlsOpts.ControlWrap = &option.OpenVPNControlWrapOptions{
			Type:      ov.TLSAuthType,
			Key:       badoption.Listable[string]{ov.TLSAuth},
			Direction: ov.KeyDir,
		}
	}
	mode := ov.Mode
	if mode == "" {
		mode = "tls"
	}
	dataCiphers := append([]string(nil), ov.DataCiphers...)
	dataCiphersFallback := strings.TrimSpace(ov.DataCiphersFallback)
	staticCipher := ""
	if mode == "tls" {
		// sing-box v1.14+ strictly forbids `cipher` in TLS mode; legacy .ovpn
		// `cipher <alg>` directives belong in `data_ciphers` / `data_ciphers_fallback`.
		if c := strings.TrimSpace(ov.Cipher); c != "" {
			if dataCiphersFallback == "" {
				dataCiphersFallback = c
			}
			hasCipher := false
			for _, dc := range dataCiphers {
				if strings.EqualFold(dc, c) {
					hasCipher = true
					break
				}
			}
			if !hasCipher {
				dataCiphers = append(dataCiphers, c)
			}
		}
	} else {
		staticCipher = ov.Cipher
		tlsOpts = nil
	}
	return option.Endpoint{
		Type: "openvpn-client",
		Tag:  "proxy",
		Options: &option.OpenVPNClientEndpointOptions{
			Mode:                mode,
			Network:             ov.Network,
			Servers:             remotes,
			Username:            ov.Username,
			Password:            ov.Password,
			Cipher:              staticCipher,
			DataCiphers:         badoption.Listable[string](dataCiphers),
			DataCiphersFallback: dataCiphersFallback,
			Compression:         ov.Compression,
			CompressionLZO:      ov.CompressionLZO,
			Auth:                ov.Auth,
			TLS:                 tlsOpts,
		},
	}, nil
}

// PingProfile measures connection latency (ms) for a profile. For TCP-based
// protocols without probeURL, a TCP handshake measures reachability. For UDP/tunnel
// protocols (WARP, WireGuard, Hysteria2, TUIC, UDP OpenVPN) or when probeURL is
// provided, a real tunnel probe verifies handshake + data flow.
func PingProfile(ctx context.Context, p Profile, probeURL string) int {
	return pingProfileInternal(ctx, p, probeURL, false)
}

func pingProfileUDPOnly(ctx context.Context, p Profile) int {
	return pingProfileInternal(ctx, p, "", true)
}

func pingProfileInternal(ctx context.Context, p Profile, probeURL string, disableMASQUEEnroll bool) int {
	if p.Protocol == ProtoIKEv2 {
		host := p.Server
		if p.IKEv2 != nil && strings.TrimSpace(p.IKEv2.RemoteIP) != "" {
			host = strings.TrimSpace(p.IKEv2.RemoteIP)
		}
		port := p.Port
		if port <= 0 {
			port = 500
		}
		return pingIKEv2UDP(ctx, host, port)
	}
	totalBudget := 8 * time.Second
	dialBudget := 5 * time.Second
	if p.Protocol == ProtoOpenVPN {
		totalBudget = 13 * time.Second
		dialBudget = 10 * time.Second
	}
	pingCtx, cancel := context.WithTimeout(ctx, totalBudget)
	defer cancel()

	isUDPOnly := p.Protocol == ProtoWARP ||
		p.Protocol == ProtoMASQUE ||
		p.Protocol == ProtoWireGuard ||
		p.Protocol == ProtoHysteria2 ||
		p.Protocol == ProtoTUIC ||
		p.Protocol == ProtoOpenVPN

	if probeURL == "" && !isUDPOnly {
		// Real TCP handshake to the proxy server endpoint validates reachability quickly.
		addr := net.JoinHostPort(p.Server, strconv.Itoa(p.Port))
		start := time.Now()
		d := egress.ClientDialer(4 * time.Second)
		conn, err := d.DialContext(pingCtx, "tcp", addr)
		if err != nil {
			return -1
		}
		_ = conn.Close()
		rtt := int(time.Since(start).Milliseconds())
		if rtt <= 0 {
			rtt = 1
		}
		return rtt
	}

	eng, err := StartEngine(pingCtx, p, EngineOptions{
		DialTimeout:         dialBudget,
		DisableMASQUEEnroll: disableMASQUEEnroll,
	})
	if err != nil {
		return -1
	}
	defer eng.Close()

	if probeURL == "" {
		// Lightweight TLS port reachability through the active UDP/WireGuard tunnel
		// proves real tunnel handshake + routing without HTTP-only censorship sensitivity.
		start := time.Now()
		conn, err := eng.OpenTunnelContext(pingCtx, "1.1.1.1:443")
		if err != nil {
			return -1
		}
		_ = conn.Close()
		rtt := int(time.Since(start).Milliseconds())
		if rtt <= 0 {
			rtt = 1
		}
		return rtt
	}

	client := &http.Client{
		Timeout: 5 * time.Second,
		Transport: &http.Transport{
			DialContext: func(_ context.Context, _, addr string) (net.Conn, error) {
				return eng.OpenTunnel(addr)
			},
		},
	}
	start := time.Now()
	req, err := http.NewRequestWithContext(pingCtx, http.MethodGet, probeURL, nil)
	if err != nil {
		return -1
	}
	resp, err := client.Do(req)
	if err != nil {
		return -1
	}
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 4096))
	_ = resp.Body.Close()
	rtt := int(time.Since(start).Milliseconds())
	if rtt <= 0 {
		rtt = 1
	}
	return rtt
}

// BatchPing measures latency concurrently across all provided profiles, upgrades
// legacy Cloudflare WARP profiles with MASQUE credentials once up front if needed,
// probes fallback WARP ports (2408/500/4500/1701) when the primary port is blocked,
// enriches missing GeoIP country flags, and returns the updated slice.
func BatchPing(ctx context.Context, list []Profile, probeURL string, concurrency int) []Profile {
	return BatchPingSubset(ctx, list, nil, probeURL, concurrency)
}

// BatchPingSubset measures latency concurrently across targetIDs (or all profiles
// when targetIDs is empty), preserving untouched profiles intact.
func BatchPingSubset(ctx context.Context, list []Profile, targetIDs []string, probeURL string, concurrency int) []Profile {
	if concurrency <= 0 {
		concurrency = 6
	}
	var want map[string]struct{}
	if len(targetIDs) > 0 {
		want = make(map[string]struct{}, len(targetIDs))
		for _, id := range targetIDs {
			id = strings.TrimSpace(id)
			if id != "" {
				want[id] = struct{}{}
			}
		}
	}
	out := EnrichProfilesGeoIP(ctx, list, nil)

	// Pre-enroll MASQUE once for any targeted legacy Cloudflare WARP profile missing MASQUE
	// so parallel pinging never triggers concurrent Cloudflare /reg requests.
	var sharedMasque *MASQUEConfig
	for i := range out {
		if len(want) > 0 {
			if _, ok := want[out[i].ID]; !ok {
				continue
			}
		}
		if out[i].Protocol == ProtoWARP && out[i].MASQUE == nil && isCloudflareWARPServer(out[i].Server) && !isLoopbackServer(out[i].Server) {
			if sharedMasque == nil {
				regCtx, cancelReg := context.WithTimeout(ctx, 18*time.Second)
				if mProf, err := RegisterMASQUE(regCtx, nil, "", ""); err == nil && mProf.MASQUE != nil {
					sharedMasque = mProf.MASQUE
				}
				cancelReg()
			}
			if sharedMasque != nil {
				cp := *sharedMasque
				out[i].MASQUE = &cp
			}
		}
	}

	sem := make(chan struct{}, concurrency)
	var wg sync.WaitGroup
	now := time.Now().Unix()

	for i := range out {
		if len(want) > 0 {
			if _, ok := want[out[i].ID]; !ok {
				continue
			}
		}
		wg.Add(1)
		go func(idx int) {
			defer wg.Done()
			select {
			case sem <- struct{}{}:
			case <-ctx.Done():
				return
			}
			defer func() { <-sem }()
			rtt := pingProfileInternal(ctx, out[idx], probeURL, true)
			if rtt <= 0 && out[idx].Protocol == ProtoWARP && out[idx].MASQUE == nil {
				for _, altPort := range warpFallbackPorts {
					if altPort == out[idx].Port {
						continue
					}
					candidate := out[idx]
					candidate.Port = altPort
					if altRTT := pingProfileInternal(ctx, candidate, probeURL, true); altRTT > 0 {
						out[idx].Port = altPort
						rtt = altRTT
						break
					}
				}
			} else if rtt <= 0 && out[idx].Protocol == ProtoMASQUE {
				for _, ep := range masqueFallbackEndpoints {
					if ep == out[idx].Server {
						continue
					}
					candidate := out[idx]
					candidate.Server = ep
					candidate.Port = defaultMASQUEPort
					if altRTT := pingProfileInternal(ctx, candidate, probeURL, true); altRTT > 0 {
						out[idx].Server = ep
						out[idx].Port = defaultMASQUEPort
						rtt = altRTT
						break
					}
				}
			}
			out[idx].LatencyMs = rtt
			out[idx].LastTestedAt = now
		}(i)
	}
	wg.Wait()
	return out
}

// SelectFastest returns the healthy profile with the lowest positive LatencyMs.
func SelectFastest(list []Profile) (Profile, bool) {
	var best Profile
	found := false
	sorted := append([]Profile(nil), list...)
	sort.SliceStable(sorted, func(i, j int) bool {
		li, lj := sorted[i].LatencyMs, sorted[j].LatencyMs
		if li <= 0 {
			return false
		}
		if lj <= 0 {
			return true
		}
		return li < lj
	})
	if len(sorted) > 0 && sorted[0].LatencyMs > 0 {
		best = sorted[0]
		found = true
	}
	return best, found
}
