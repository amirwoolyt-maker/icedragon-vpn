package profiles

import (
	"context"
	"crypto/tls"
	"errors"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"strings"
	"time"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/egress"
	utls "github.com/refraction-networking/utls"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/adapter/outbound"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-box/transport/v2raywebsocket"
	"github.com/sagernet/sing/common/buf"
	"github.com/sagernet/sing/common/bufio"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
	sHTTP "github.com/sagernet/sing/protocol/http"
	"github.com/sagernet/ws"
)

const (
	typeOpenVPNWrapOutbound = "ovpnwrap"
	tagOpenVPNWrap          = "ovpn-wrap"
)

type ovpnWrapOptions struct {
	option.DialerOptions
	Mode       string `json:"mode,omitempty"`
	ServerName string `json:"server_name,omitempty"`
	Path       string `json:"path,omitempty"`
}

func registerOVPNWrapOutbound(registry *outbound.Registry) {
	outbound.Register[ovpnWrapOptions](registry, typeOpenVPNWrapOutbound, newOVPNWrapOutbound)
}

// ovpnWrapOutbound wraps OpenVPN TCP streams inside either Windscribe's Stunnel
// (TLS camouflage via uTLS) or WStunnel (WSS WebSocket tunnel over HTTPS/443).
type ovpnWrapOutbound struct {
	outbound.Adapter
	opts ovpnWrapOptions
}

func newOVPNWrapOutbound(_ context.Context, _ adapter.Router, _ log.ContextLogger, tag string, options ovpnWrapOptions) (adapter.Outbound, error) {
	return &ovpnWrapOutbound{
		Adapter: outbound.NewAdapter(typeOpenVPNWrapOutbound, tag, []string{N.NetworkTCP}, nil),
		opts:    options,
	}, nil
}

func (o *ovpnWrapOutbound) dialTimeout(ctx context.Context) time.Duration {
	if dl, ok := ctx.Deadline(); ok {
		if rem := time.Until(dl); rem > 0 && rem < 10*time.Second {
			return rem
		}
	}
	return 10 * time.Second
}

func (o *ovpnWrapOutbound) dialPhysicalTCP(ctx context.Context, destination M.Socksaddr) (net.Conn, error) {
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
	return egress.ClientDialer(o.dialTimeout(ctx)).DialContext(ctx, "tcp", target)
}

func (o *ovpnWrapOutbound) DialContext(ctx context.Context, network string, destination M.Socksaddr) (net.Conn, error) {
	if N.NetworkName(network) != N.NetworkTCP {
		return nil, errors.New("profiles: openvpn stealth/wstunnel requires TCP")
	}
	rawConn, err := o.dialPhysicalTCP(ctx, destination)
	if err != nil {
		return nil, err
	}

	sni := strings.TrimSpace(o.opts.ServerName)
	if sni == "" && destination.IsDomain() {
		sni = destination.Fqdn
	}

	mode := strings.ToLower(strings.TrimSpace(o.opts.Mode))
	switch mode {
	case "stunnel":
		// Match Windscribe's stunnel wrapper: randomized ALPN uTLS ClientHello
		// without SAN verification on the stunnel wrapper itself; the inner
		// OpenVPN control channel still verifies the official CA + verify-x509-name.
		uConn := utls.UClient(rawConn, &utls.Config{
			InsecureSkipVerify: true,
			ServerName:         sni,
		}, utls.HelloRandomizedALPN)
		if err := uConn.HandshakeContext(ctx); err != nil {
			_ = rawConn.Close()
			return nil, err
		}
		return uConn, nil

	case "wstunnel":
		if sni == "" {
			sni = destination.AddrString()
		}
		tlsConn := tls.Client(rawConn, &tls.Config{
			InsecureSkipVerify: true,
			ServerName:         sni,
			NextProtos:         []string{"http/1.1"},
		})
		if err := tlsConn.HandshakeContext(ctx); err != nil {
			_ = rawConn.Close()
			return nil, err
		}
		wsPath := strings.TrimSpace(o.opts.Path)
		if wsPath == "" {
			wsPath = "/tcp/127.0.0.1/1194"
		}
		if !strings.HasPrefix(wsPath, "/") {
			wsPath = "/" + wsPath
		}
		port := destination.Port
		if port == 0 {
			port = 443
		}
		var reqURL url.URL
		reqURL.Scheme = "wss"
		reqURL.Host = net.JoinHostPort(sni, itoa(int(port)))
		if err := sHTTP.URLSetPath(&reqURL, wsPath); err != nil {
			_ = tlsConn.Close()
			return nil, err
		}
		headers := make(http.Header)
		headers.Set("User-Agent", "Go-http-client/1.1")
		stop := context.AfterFunc(ctx, func() { _ = tlsConn.Close() })
		reader, _, err := ws.Dialer{Header: ws.HandshakeHeaderHTTP(headers)}.Upgrade(tlsConn, &reqURL)
		if !stop() && ctx.Err() != nil {
			err = ctx.Err()
		}
		if err != nil {
			_ = tlsConn.Close()
			return nil, err
		}
		var wrapped net.Conn = tlsConn
		if reader != nil && reader.Buffered() > 0 {
			buffer := buf.NewSize(reader.Buffered())
			if _, rerr := buffer.ReadFullFrom(reader, buffer.FreeLen()); rerr != nil {
				buffer.Release()
				_ = tlsConn.Close()
				return nil, rerr
			}
			wrapped = bufio.NewCachedConn(tlsConn, buffer)
		}
		return &wsDeadlineConn{
			WebsocketConn: v2raywebsocket.NewConn(wrapped, nil, ws.StateClientSide),
			raw:           tlsConn,
		}, nil

	default:
		return rawConn, nil
	}
}

func (o *ovpnWrapOutbound) ListenPacket(_ context.Context, _ M.Socksaddr) (net.PacketConn, error) {
	return nil, errors.New("profiles: openvpn stealth/wstunnel does not support UDP")
}

type wsDeadlineConn struct {
	*v2raywebsocket.WebsocketConn
	raw net.Conn
}

func (c *wsDeadlineConn) SetDeadline(t time.Time) error {
	return c.raw.SetDeadline(t)
}

func (c *wsDeadlineConn) SetReadDeadline(t time.Time) error {
	return c.raw.SetReadDeadline(t)
}

func (c *wsDeadlineConn) SetWriteDeadline(t time.Time) error {
	return c.raw.SetWriteDeadline(t)
}

func itoa(n int) string {
	if n == 443 {
		return "443"
	}
	if n == 0 {
		return "0"
	}
	var digits [20]byte
	i := len(digits)
	neg := n < 0
	if neg {
		n = -n
	}
	for n > 0 {
		i--
		digits[i] = byte('0' + n%10)
		n /= 10
	}
	if neg {
		i--
		digits[i] = '-'
	}
	return string(digits[i:])
}
