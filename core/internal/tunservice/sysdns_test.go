package tunservice

import (
	"net"
	"reflect"
	"sync"
	"testing"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/tunapi"
)

func TestServerProtocol4SystemDNSLifecycleAndCrashCleanup(t *testing.T) {
	var mu sync.Mutex
	var applied []string
	var clearCount int

	s := NewServer(Config{Version: "2.0.0"})
	s.allowed = func(net.Conn) bool { return true }
	s.applySysDNS = func(servers []string) error {
		mu.Lock()
		defer mu.Unlock()
		applied = append([]string(nil), servers...)
		return nil
	}
	s.clearSysDNS = func() error {
		mu.Lock()
		defer mu.Unlock()
		clearCount++
		return nil
	}

	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.Close(); ln.Close() })
	go func() { _ = s.Serve(ln) }()

	dial := func() *tunapi.Conn {
		c, err := net.Dial("tcp", ln.Addr().String())
		if err != nil {
			t.Fatal(err)
		}
		tc := tunapi.NewConn(c)
		if err := tc.Send(tunapi.Hello("2.0.0")); err != nil {
			t.Fatal(err)
		}
		rep, err := tc.Receive()
		if err != nil || rep.Type != tunapi.TypeHello || rep.Protocol != tunapi.Protocol {
			t.Fatalf("hello reply = %+v, err=%v", rep, err)
		}
		return tc
	}

	c1 := dial()
	// Invalid IP must be rejected.
	if err := c1.Send(tunapi.Message{Type: tunapi.TypeSetDNS, DNSServers: []string{"not-an-ip"}}); err != nil {
		t.Fatal(err)
	}
	rep, err := c1.Receive()
	if err != nil || rep.Type != tunapi.TypeError {
		t.Fatalf("expected TypeError for invalid IP, got %+v err=%v", rep, err)
	}

	// Valid DNS servers succeed.
	if err := c1.Send(tunapi.Message{Type: tunapi.TypeSetDNS, DNSServers: []string{"127.0.0.1", "1.1.1.1"}}); err != nil {
		t.Fatal(err)
	}
	rep, err = c1.Receive()
	if err != nil || rep.Type != tunapi.TypeDNSSet || !reflect.DeepEqual(rep.DNSServers, []string{"127.0.0.1", "1.1.1.1"}) {
		t.Fatalf("expected TypeDNSSet, got %+v err=%v", rep, err)
	}

	// Second client cannot hijack DNS ownership.
	c2 := dial()
	defer c2.Close()
	_ = c2.Send(tunapi.Message{Type: tunapi.TypeSetDNS, DNSServers: []string{"8.8.8.8"}})
	rep2, err := c2.Receive()
	if err != nil || rep2.Type != tunapi.TypeError || rep2.Code != tunapi.CodeBusy {
		t.Fatalf("expected CodeBusy for second client, got %+v err=%v", rep2, err)
	}

	// Simulate core crash (closing c1 abruptly without TypeClearDNS) triggers OS DNS cleanup!
	c1.Close()

	// Wait briefly by doing a round-trip on c2 until cleanup finished.
	for i := 0; i < 40; i++ {
		mu.Lock()
		n := clearCount
		mu.Unlock()
		if n > 0 {
			break
		}
		_ = c2.Send(tunapi.Message{Type: tunapi.TypeClearDNS})
		_, _ = c2.Receive()
	}
	mu.Lock()
	gotApplied := applied
	gotClears := clearCount
	mu.Unlock()
	if !reflect.DeepEqual(gotApplied, []string{"127.0.0.1", "1.1.1.1"}) {
		t.Fatalf("applied = %v", gotApplied)
	}
	if gotClears < 1 {
		t.Fatalf("expected crash disconnect to trigger clearSysDNS, count=%d", gotClears)
	}
}
