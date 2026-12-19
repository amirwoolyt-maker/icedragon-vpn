package resolver

import (
	"context"
	"crypto/rand"
	"encoding/binary"
	"errors"
	"fmt"
	"net/http"
	"net/netip"
	"strings"
	"time"

	"golang.org/x/net/dns/dnsmessage"
)

// BuildTypeAQuery packs a standard recursive DNS Type A wire query for domain.
func BuildTypeAQuery(domain string) ([]byte, uint16, error) {
	domain = strings.TrimSpace(domain)
	if domain == "" {
		domain = "example.com."
	}
	if !strings.HasSuffix(domain, ".") {
		domain += "."
	}
	name, err := dnsmessage.NewName(domain)
	if err != nil {
		return nil, 0, fmt.Errorf("invalid DNS probe domain %q: %w", domain, err)
	}
	var rnd [2]byte
	_, _ = rand.Read(rnd[:])
	id := binary.BigEndian.Uint16(rnd[:])
	if id == 0 {
		id = 0x4242
	}
	msg := dnsmessage.Message{
		Header: dnsmessage.Header{
			ID:               id,
			RecursionDesired: true,
		},
		Questions: []dnsmessage.Question{{
			Name:  name,
			Type:  dnsmessage.TypeA,
			Class: dnsmessage.ClassINET,
		}},
	}
	packed, err := msg.Pack()
	if err != nil {
		return nil, 0, err
	}
	return packed, id, nil
}

// ProbeSpec sends one live DNS wire query to spec (https://, tls://, udp://,
// tcp://, or plain IP) for domain, verifying non-poisoned healthy resolution
// and returning the measured round-trip duration.
func ProbeSpec(ctx context.Context, client *http.Client, spec, domain string) (latency time.Duration, addrs []netip.Addr, poisoned bool, err error) {
	srv, err := parseServer(spec)
	if err != nil {
		return 0, nil, false, err
	}
	if doh, ok := srv.(*dohServer); ok && client != nil {
		srv = &dohServer{url: doh.url, client: client}
	}
	raw, id, err := BuildTypeAQuery(domain)
	if err != nil {
		return 0, nil, false, err
	}
	started := time.Now()
	replyBytes, err := srv.exchange(ctx, raw)
	latency = time.Since(started)
	if err != nil {
		return latency, nil, false, err
	}
	var reply dnsmessage.Message
	if err := reply.Unpack(replyBytes); err != nil {
		return latency, nil, false, fmt.Errorf("malformed DNS reply: %w", err)
	}
	if !reply.Response {
		return latency, nil, false, errors.New("DNS packet is not a response")
	}
	// DoH responses per RFC 8484 often reset ID to 0; UDP/DoT preserve ID or 0.
	if reply.Header.ID != 0 && reply.Header.ID != id {
		if _, isDoH := srv.(*dohServer); !isDoH {
			return latency, nil, false, errors.New("DNS transaction ID mismatch")
		}
	}
	if reply.RCode != dnsmessage.RCodeSuccess {
		return latency, nil, false, fmt.Errorf("DNS rcode %s", reply.RCode.String())
	}
	var hasCNAME bool
	for _, ans := range reply.Answers {
		switch body := ans.Body.(type) {
		case *dnsmessage.AResource:
			ip := netip.AddrFrom4(body.A)
			if IsBlockPage(ip) {
				poisoned = true
			}
			addrs = append(addrs, ip)
		case *dnsmessage.CNAMEResource:
			hasCNAME = true
		}
	}
	if poisoned {
		return latency, addrs, true, errors.New("DNS response poisoned (block page IP)")
	}
	if len(addrs) == 0 && !hasCNAME {
		return latency, nil, false, errors.New("DNS reply contained no answer records")
	}
	return latency, addrs, false, nil
}

// ForwardOrdered relays a raw wire DNS query through specs in priority order,
// failing over automatically on transport errors, SERVFAIL/REFUSED, or block
// page poisoning.
func ForwardOrdered(ctx context.Context, specs []string, rawQuery []byte) ([]byte, string, error) {
	if len(specs) == 0 {
		return nil, "", errors.New("no upstream DNS servers configured")
	}
	var errs serverErrors
	perAttempt := 1800 * time.Millisecond
	if len(specs) == 1 {
		perAttempt = 4 * time.Second
	}
	for _, rawSpec := range specs {
		if ctx.Err() != nil {
			break
		}
		srv, err := parseServer(rawSpec)
		if err != nil {
			errs = append(errs, err)
			continue
		}
		attemptCtx, cancel := context.WithTimeout(ctx, perAttempt)
		replyBytes, err := srv.exchange(attemptCtx, rawQuery)
		cancel()
		if err != nil {
			errs = append(errs, fmt.Errorf("%s: %w", srv.String(), err))
			continue
		}
		var reply dnsmessage.Message
		if err := reply.Unpack(replyBytes); err != nil {
			errs = append(errs, fmt.Errorf("%s: malformed reply: %w", srv.String(), err))
			continue
		}
		var queryID uint16
		var hasQueryID bool
		if len(rawQuery) >= 2 {
			queryID = uint16(rawQuery[0])<<8 | uint16(rawQuery[1])
			hasQueryID = true
		}
		if !reply.Response {
			errs = append(errs, fmt.Errorf("%s: invalid reply flag or transaction ID", srv.String()))
			continue
		}
		_, isDoH := srv.(*dohServer)
		if hasQueryID && reply.ID != queryID {
			if isDoH && reply.ID == 0 && len(replyBytes) >= 2 {
				// RFC 8484 §4.1: DoH responders commonly reply with transaction ID 0.
				// Restore the original query ID so UDP/TCP callers accept the packet.
				patched := make([]byte, len(replyBytes))
				copy(patched, replyBytes)
				patched[0], patched[1] = rawQuery[0], rawQuery[1]
				replyBytes = patched
			} else {
				errs = append(errs, fmt.Errorf("%s: invalid reply flag or transaction ID", srv.String()))
				continue
			}
		}
		if reply.RCode == dnsmessage.RCodeServerFailure || reply.RCode == dnsmessage.RCodeRefused || reply.RCode == dnsmessage.RCodeFormatError {
			errs = append(errs, fmt.Errorf("%s: %s", srv.String(), reply.RCode.String()))
			continue
		}
		poisoned := false
		for _, ans := range reply.Answers {
			switch a := ans.Body.(type) {
			case *dnsmessage.AResource:
				if IsBlockPage(netip.AddrFrom4(a.A)) {
					poisoned = true
				}
			case *dnsmessage.AAAAResource:
				if IsBlockPage(netip.AddrFrom16(a.AAAA)) {
					poisoned = true
				}
			}
			if poisoned {
				break
			}
		}
		if poisoned {
			errs = append(errs, fmt.Errorf("%s: poisoned response", srv.String()))
			continue
		}
		return replyBytes, srv.String(), nil
	}
	if len(errs) == 0 {
		return nil, "", ctx.Err()
	}
	return nil, "", errs
}
