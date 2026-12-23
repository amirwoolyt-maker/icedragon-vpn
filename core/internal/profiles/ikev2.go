package profiles

import (
	"context"
	"errors"
	"net"
	"strconv"
	"strings"
	"time"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/egress"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/ikev2"
)

// pingIKEv2UDP sends a standards-compliant RFC 7296 IKE_SA_INIT probe containing
// our real supported cryptographic proposals, ECP-256 KE, and nonce over UDP and
// measures round-trip latency only when the responder echoes our Initiator SPI
// and returns a compatible SA proposal (or supported INVALID_KE_PAYLOAD).
func pingIKEv2UDP(ctx context.Context, host string, port int) int {
	host = strings.TrimSpace(host)
	if host == "" {
		return -1
	}
	if port <= 0 {
		port = 500
	}
	target := net.JoinHostPort(host, strconv.Itoa(port))
	pctx, cancel := context.WithTimeout(ctx, 4500*time.Millisecond)
	defer cancel()

	pkt, err := ikev2.BuildProbeInit()
	if err != nil {
		return -1
	}
	wire := pkt
	if port == 4500 {
		// RFC 3948 non-ESP marker for NAT-T UDP 4500.
		wire = make([]byte, 4+len(pkt))
		copy(wire[4:], pkt)
	}

	d := egress.ClientDialer(4 * time.Second)
	conn, err := d.DialContext(pctx, "udp", target)
	if err != nil {
		return -1
	}
	defer conn.Close()

	if dl, ok := pctx.Deadline(); ok {
		_ = conn.SetDeadline(dl)
	}
	start := time.Now()
	if _, err := conn.Write(wire); err != nil {
		return -1
	}
	var resp [2048]byte
	n, err := conn.Read(resp[:])
	if err != nil || n < 28 {
		return -1
	}
	if !ikev2.ValidateProbeInitResponse(pkt, resp[:n]) {
		return -1
	}
	rtt := int(time.Since(start).Milliseconds())
	if rtt <= 0 {
		rtt = 1
	}
	return rtt
}

func validateIKEv2Profile(p Profile) error {
	if p.IKEv2 == nil || strings.TrimSpace(p.IKEv2.Username) == "" || strings.TrimSpace(p.IKEv2.Password) == "" {
		return errors.New("profiles: missing Windscribe IKEv2 server credentials; refresh your Windscribe account or switch protocol to WireGuard")
	}
	if strings.TrimSpace(p.Server) == "" && strings.TrimSpace(p.IKEv2.RemoteHost) == "" {
		return errors.New("profiles: missing IKEv2 server hostname")
	}
	return nil
}
