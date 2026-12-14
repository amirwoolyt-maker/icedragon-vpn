package profiles

import (
	"context"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
	"time"

	"golang.org/x/net/dns/dnsmessage"
)

func packDNSReply(t *testing.T, query []byte, ip [4]byte, rcode dnsmessage.RCode) []byte {
	t.Helper()
	var msg dnsmessage.Message
	if err := msg.Unpack(query); err != nil {
		t.Fatalf("unpack query: %v", err)
	}
	reply := dnsmessage.Message{
		Header: dnsmessage.Header{
			ID:                 msg.Header.ID,
			Response:           true,
			RecursionAvailable: true,
			RCode:              rcode,
		},
		Questions: msg.Questions,
	}
	if rcode == dnsmessage.RCodeSuccess && len(msg.Questions) > 0 && msg.Questions[0].Type == dnsmessage.TypeA {
		reply.Answers = []dnsmessage.Resource{{
			Header: dnsmessage.ResourceHeader{
				Name:  msg.Questions[0].Name,
				Type:  dnsmessage.TypeA,
				Class: dnsmessage.ClassINET,
				TTL:   60,
			},
			Body: &dnsmessage.AResource{A: ip},
		}}
	}
	packed, err := reply.Pack()
	if err != nil {
		t.Fatalf("pack reply: %v", err)
	}
	return packed
}

func startMockDoH(t *testing.T, delay time.Duration, ip [4]byte, rcode dnsmessage.RCode, failEvery int32) (*httptest.Server, string) {
	t.Helper()
	var count atomic.Int32
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		n := count.Add(1)
		if delay > 0 {
			time.Sleep(delay)
		}
		if failEvery > 0 && n%failEvery == 0 {
			http.Error(w, "simulated drop", http.StatusServiceUnavailable)
			return
		}
		body, err := io.ReadAll(r.Body)
		if err != nil {
			http.Error(w, "read err", http.StatusBadRequest)
			return
		}
		w.Header().Set("Content-Type", "application/dns-message")
		_, _ = w.Write(packDNSReply(t, body, ip, rcode))
	}))
	t.Cleanup(srv.Close)
	return srv, srv.URL + "/dns-query"
}

func startMockUDPDNS(t *testing.T, delay time.Duration, ip [4]byte) string {
	t.Helper()
	pc, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { pc.Close() })
	go func() {
		buf := make([]byte, 1500)
		for {
			n, addr, err := pc.ReadFrom(buf)
			if err != nil {
				return
			}
			if delay > 0 {
				time.Sleep(delay)
			}
			_, _ = pc.WriteTo(packDNSReply(t, buf[:n], ip, dnsmessage.RCodeSuccess), addr)
		}
	}()
	return pc.LocalAddr().String()
}

func TestBuiltinSmartDNSCatalogPreservesLegacyAndNew(t *testing.T) {
	presets := BuiltinSmartDNSPresets()
	ids := map[string]bool{}
	for _, p := range presets {
		ids[p.ID] = true
	}
	required := []string{
		"cloudflare", "cloudflare_dot", "google", "quad9", "opendns",
		"cleanbrowsing", "adguard", "adguard_family", "nextdns",
		"controld", "uncensored", "verisign", "comodo", "neustar",
		"comss_ai", "shecan", "begzar", "dns403", "electro", "radar",
	}
	for _, id := range required {
		if !ids[id] {
			t.Fatalf("missing required DNS preset %q in catalog", id)
		}
	}
}

func TestProbeAndRankDNSSelectsFastestHealthyAndSkipsPoisoned(t *testing.T) {
	slowSrv, slowDoH := startMockDoH(t, 95*time.Millisecond, [4]byte{1, 1, 1, 1}, dnsmessage.RCodeSuccess, 0)
	fastSrv, fastDoH := startMockDoH(t, 5*time.Millisecond, [4]byte{9, 9, 9, 9}, dnsmessage.RCodeSuccess, 0)
	// Poisoned Iran censor block-page IP 10.10.34.35 with 0ms delay must STILL be rejected!
	poisonedUDP := startMockUDPDNS(t, 0, [4]byte{10, 10, 34, 35})
	lossySrv, lossyDoH := startMockDoH(t, 1*time.Millisecond, [4]byte{8, 8, 8, 8}, dnsmessage.RCodeSuccess, 2)

	// Merge TLS transports of mock servers by disabling cert check on test HTTP client.
	tr := fastSrv.Client().Transport.(*http.Transport).Clone()
	tr.TLSClientConfig.InsecureSkipVerify = true
	client := &http.Client{Transport: tr, Timeout: 2 * time.Second}
	_ = slowSrv
	_ = lossySrv

	candidates := []SmartDNSPreset{
		{ID: "poisoned", Name: "Poisoned", UDPServers: []string{"udp://" + poisonedUDP}, Category: "sanction_bypass"},
		{ID: "slow", Name: "Slow DoH", DoHURLs: []string{slowDoH}, Category: "fast_global"},
		{ID: "lossy", Name: "Lossy DoH", DoHURLs: []string{lossyDoH}, Category: "privacy"},
		{ID: "fast", Name: "Fast DoH", DoHURLs: []string{fastDoH}, Category: "fast_global"},
		{ID: "dead", Name: "Dead UDP", UDPServers: []string{"udp://127.0.0.1:1"}, Category: "privacy"},
	}

	res := ProbeAndRankDNS(context.Background(), DNSProbeOptions{
		Presets:       candidates,
		ProbeDomain:   "example.com.",
		Samples:       2,
		SampleTimeout: time.Second,
		Concurrency:   4,
		HTTPClient:    client,
	})

	if res.SelectedID != "fast" {
		t.Fatalf("expected fastest 0%%-loss server 'fast', got %+v", res)
	}
	if res.Protocol != "DoH" || res.LatencyMs <= 0 || res.LossPercent != 0 {
		t.Fatalf("unexpected selected metadata: %+v", res)
	}
	if res.HealthyCount != 3 {
		t.Fatalf("expected 3 healthy candidates (fast, slow, lossy), got %d", res.HealthyCount)
	}
	if len(res.FallbackIDs) != 2 || res.FallbackIDs[0] != "slow" || res.FallbackIDs[1] != "lossy" {
		t.Fatalf("expected deterministic fallback order [slow lossy], got %v", res.FallbackIDs)
	}
	for _, c := range res.Ranked {
		if c.ID == "poisoned" && (c.Healthy || !c.Poisoned) {
			t.Fatalf("poisoned candidate should be flagged Poisoned=true Healthy=false: %+v", c)
		}
		if c.ID == "lossy" && c.LossPercent != 50 {
			t.Fatalf("expected lossy candidate 50%% loss, got %+v", c)
		}
	}
}
