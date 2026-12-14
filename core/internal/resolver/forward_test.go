package resolver

import (
	"context"
	"net/netip"
	"testing"
	"time"

	"golang.org/x/net/dns/dnsmessage"
)

func TestForwardOrderedFailsOverFromPoisonedOrDeadToHealthy(t *testing.T) {
	poisoned := startUDPDNS(t, [4]byte{10, 10, 34, 35})
	healthy := startUDPDNS(t, [4]byte{93, 184, 216, 34})

	query, _, err := BuildTypeAQuery("example.com.")
	if err != nil {
		t.Fatal(err)
	}

	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()

	// Dead port -> poisoned responder -> healthy responder: must fail over to healthy!
	reply, src, err := ForwardOrdered(ctx, []string{
		"udp://127.0.0.1:1",
		"udp://" + poisoned,
		"udp://" + healthy,
	}, query)
	if err != nil {
		t.Fatalf("ForwardOrdered failed: %v", err)
	}
	if src == "" {
		t.Fatal("expected non-empty winning source")
	}
	var msg dnsmessage.Message
	if err := msg.Unpack(reply); err != nil {
		t.Fatalf("unpack reply: %v", err)
	}
	if len(msg.Answers) != 1 {
		t.Fatalf("expected 1 answer, got %+v", msg.Answers)
	}
	gotIP := netip.AddrFrom4(msg.Answers[0].Body.(*dnsmessage.AResource).A)
	if gotIP != netip.MustParseAddr("93.184.216.34") {
		t.Fatalf("expected failover answer 93.184.216.34, got %s", gotIP)
	}
}
