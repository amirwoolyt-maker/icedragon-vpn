package profiles

import (
	"context"
	"crypto/tls"
	"fmt"
	"io"
	"net"
	"net/http"
	"sort"
	"sync"
	"time"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/egress"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/hellosplit"
)

// ProbeCheck captures one diagnostic measurement performed by Auto-Pilot.
type ProbeCheck struct {
	Name      string `json:"name"`
	Category  string `json:"category"` // dns | tls_split | port | telegram_cdn | transport
	OK        bool   `json:"ok"`
	LatencyMs int    `json:"latency_ms"`
	Detail    string `json:"detail,omitempty"`
}

// AutoPilotReport summarizes recommended settings discovered for the current network.
type AutoPilotReport struct {
	NetworkSignature       string       `json:"network_signature"`
	RecommendedHelloSplit  string       `json:"recommended_hello_split"`
	RecommendedPort        int          `json:"recommended_port"`
	Port80Fallback         bool         `json:"port80_fallback"`
	TelegramCDNReachable   bool         `json:"telegram_cdn_reachable"`
	FastestDoH             string       `json:"fastest_doh,omitempty"`
	PreferIPv4             bool         `json:"prefer_ipv4"`
	Summary                string       `json:"summary"`
	Checks                 []ProbeCheck `json:"checks"`
	RanAtUnix              int64        `json:"ran_at_unix"`
}

// AutoPilotHooks lets tests inject deterministic network probe results without
// making external requests.
type AutoPilotHooks struct {
	DialTCP  func(ctx context.Context, addr string) (net.Conn, error)
	ProbeDoH func(ctx context.Context, rawURL string) (int, error)
}

func probeAutoPilotDoH(c context.Context, client *http.Client, rawURL string) (int, error) {
	start := time.Now()
	req, err := http.NewRequestWithContext(c, http.MethodGet, rawURL+"?name=telegram.org&type=A", nil)
	if err != nil {
		return -1, err
	}
	req.Header.Set("Accept", "application/dns-json")
	resp, err := client.Do(req)
	if err != nil {
		return -1, err
	}
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 4096))
	_ = resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return -1, fmt.Errorf("DoH HTTP %d", resp.StatusCode)
	}
	return int(time.Since(start).Milliseconds()), nil
}

// RunAutoPilot probes TCP 443/80 reachability, TLS HelloSplit compatibility,
// Telegram Anycast CDN gateways, and DoH resolvers in parallel.
func RunAutoPilot(ctx context.Context, networkSig string, hooks AutoPilotHooks) AutoPilotReport {
	dialFn := hooks.DialTCP
	if dialFn == nil {
		dialFn = func(c context.Context, addr string) (net.Conn, error) {
			return egress.ClientDialer(3500*time.Millisecond).DialContext(c, "tcp", addr)
		}
	}
	dohFn := hooks.ProbeDoH
	if dohFn == nil {
		client := &http.Client{
			Timeout: 3500 * time.Millisecond,
			Transport: &http.Transport{
				DialContext: func(c context.Context, network, addr string) (net.Conn, error) {
					conn, err := egress.ClientDialer(3500*time.Millisecond).DialContext(c, network, addr)
					if err != nil {
						return nil, err
					}
					return hellosplit.WrapWithMode(conn, hellosplit.Record), nil
				},
			},
		}
		dohFn = func(c context.Context, rawURL string) (int, error) {
			return probeAutoPilotDoH(c, client, rawURL)
		}
	}

	probeCtx, cancel := context.WithTimeout(ctx, 8*time.Second)
	defer cancel()

	var mu sync.Mutex
	var checks []ProbeCheck
	addCheck := func(c ProbeCheck) {
		mu.Lock()
		checks = append(checks, c)
		mu.Unlock()
	}

	var wg sync.WaitGroup

	// 1. Probe TLS on 443 with HelloSplit variants
	type tlsTarget struct {
		name string
		mode string
		host string
	}
	tlsVariants := []tlsTarget{
		{name: "TLS 443 Direct", mode: hellosplit.Off, host: "api.cloudflareclient.com:443"},
		{name: "TLS 443 HelloSplit SNI", mode: hellosplit.SNI, host: "api.cloudflareclient.com:443"},
		{name: "TLS 443 HelloSplit Record", mode: hellosplit.Record, host: "api.cloudflareclient.com:443"},
	}
	for _, tv := range tlsVariants {
		wg.Add(1)
		go func(v tlsTarget) {
			defer wg.Done()
			start := time.Now()
			conn, err := dialFn(probeCtx, v.host)
			if err != nil {
				addCheck(ProbeCheck{Name: v.name, Category: "tls_split", OK: false, LatencyMs: -1, Detail: err.Error()})
				return
			}
			wrapped := hellosplit.WrapWithMode(conn, v.mode)
			hostOnly, _, _ := net.SplitHostPort(v.host)
			tc := tls.Client(wrapped, &tls.Config{ServerName: hostOnly, MinVersion: tls.VersionTLS12})
			err = tc.HandshakeContext(probeCtx)
			_ = tc.Close()
			rtt := int(time.Since(start).Milliseconds())
			if err != nil {
				addCheck(ProbeCheck{Name: v.name, Category: "tls_split", OK: false, LatencyMs: rtt, Detail: err.Error()})
				return
			}
			addCheck(ProbeCheck{Name: v.name, Category: "tls_split", OK: true, LatencyMs: rtt})
		}(tv)
	}

	// 2. Probe Port 80 HTTP fallback
	port80OK := false
	wg.Add(1)
	go func() {
		defer wg.Done()
		start := time.Now()
		conn, err := dialFn(probeCtx, "kws2.web.telegram.org:80")
		rtt := int(time.Since(start).Milliseconds())
		if err != nil {
			addCheck(ProbeCheck{Name: "HTTP Port 80", Category: "port", OK: false, LatencyMs: -1, Detail: err.Error()})
			return
		}
		_ = conn.Close()
		mu.Lock()
		port80OK = true
		mu.Unlock()
		addCheck(ProbeCheck{Name: "HTTP Port 80", Category: "port", OK: true, LatencyMs: rtt})
	}()

	// 3. Probe Telegram Anycast CDN gateway
	tgOK := false
	wg.Add(1)
	go func() {
		defer wg.Done()
		start := time.Now()
		conn, err := dialFn(probeCtx, "kws2.web.telegram.org:443")
		rtt := int(time.Since(start).Milliseconds())
		if err != nil {
			addCheck(ProbeCheck{Name: "Telegram CDN (kws2)", Category: "telegram_cdn", OK: false, LatencyMs: -1, Detail: err.Error()})
			return
		}
		_ = conn.Close()
		mu.Lock()
		tgOK = true
		mu.Unlock()
		addCheck(ProbeCheck{Name: "Telegram CDN (kws2)", Category: "telegram_cdn", OK: true, LatencyMs: rtt})
	}()

	// 4. Probe DoH resolvers
	fastestDoH := ""
	fastestDoHRTT := int(^uint(0) >> 1)
	dohURLs := []string{
		"https://cloudflare-dns.com/dns-query",
		"https://dns.google/resolve",
		"https://1.0.0.1/dns-query",
	}
	for _, u := range dohURLs {
		wg.Add(1)
		go func(rawURL string) {
			defer wg.Done()
			rtt, err := dohFn(probeCtx, rawURL)
			if err != nil || rtt < 0 {
				detail := ""
				if err != nil {
					detail = err.Error()
				}
				addCheck(ProbeCheck{Name: "DoH " + rawURL, Category: "dns", OK: false, LatencyMs: -1, Detail: detail})
				return
			}
			addCheck(ProbeCheck{Name: "DoH " + rawURL, Category: "dns", OK: true, LatencyMs: rtt})
			mu.Lock()
			if rtt < fastestDoHRTT {
				fastestDoHRTT = rtt
				fastestDoH = rawURL
			}
			mu.Unlock()
		}(u)
	}

	wg.Wait()

	// Select HelloSplit mode deterministically (Off > Record > SNI) after all
	// probes finish so goroutine scheduling never flips the recommendation.
	sort.Slice(checks, func(i, j int) bool { return checks[i].Name < checks[j].Name })
	directTLSOK := false
	recordSplitOK := false
	sniSplitOK := false
	for _, c := range checks {
		switch c.Name {
		case "TLS 443 Direct":
			directTLSOK = c.OK
		case "TLS 443 HelloSplit Record":
			recordSplitOK = c.OK
		case "TLS 443 HelloSplit SNI":
			sniSplitOK = c.OK
		}
	}
	recSplit, recPort := selectAutoPilotRecommendation(directTLSOK, recordSplitOK, sniSplitOK, port80OK)

	summary := "Standard TLS 443 healthy"
	if !directTLSOK && recSplit != hellosplit.Off {
		summary = "SNI censorship detected — HelloSplit recommended"
	} else if !directTLSOK && port80OK {
		summary = "TLS 443 restricted — Port 80 fallback available"
	} else if !directTLSOK {
		summary = "Direct TLS 443 failed on this network"
	}

	return AutoPilotReport{
		NetworkSignature:      networkSig,
		RecommendedHelloSplit: recSplit,
		RecommendedPort:       recPort,
		Port80Fallback:        port80OK,
		TelegramCDNReachable:  tgOK,
		FastestDoH:            fastestDoH,
		PreferIPv4:            true,
		Summary:               summary,
		Checks:                checks,
		RanAtUnix:             time.Now().Unix(),
	}
}

func selectAutoPilotRecommendation(directTLSOK, recordSplitOK, sniSplitOK, port80OK bool) (string, int) {
	recSplit := hellosplit.Off
	switch {
	case directTLSOK:
		recSplit = hellosplit.Off
	case recordSplitOK:
		recSplit = hellosplit.Record
	case sniSplitOK:
		recSplit = hellosplit.SNI
	}
	recPort := 443
	if !directTLSOK && !recordSplitOK && !sniSplitOK && port80OK {
		recPort = 80
	}
	return recSplit, recPort
}
