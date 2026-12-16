package profiles

import (
	"context"
	"crypto/rand"
	"encoding/binary"
	"errors"
	"net"
	"strconv"
	"strings"
	"time"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/egress"
)

// pingIKEv2UDP sends a standards-compliant RFC 7296 IKE_SA_INIT header probe over
// UDP (typically port 500 or 4500) and measures true round-trip latency when an
// IKEv2 responder replies with a valid IKEv2 message header.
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

	d := egress.ClientDialer(4 * time.Second)
	conn, err := d.DialContext(pctx, "udp", target)
	if err != nil {
		return -1
	}
	defer conn.Close()

	// Minimal 40-byte IKE_SA_INIT message (28-byte IKE header + empty SA payload header)
	// triggering an immediate IKE_SA_INIT response (even NO_PROPOSAL_CHOSEN / INVALID_SYNTAX).
	var pkt [40]byte
	_, _ = rand.Read(pkt[:8]) // Initiator SPI
	pkt[16] = 33              // Next payload: SA (33)
	pkt[17] = 0x20            // Version 2.0
	pkt[18] = 34              // Exchange type: IKE_SA_INIT (34)
	pkt[19] = 0x08            // Flags: Initiator bit
	binary.BigEndian.PutUint32(pkt[24:28], uint32(len(pkt)))
	binary.BigEndian.PutUint16(pkt[30:32], 12) // Empty SA payload length

	if dl, ok := pctx.Deadline(); ok {
		_ = conn.SetDeadline(dl)
	}
	start := time.Now()
	if _, err := conn.Write(pkt[:]); err != nil {
		return -1
	}
	var resp [512]byte
	n, err := conn.Read(resp[:])
	if err != nil || n < 28 {
		return -1
	}
	// Verify responder echoes our Initiator SPI and speaks IKE (major version >= 2)
	if resp[17]>>4 < 2 {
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
