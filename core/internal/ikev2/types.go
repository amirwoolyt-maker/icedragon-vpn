// Package ikev2 implements a pure-Go, CGO-free IKEv2/IPsec initiator and test
// responder supporting EAP-MSCHAPv2, NAT-T UDP encapsulation (RFC 3948),
// IKEv2 message fragmentation (RFC 7383), RFC 7427 digital signatures, and
// ECP-256 / MODP-2048 key exchange in userspace.
//
// Core protocol structures are derived from the MIT-licensed govpn IKEv2 stack.
package ikev2

import (
	"context"
	"log"
	"net"
	"net/netip"
	"sync"
	"sync/atomic"
	"time"
)

const (
	defaultIKEPort  = 500
	defaultNATTPort = 4500
	defaultMTU      = 1400
	packetQueueSize = 1024
)

// Config configures a pure-Go userspace IKEv2 initiator.
type Config struct {
	Server      string
	IKEPort     int
	NATTPort    int
	DirectNATT  bool
	ResolveIPv4 func(ctx context.Context, host string) (net.IP, error)
	// ListenUDP optionally binds the initiator UDP socket (e.g. via egress.ListenUDP
	// so Android VpnService.protect / Windows IP_UNICAST_IF bypass the TUN interface).
	ListenUDP func(dst *net.UDPAddr) (*net.UDPConn, error)
	// LocalIPv4 optionally resolves the physical outbound IPv4 address for dst
	// (bypassing any active TUN route) for NAT_DETECTION_SOURCE_IP.
	LocalIPv4 func(dst *net.UDPAddr) (net.IP, error)

	// LocalID is sent in IDi. RemoteID is the expected responder identity.
	LocalID  string
	RemoteID string
	PSK      string

	// Username and Password select EAP-MSCHAPv2 authentication.
	Username   string
	Password   string
	CA         []byte
	ServerName string
	SkipVerify bool

	MTU     int
	Timeout time.Duration
	Logger  *log.Logger

	ForceEncapsulation        bool
	DisableForceEncapsulation bool
	AllowLegacyMODP1024       bool
}

// ServerConfig configures an in-process IKEv2 test responder.
type ServerConfig struct {
	ListenIP                  string
	PublicIP                  string
	IKEPort                   int
	NATTPort                  int
	DynamicPorts              bool
	Identity                  string
	Users                     map[string]string
	PasswordUsers             map[string]string
	Certificate               []byte
	PrivateKey                []byte
	PoolPrefix                string
	DNS                       []net.IP
	MTU                       int
	Logger                    *log.Logger
	DisableForceEncapsulation bool
	AllowLegacyMODP1024       bool
	FragmentThreshold         int
	UseDigitalSignatureAuth   bool
}

// Session represents an active userspace IKEv2/ESP tunnel carrying IPv4 packets.
type Session struct {
	LocalPrefix netip.Prefix
	DNSServers  []net.IP
	MTU         int

	outbound chan []byte
	inbound  chan []byte
	closed   chan struct{}
	isClosed atomic.Bool
	closeOnce sync.Once
	closeFn  func() error
	done     <-chan error
}

func newSession(local netip.Prefix, dns []net.IP, mtu int, closeFn func() error, done <-chan error) *Session {
	return &Session{
		LocalPrefix: local,
		DNSServers:  dns,
		MTU:         mtu,
		outbound:    make(chan []byte, packetQueueSize),
		inbound:     make(chan []byte, packetQueueSize),
		closed:      make(chan struct{}),
		closeFn:     closeFn,
		done:        done,
	}
}

// Done returns a channel that receives an error (or nil) if the underlying IKE/ESP
// transport terminates asynchronously.
func (s *Session) Done() <-chan error { return s.done }

// WriteOutbound queues an inner IPv4 packet from the local network stack to be
// encapsulated with ESP and transmitted to the responder.
func (s *Session) WriteOutbound(ctx context.Context, pkt []byte) error {
	if s.isClosed.Load() {
		return net.ErrClosed
	}
	cp := append([]byte(nil), pkt...)
	select {
	case s.outbound <- cp:
		return nil
	case <-ctx.Done():
		return ctx.Err()
	case <-s.closed:
		return net.ErrClosed
	}
}

// ReadInbound waits for and returns the next decrypted IPv4 packet arriving
// from the ESP tunnel.
func (s *Session) ReadInbound(ctx context.Context) ([]byte, error) {
	select {
	case pkt := <-s.inbound:
		return pkt, nil
	case <-ctx.Done():
		return nil, ctx.Err()
	case <-s.closed:
		return nil, net.ErrClosed
	}
}

func (s *Session) enqueueInbound(pkt []byte) {
	if s.isClosed.Load() {
		return
	}
	select {
	case s.inbound <- append([]byte(nil), pkt...):
	default:
		// Drop oldest packet cleanly when stack falls behind instead of stalling UDP loop.
		select {
		case <-s.inbound:
		default:
		}
		select {
		case s.inbound <- append([]byte(nil), pkt...):
		default:
		}
	}
}

func (s *Session) readOutbound(ctx context.Context) ([]byte, error) {
	select {
	case pkt := <-s.outbound:
		return pkt, nil
	case <-ctx.Done():
		return nil, ctx.Err()
	case <-s.closed:
		return nil, net.ErrClosed
	}
}

// closeQueues unblocks pending ReadInbound/WriteOutbound calls without invoking closeFn.
func (s *Session) closeQueues() {
	s.closeOnce.Do(func() {
		s.isClosed.Store(true)
		close(s.closed)
	})
}

// Close closes the tunnel session and notifies the responder with IKE DELETE.
func (s *Session) Close() error {
	var err error
	s.closeOnce.Do(func() {
		s.isClosed.Store(true)
		close(s.closed)
		if s.closeFn != nil {
			err = s.closeFn()
		}
	})
	return err
}
