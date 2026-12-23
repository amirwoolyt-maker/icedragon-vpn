package service

import (
	"bufio"
	"context"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"strings"
	"sync"
	"testing"
	"time"

	"golang.org/x/net/dns/dnsmessage"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/config"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/profiles"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/resolver"
)

func TestExtensionSyncSSEProxyReadyAndBrowserProxyLifecycle(t *testing.T) {
	paths, err := ResolveDataPaths(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	cfg := config.Default()
	cfg.Dashboard.Enabled = false
	cfg.Proxy.Listen = "127.0.0.1:0"
	cfg.TelegramProxy.Listen = "127.0.0.1:0"
	cfg.TelegramProxy.SocksListen = "127.0.0.1:0"
	cfg.Profiles = []profiles.Profile{{
		ID:       "p-test",
		Name:     "Test Profile",
		Protocol: profiles.ProtoShadowsocks,
		Server:   "127.0.0.1",
		Port:     10899,
		Method:   "aes-128-gcm",
		Password: "test",
	}}
	cfg.ActiveProfileID = "p-test"
	cfg.EngineMode = config.EngineModeProfiles
	if err := config.Save(paths.Config, cfg); err != nil {
		t.Fatal(err)
	}

	origNet := networkConnected
	networkConnected = func() bool { return true }
	t.Cleanup(func() { networkConnected = origNet })

	d, err := NewDaemon(paths, false)
	if err != nil {
		t.Fatal(err)
	}
	d.Off()

	srv := newDashboardServer(d)
	ts := httptest.NewServer(srv.handler())
	defer ts.Close()

	done := make(chan error, 1)
	go func() { done <- d.Run() }()
	defer func() {
		d.Shutdown()
		<-done
	}()

	// Connect SSE client to /api/events
	sseCtx, cancelSSE := context.WithCancel(context.Background())
	defer cancelSSE()
	req, _ := http.NewRequestWithContext(sseCtx, http.MethodGet, ts.URL+"/api/events", nil)
	resp, err := ts.Client().Do(req)
	if err != nil {
		t.Fatalf("GET /api/events failed: %v", err)
	}
	defer resp.Body.Close()

	events := make(chan StatusView, 32)
	go func() {
		sc := bufio.NewScanner(resp.Body)
		for sc.Scan() {
			line := sc.Text()
			if strings.HasPrefix(line, "data: ") {
				var sv StatusView
				if json.Unmarshal([]byte(strings.TrimPrefix(line, "data: ")), &sv) == nil {
					select {
					case events <- sv:
					case <-sseCtx.Done():
						return
					}
				}
			}
		}
	}()

	waitEvent := func(desc string, pred func(StatusView) bool) StatusView {
		t.Helper()
		deadline := time.After(4 * time.Second)
		for {
			select {
			case ev := <-events:
				if pred(ev) {
					return ev
				}
			case <-deadline:
				t.Fatalf("timed out waiting for SSE event: %s", desc)
			}
		}
	}

	// Initial state must have proxy_ready=false while Off
	first := waitEvent("initial off snapshot", func(sv StatusView) bool { return sv.State.Phase == PhaseOff })
	if first.ProxyReady || first.BrowserProxyArmed {
		t.Fatalf("expected proxy_ready=false & browser_proxy_armed=false initially, got %+v", first)
	}

	tok := waitLocalToken(t, d)

	// Turn ON via /api/power with browser_proxy=true
	rec := apiJSON(t, srv.handler(), tok, http.MethodPost, "/api/power", map[string]any{
		"on":            true,
		"browser_proxy": true,
	})
	if rec.Code != http.StatusOK {
		t.Fatalf("POST /api/power on failed: %d %s", rec.Code, rec.Body.String())
	}

	armedEv := waitEvent("proxy_ready=true & browser_proxy_armed=true", func(sv StatusView) bool {
		return sv.ProxyReady && sv.BrowserProxyArmed && sv.BrowserProxySeq > 0
	})
	if armedEv.Proxy == nil || armedEv.Proxy.Listen == "" {
		t.Fatalf("expected active proxy endpoint on SSE armed event: %+v", armedEv)
	}

	// Switching to tg_proxy must immediately clear proxy_ready and browser_proxy_armed
	rec = apiJSON(t, srv.handler(), tok, http.MethodPost, "/api/profiles/activate", map[string]any{
		"engine_mode": config.EngineModeTGProxy,
	})
	if rec.Code != http.StatusOK {
		t.Fatalf("switch to tg_proxy failed: %d %s", rec.Code, rec.Body.String())
	}
	waitEvent("tg_proxy disables proxy_ready and browser_proxy_armed", func(sv StatusView) bool {
		return sv.EngineMode == config.EngineModeTGProxy && !sv.ProxyReady && !sv.BrowserProxyArmed
	})

	// Power back to profiles+browser_proxy then power OFF -> must clear immediately
	rec = apiJSON(t, srv.handler(), tok, http.MethodPost, "/api/profiles/activate", map[string]any{
		"id":          "p-test",
		"engine_mode": config.EngineModeProfiles,
	})
	if rec.Code != http.StatusOK {
		t.Fatalf("reactivate profiles failed: %d %s", rec.Code, rec.Body.String())
	}
	rec = apiJSON(t, srv.handler(), tok, http.MethodPost, "/api/power", map[string]any{
		"on":            true,
		"browser_proxy": true,
	})
	if rec.Code != http.StatusOK {
		t.Fatalf("POST /api/power re-arm failed: %d %s", rec.Code, rec.Body.String())
	}
	waitEvent("re-armed browser proxy", func(sv StatusView) bool {
		return sv.ProxyReady && sv.BrowserProxyArmed && sv.BrowserProxySeq >= 2
	})

	rec = apiJSON(t, srv.handler(), tok, http.MethodPost, "/api/power", map[string]any{
		"on": false,
	})
	if rec.Code != http.StatusOK {
		t.Fatalf("POST /api/power off failed: %d %s", rec.Code, rec.Body.String())
	}
	waitEvent("power off clears proxy_ready & browser_proxy_armed", func(sv StatusView) bool {
		return !sv.ProxyReady && !sv.BrowserProxyArmed
	})
}

func TestSystemDNSAutoProbeFailoverForwarderAndFallback(t *testing.T) {
	t.Cleanup(func() { resolver.Set(nil) })

	// Start fast healthy mock DoH + slower backup DoH DNS.
	backupDoH := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		time.Sleep(65 * time.Millisecond)
		body, _ := io.ReadAll(r.Body)
		var msg dnsmessage.Message
		_ = msg.Unpack(body)
		reply := dnsmessage.Message{
			Header:    dnsmessage.Header{ID: msg.Header.ID, Response: true, RecursionAvailable: true},
			Questions: msg.Questions,
			Answers: []dnsmessage.Resource{{
				Header: dnsmessage.ResourceHeader{Name: msg.Questions[0].Name, Type: dnsmessage.TypeA, Class: dnsmessage.ClassINET, TTL: 60},
				Body:   &dnsmessage.AResource{A: [4]byte{93, 184, 216, 34}},
			}},
		}
		packed, _ := reply.Pack()
		w.Header().Set("Content-Type", "application/dns-message")
		_, _ = w.Write(packed)
	}))
	defer backupDoH.Close()
	fastDoH := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		var msg dnsmessage.Message
		_ = msg.Unpack(body)
		reply := dnsmessage.Message{
			Header:    dnsmessage.Header{ID: msg.Header.ID, Response: true, RecursionAvailable: true},
			Questions: msg.Questions,
			Answers: []dnsmessage.Resource{{
				Header: dnsmessage.ResourceHeader{Name: msg.Questions[0].Name, Type: dnsmessage.TypeA, Class: dnsmessage.ClassINET, TTL: 60},
				Body:   &dnsmessage.AResource{A: [4]byte{1, 2, 3, 4}},
			}},
		}
		packed, _ := reply.Pack()
		w.Header().Set("Content-Type", "application/dns-message")
		_, _ = w.Write(packed)
	}))
	defer fastDoH.Close()

	tr := fastDoH.Client().Transport.(*http.Transport).Clone()
	tr.TLSClientConfig.InsecureSkipVerify = true
	probeClient := &http.Client{Transport: tr, Timeout: 2 * time.Second}

	d := newTestDaemon(t)
	d.sysDNS.mu.Lock()
	d.sysDNS.probeHook = func(opts profiles.DNSProbeOptions) profiles.DNSProbeOptions {
		opts.HTTPClient = probeClient
		opts.Samples = 1
		opts.Presets = []profiles.SmartDNSPreset{
			{ID: "backup_doh", Name: "Backup DoH", DoHURLs: []string{backupDoH.URL + "/dns-query"}, UDPServers: []string{"8.8.8.8"}, Category: "fast_global"},
			{ID: "fast_doh", Name: "Fast DoH", DoHURLs: []string{fastDoH.URL + "/dns-query"}, UDPServers: []string{"1.1.1.1"}, Category: "privacy"},
		}
		return opts
	}
	d.sysDNS.mu.Unlock()

	var mu sync.Mutex
	var appliedOS []string
	var clearedOS int
	d.ApplySystemDNS = func(servers []string) error {
		mu.Lock()
		defer mu.Unlock()
		appliedOS = append([]string(nil), servers...)
		return nil
	}
	d.ClearSystemDNS = func() error {
		mu.Lock()
		defer mu.Unlock()
		clearedOS++
		return nil
	}

	client := newDashboardClient(t, d)
	rec := client.do(http.MethodPost, "/api/dns/auto-probe", map[string]any{"probe_domain": "example.com."})
	if rec.Code != http.StatusOK {
		t.Fatalf("POST /api/dns/auto-probe failed: %d %s", rec.Code, rec.Body.String())
	}
	var probeRes profiles.SmartDNSAutoResult
	if err := json.Unmarshal(rec.Body.Bytes(), &probeRes); err != nil {
		t.Fatal(err)
	}
	if probeRes.SelectedID != "fast_doh" || probeRes.Protocol != "DoH" {
		t.Fatalf("unexpected auto probe result: %+v", probeRes)
	}

	// Activate System DNS in Auto mode
	rec = client.do(http.MethodPost, "/api/dns/system", map[string]any{
		"active":    true,
		"preset_id": "auto",
	})
	if rec.Code != http.StatusOK {
		t.Fatalf("POST /api/dns/system active=true failed: %d %s", rec.Code, rec.Body.String())
	}
	var sysView SystemDNSView
	if err := json.Unmarshal(rec.Body.Bytes(), &sysView); err != nil {
		t.Fatal(err)
	}
	if !sysView.Active || (sysView.Mode != "tunservice_direct_dns" && sysView.ListenAddr == "") || sysView.PresetName != "Fast DoH" {
		t.Fatalf("unexpected SystemDNSView: %+v", sysView)
	}

	// Ensure /api/smartdns accepts non-DoH presets like dns403 cleanly too
	rec = client.do(http.MethodPost, "/api/smartdns", map[string]any{
		"preset_id": "dns403",
	})
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), "10.202.10.202") {
		t.Fatalf("POST /api/smartdns dns403 failed: %d %s", rec.Code, rec.Body.String())
	}

	// Disable System DNS and verify ClearSystemDNS ran
	rec = client.do(http.MethodPost, "/api/dns/system", map[string]any{
		"active": false,
	})
	if rec.Code != http.StatusOK {
		t.Fatalf("POST /api/dns/system active=false failed: %d %s", rec.Code, rec.Body.String())
	}
	mu.Lock()
	if clearedOS != 1 || len(appliedOS) == 0 {
		t.Fatalf("expected OS DNS apply/clear calls, applied=%v cleared=%d", appliedOS, clearedOS)
	}
	mu.Unlock()

	// Unprivileged fallback mode (ApplySystemDNS returns error) must still succeed gracefully.
	d.ApplySystemDNS = func([]string) error { return net.ErrClosed }
	rec = client.do(http.MethodPost, "/api/dns/system", map[string]any{
		"active":    true,
		"preset_id": "dns403",
	})
	if rec.Code != http.StatusOK {
		t.Fatalf("POST /api/dns/system fallback failed: %d %s", rec.Code, rec.Body.String())
	}
	var fbView SystemDNSView
	_ = json.Unmarshal(rec.Body.Bytes(), &fbView)
	if !fbView.Active || fbView.Scope != "core_fallback" || fbView.Mode != "local_forwarder" {
		t.Fatalf("expected core_fallback local_forwarder, got %+v", fbView)
	}
	_ = d.DisableSystemDNS()
	_ = netip.IPv4Unspecified()
}


func TestSystemDNSForwarderSwitchAndServFailAndStopsProxy(t *testing.T) {
	t.Cleanup(func() { resolver.Set(nil) })

	// 1. SERVFAIL reply from dnsForwarder when all upstreams fail
	ephemeralUDP, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	fwd := launchForwarder(ctx, cancel, ephemeralUDP, nil, nil, nil, []string{"invalid-upstream"}, false, false)
	defer fwd.close()

	qBytes, qID, err := resolver.BuildTypeAQuery("example.com.")
	if err != nil {
		t.Fatal(err)
	}
	clientConn, err := net.DialTimeout("udp", fwd.addrString(), 2*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	defer clientConn.Close()
	_ = clientConn.SetDeadline(time.Now().Add(3 * time.Second))
	if _, err := clientConn.Write(qBytes); err != nil {
		t.Fatal(err)
	}
	respBuf := make([]byte, 2048)
	n, err := clientConn.Read(respBuf)
	if err != nil {
		t.Fatalf("expected SERVFAIL UDP reply, got error: %v", err)
	}
	var respMsg dnsmessage.Message
	if err := respMsg.Unpack(respBuf[:n]); err != nil {
		t.Fatalf("unpack SERVFAIL: %v", err)
	}
	if !respMsg.Response || respMsg.ID != qID || respMsg.RCode != dnsmessage.RCodeServerFailure {
		t.Fatalf("expected SERVFAIL response id=%d, got response=%v id=%d rcode=%v", qID, respMsg.Response, respMsg.ID, respMsg.RCode)
	}

	// 2. Preset switching on EnableSystemDNS + active proxy stopped by POST /api/dns/system
	paths, err := ResolveDataPaths(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	cfg := config.Default()
	cfg.Dashboard.Enabled = false
	cfg.Proxy.Listen = "127.0.0.1:0"
	cfg.TelegramProxy.Listen = "127.0.0.1:0"
	cfg.TelegramProxy.SocksListen = "127.0.0.1:0"
	cfg.Profiles = []profiles.Profile{{
		ID:       "p-dns-stop",
		Name:     "Test Profile",
		Protocol: profiles.ProtoShadowsocks,
		Server:   "127.0.0.1",
		Port:     10898,
		Method:   "aes-128-gcm",
		Password: "test",
	}}
	cfg.ActiveProfileID = "p-dns-stop"
	cfg.EngineMode = config.EngineModeProfiles
	if err := config.Save(paths.Config, cfg); err != nil {
		t.Fatal(err)
	}

	origNet := networkConnected
	networkConnected = func() bool { return true }
	t.Cleanup(func() { networkConnected = origNet })

	d, err := NewDaemon(paths, false)
	if err != nil {
		t.Fatal(err)
	}
	d.Off()

	done := make(chan error, 1)
	go func() { done <- d.Run() }()
	defer func() {
		_ = d.DisableSystemDNS()
		d.Shutdown()
		<-done
	}()

	tok := waitLocalToken(t, d)

	srv := newDashboardServer(d)
	d.SetOn(true)
	d.SetBrowserProxyArmed(true)
	if !d.IsOn() {
		t.Fatal("expected daemon proxy ON before /api/dns/system")
	}
	waitForCondition(t, 4*time.Second, func() bool {
		sv, err := d.StatusView()
		return err == nil && sv.State.Phase == PhaseRunning && sv.ProxyReady && sv.BrowserProxyArmed
	})

	// Simulate live bound53 forwarder reuse on preset switch
	mockUDP, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	mCtx, mCancel := context.WithCancel(context.Background())
	reusableFwd := launchForwarder(mCtx, mCancel, mockUDP, nil, nil, nil, []string{"https://1.1.1.1/dns-query"}, true, false)
	d.sysDNS.mu.Lock()
	d.sysDNS.fwd = reusableFwd
	d.sysDNS.mu.Unlock()

	rec := apiJSON(t, srv.handler(), tok, http.MethodPost, "/api/dns/system", map[string]any{
		"active":    true,
		"preset_id": "cloudflare",
	})
	if rec.Code != http.StatusOK {
		t.Fatalf("POST /api/dns/system cloudflare failed: %d %s", rec.Code, rec.Body.String())
	}
	if d.IsOn() {
		t.Fatal("expected active proxy daemon to stop when standalone System DNS turns on")
	}
	waitForCondition(t, 4*time.Second, func() bool {
		sv, err := d.StatusView()
		return err == nil && !sv.ProxyReady && !sv.BrowserProxyArmed && sv.State.Phase == PhaseOff
	})
	st, err := d.StatusView()
	if err != nil {
		t.Fatal(err)
	}
	if st.BrowserProxyArmed || st.ProxyReady {
		t.Fatalf("expected browser_proxy_armed=false & proxy_ready=false after enabling standalone System DNS, got %+v", st)
	}

	// Switching preset while bound53=true must reuse forwarder and update specs cleanly
	v2, err := d.EnableSystemDNS(context.Background(), SystemDNSRequest{
		Active:   true,
		PresetID: "quad9",
	})
	if err != nil {
		t.Fatalf("EnableSystemDNS quad9 failed: %v", err)
	}
	if v2.PresetID != "quad9" || !v2.Active {
		t.Fatalf("unexpected view after preset switch: %+v", v2)
	}
	d.sysDNS.mu.Lock()
	sameFwd := d.sysDNS.fwd == reusableFwd
	specs := d.sysDNS.fwd.getSpecs()
	d.sysDNS.mu.Unlock()
	if !sameFwd {
		t.Fatal("expected bound53 forwarder instance to be reused across preset switches")
	}
	if !strings.Contains(strings.Join(specs, ","), "9.9.9.9") {
		t.Fatalf("expected updated quad9 specs on reused forwarder, got %v", specs)
	}
}
