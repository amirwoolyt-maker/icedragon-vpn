package profiles

import (
	"context"
	"crypto/rand"
	"encoding/binary"
	"errors"
	"net"
	"net/url"
	"strconv"
	"strings"
	"sync"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/adapter/outbound"
	"github.com/sagernet/sing-box/common/dialer"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing/common/logger"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
)

const typeAmneziaOutbound = "awg"

type awgOutboundOptions struct {
	option.DialerOptions
	AmneziaWGParams
}

func registerAWGOutbound(registry *outbound.Registry) {
	outbound.Register[awgOutboundOptions](registry, typeAmneziaOutbound, newAWGOutbound)
}

type awgOutbound struct {
	outbound.Adapter
	logger logger.ContextLogger
	dialer N.Dialer
	params AmneziaWGParams
}

func newAWGOutbound(ctx context.Context, _ adapter.Router, logger log.ContextLogger, tag string, options awgOutboundOptions) (adapter.Outbound, error) {
	innerDialer, err := dialer.NewWithOptions(dialer.Options{
		Context:        ctx,
		Options:        options.DialerOptions,
		RemoteIsDomain: true,
		DirectOutbound: true,
	})
	if err != nil {
		return nil, err
	}
	return &awgOutbound{
		Adapter: outbound.NewAdapter(typeAmneziaOutbound, tag, []string{N.NetworkUDP, N.NetworkTCP}, nil),
		logger:  logger,
		dialer:  innerDialer,
		params:  options.AmneziaWGParams,
	}, nil
}

func (o *awgOutbound) DialContext(ctx context.Context, network string, destination M.Socksaddr) (net.Conn, error) {
	return o.dialer.DialContext(ctx, network, destination)
}

func (o *awgOutbound) ListenPacket(ctx context.Context, destination M.Socksaddr) (net.PacketConn, error) {
	pc, err := o.dialer.ListenPacket(ctx, destination)
	if err != nil {
		return nil, err
	}
	return newAWGPacketConn(pc, o.params), nil
}

// awgPacketConn wraps a WireGuard UDP socket with AmneziaWG 1.0 packet obfuscation:
// junk pre-initiation bursts (Jc, Jmin..Jmax), initiation/response padding (S1/S2),
// and custom 32-bit LE message type headers (H1..H4).
type awgPacketConn struct {
	net.PacketConn
	params AmneziaWGParams
	mu     sync.Mutex
}

func newAWGPacketConn(inner net.PacketConn, params AmneziaWGParams) *awgPacketConn {
	if params.Jmin < 0 {
		params.Jmin = 0
	}
	if params.Jmax < params.Jmin {
		params.Jmax = params.Jmin
	}
	if params.Jmax > 1280 {
		params.Jmax = 1280
	}
	if params.S1 < 0 {
		params.S1 = 0
	} else if params.S1 > 1280 {
		params.S1 = 1280
	}
	if params.S2 < 0 {
		params.S2 = 0
	} else if params.S2 > 1280 {
		params.S2 = 1280
	}
	if params.Jc < 0 {
		params.Jc = 0
	}
	if params.Jc > 32 {
		params.Jc = 32
	}
	return &awgPacketConn{
		PacketConn: inner,
		params:     params,
	}
}

func (c *awgPacketConn) effectiveH(v, def uint32) uint32 {
	if v == 0 {
		return def
	}
	return v
}

func randomBytes(n int) []byte {
	if n <= 0 {
		return nil
	}
	b := make([]byte, n)
	_, _ = rand.Read(b)
	return b
}

func randomJunkLen(minLen, maxLen int) int {
	if maxLen <= minLen {
		if minLen <= 0 {
			return 16
		}
		return minLen
	}
	var rb [2]byte
	_, _ = rand.Read(rb[:])
	span := maxLen - minLen + 1
	return minLen + int(binary.LittleEndian.Uint16(rb[:]))%span
}

func (c *awgPacketConn) WriteTo(p []byte, addr net.Addr) (int, error) {
	if len(p) < 4 || !c.params.HasCustomObfuscation() {
		return c.PacketConn.WriteTo(p, addr)
	}
	msgType := p[0]
	switch msgType {
	case 1: // Handshake initiation (148 bytes)
		if c.params.Jc > 0 {
			c.mu.Lock()
			for i := 0; i < c.params.Jc; i++ {
				jLen := randomJunkLen(c.params.Jmin, c.params.Jmax)
				junk := randomBytes(jLen)
				_, _ = c.PacketConn.WriteTo(junk, addr)
			}
			c.mu.Unlock()
		}
		s1 := c.params.S1
		out := make([]byte, s1+len(p))
		if s1 > 0 {
			_, _ = rand.Read(out[:s1])
		}
		copy(out[s1:], p)
		binary.LittleEndian.PutUint32(out[s1:s1+4], c.effectiveH(c.params.H1, 1))
		if _, err := c.PacketConn.WriteTo(out, addr); err != nil {
			return 0, err
		}
		return len(p), nil

	case 2: // Handshake response (92 bytes)
		s2 := c.params.S2
		out := make([]byte, s2+len(p))
		if s2 > 0 {
			_, _ = rand.Read(out[:s2])
		}
		copy(out[s2:], p)
		binary.LittleEndian.PutUint32(out[s2:s2+4], c.effectiveH(c.params.H2, 2))
		if _, err := c.PacketConn.WriteTo(out, addr); err != nil {
			return 0, err
		}
		return len(p), nil

	case 3: // Cookie reply (64 bytes)
		out := append([]byte(nil), p...)
		binary.LittleEndian.PutUint32(out[:4], c.effectiveH(c.params.H3, 3))
		if _, err := c.PacketConn.WriteTo(out, addr); err != nil {
			return 0, err
		}
		return len(p), nil

	case 4: // Transport data (>= 32 bytes)
		out := append([]byte(nil), p...)
		binary.LittleEndian.PutUint32(out[:4], c.effectiveH(c.params.H4, 4))
		if _, err := c.PacketConn.WriteTo(out, addr); err != nil {
			return 0, err
		}
		return len(p), nil

	default:
		return c.PacketConn.WriteTo(p, addr)
	}
}

func (c *awgPacketConn) ReadFrom(p []byte) (int, net.Addr, error) {
	if !c.params.HasCustomObfuscation() {
		return c.PacketConn.ReadFrom(p)
	}
	pad := c.params.S1
	if c.params.S2 > pad {
		pad = c.params.S2
	}
	bufLen := len(p) + pad + 64
	if bufLen < 2048 {
		bufLen = 2048
	}
	buf := make([]byte, bufLen)
	h1 := c.effectiveH(c.params.H1, 1)
	h2 := c.effectiveH(c.params.H2, 2)
	h3 := c.effectiveH(c.params.H3, 3)
	h4 := c.effectiveH(c.params.H4, 4)

	for {
		n, addr, err := c.PacketConn.ReadFrom(buf)
		if err != nil {
			return n, addr, err
		}
		raw := buf[:n]
		if n == c.params.S1+148 && binary.LittleEndian.Uint32(raw[c.params.S1:c.params.S1+4]) == h1 {
			if len(p) < 148 {
				return 0, addr, errors.New("amnezia: short read buffer for initiation")
			}
			copy(p, raw[c.params.S1:c.params.S1+148])
			binary.LittleEndian.PutUint32(p[:4], 1)
			return 148, addr, nil
		}
		if n == c.params.S2+92 && binary.LittleEndian.Uint32(raw[c.params.S2:c.params.S2+4]) == h2 {
			if len(p) < 92 {
				return 0, addr, errors.New("amnezia: short read buffer for response")
			}
			copy(p, raw[c.params.S2:c.params.S2+92])
			binary.LittleEndian.PutUint32(p[:4], 2)
			return 92, addr, nil
		}
		if n == 64 && binary.LittleEndian.Uint32(raw[:4]) == h3 {
			if len(p) < 64 {
				return 0, addr, errors.New("amnezia: short read buffer for cookie")
			}
			copy(p, raw)
			binary.LittleEndian.PutUint32(p[:4], 3)
			return 64, addr, nil
		}
		if n >= 32 && binary.LittleEndian.Uint32(raw[:4]) == h4 {
			if len(p) < n {
				return 0, addr, errors.New("amnezia: short read buffer for transport packet")
			}
			copy(p, raw)
			binary.LittleEndian.PutUint32(p[:4], 4)
			return n, addr, nil
		}
		// Ignore unrelated/junk UDP datagrams sent during AWG handshake
	}
}

// BuildWireGuardShareURI encodes a WireGuard / AmneziaWG / WARP profile into a
// shareable wg:// URI usable for copying and QR code export.
func BuildWireGuardShareURI(p Profile) string {
	if p.WireGuard == nil || p.Server == "" || p.Port <= 0 {
		return p.RawURI
	}
	wg := p.WireGuard
	q := url.Values{}
	if wg.PeerPublicKey != "" {
		q.Set("publickey", wg.PeerPublicKey)
	}
	if wg.PreSharedKey != "" {
		q.Set("presharedkey", wg.PreSharedKey)
	}
	if len(wg.LocalAddresses) > 0 {
		q.Set("address", strings.Join(wg.LocalAddresses, ","))
	}
	if wg.MTU > 0 {
		q.Set("mtu", strconv.Itoa(int(wg.MTU)))
	}
	if len(wg.Reserved) > 0 {
		parts := make([]string, len(wg.Reserved))
		for i, r := range wg.Reserved {
			parts[i] = strconv.Itoa(int(r))
		}
		q.Set("reserved", strings.Join(parts, ","))
	}
	if wg.AWG != nil && wg.AWG.HasCustomObfuscation() {
		a := wg.AWG
		if a.Jc > 0 {
			q.Set("jc", strconv.Itoa(a.Jc))
		}
		if a.Jmin > 0 {
			q.Set("jmin", strconv.Itoa(a.Jmin))
		}
		if a.Jmax > 0 {
			q.Set("jmax", strconv.Itoa(a.Jmax))
		}
		if a.S1 > 0 {
			q.Set("s1", strconv.Itoa(a.S1))
		}
		if a.S2 > 0 {
			q.Set("s2", strconv.Itoa(a.S2))
		}
		if a.H1 > 0 {
			q.Set("h1", strconv.FormatUint(uint64(a.H1), 10))
		}
		if a.H2 > 0 {
			q.Set("h2", strconv.FormatUint(uint64(a.H2), 10))
		}
		if a.H3 > 0 {
			q.Set("h3", strconv.FormatUint(uint64(a.H3), 10))
		}
		if a.H4 > 0 {
			q.Set("h4", strconv.FormatUint(uint64(a.H4), 10))
		}
	}
	u := &url.URL{
		Scheme:   "wg",
		User:     url.User(wg.PrivateKey),
		Host:     net.JoinHostPort(p.Server, strconv.Itoa(p.Port)),
		RawQuery: q.Encode(),
		Fragment: p.Name,
	}
	return u.String()
}
