package service

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"
	"time"

	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter/certificate"
	"github.com/sagernet/sing-box/adapter/endpoint"
	"github.com/sagernet/sing-box/adapter/inbound"
	"github.com/sagernet/sing-box/adapter/outbound"
	boxService "github.com/sagernet/sing-box/adapter/service"
	"github.com/sagernet/sing-box/dns"
	"github.com/sagernet/sing-box/dns/transport/local"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-box/protocol/direct"
	ss "github.com/sagernet/sing-box/protocol/shadowsocks"
	"github.com/sagernet/sing/common/json/badoption"
	"net/netip"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/config"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/profiles"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/qr"
)

func apiJSON(t *testing.T, handler http.Handler, localToken, method, path string, body any) *httptest.ResponseRecorder {
	t.Helper()
	var rBody io.Reader
	if body != nil {
		b, err := json.Marshal(body)
		if err != nil {
			t.Fatal(err)
		}
		rBody = bytes.NewReader(b)
	}
	req := httptest.NewRequest(method, path, rBody)
	req.Host = "127.0.0.1:10820"
	if localToken != "" {
		req.Header.Set("X-Local-Token", localToken)
	}
	if method != http.MethodGet && method != http.MethodHead {
		req.Header.Set("Content-Type", "application/json")
	}
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	return rec
}

func waitLocalToken(t *testing.T, d *Daemon) string {
	t.Helper()
	deadline := time.Now().Add(4 * time.Second)
	for time.Now().Before(deadline) {
		if tok := d.getLocalToken(); tok != "" {
			return tok
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Fatal("timed out waiting for daemon local token")
	return ""
}

func TestDaemonTGProxyProfilesSmartDNSAndAPIEndpoints(t *testing.T) {
	paths, err := ResolveDataPaths(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	cfg := config.Default()
	cfg.Dashboard.Enabled = false
	cfg.Proxy.Listen = "127.0.0.1:0"
	cfg.TelegramProxy.Listen = "127.0.0.1:0"
	cfg.TelegramProxy.SocksListen = "127.0.0.1:0"
	if err := config.Save(paths.Config, cfg); err != nil {
		t.Fatal(err)
	}

	// Start Daemon with zero Mozilla accounts in TG Proxy-Only mode!
	cfg.EngineMode = config.EngineModeTGProxy
	_ = config.Save(paths.Config, cfg)

	d, err := NewDaemon(paths, false)
	if err != nil {
		t.Fatal(err)
	}
	srv := newDashboardServer(d)
	handler := srv.handler()

	// Mock networkConnected so Daemon starts deterministically offline of WAN
	origNet := networkConnected
	networkConnected = func() bool { return true }
	defer func() { networkConnected = origNet }()

	done := make(chan error, 1)
	go func() { done <- d.Run() }()
	defer func() {
		d.Shutdown()
		<-done
	}()

	// Wait for tg_proxy engine to reach PhaseRunning with 0 Mozilla accounts
	deadline := time.Now().Add(4 * time.Second)
	for time.Now().Before(deadline) {
		sv, _ := d.StatusView()
		if sv.State.Phase == PhaseRunning && sv.TelegramProxy != nil && sv.TelegramProxy.Running {
			break
		}
		time.Sleep(25 * time.Millisecond)
	}

	sv, err := d.StatusView()
	if err != nil {
		t.Fatal(err)
	}
	if sv.EngineMode != config.EngineModeTGProxy || sv.TelegramProxy == nil || !sv.TelegramProxy.Running {
		t.Fatalf("expected tg_proxy running with zero accounts, got %+v", sv)
	}
	if !strings.HasPrefix(sv.TelegramProxy.MTProtoLink, "tg://proxy?server=127.0.0.1&port=") {
		t.Fatalf("expected canonical tg://proxy?server=127.0.0.1&port=...&secret=... link, got %+v", sv.TelegramProxy)
	}
	if !strings.HasPrefix(sv.TelegramProxy.TMeLink, "https://t.me/proxy?server=127.0.0.1&port=") {
		t.Fatalf("expected canonical https://t.me/proxy link, got %+v", sv.TelegramProxy)
	}
	if strings.Contains(sv.TelegramProxy.MTProtoLink, "dd00000000000000000000000000000000") {
		t.Fatalf("expected real random secret (not placeholder all-zero secret), got %+v", sv.TelegramProxy)
	}

	// Ensure updateSettings rejects/replaces legacy all-zero placeholder secrets.
	cfgPlaceholder := d.config()
	cfgPlaceholder.TelegramProxy.Secret = "dd00000000000000000000000000000000"
	if _, err := d.updateSettings(cfgPlaceholder, nil); err != nil {
		t.Fatalf("updateSettings with placeholder secret: %v", err)
	}
	if d.config().TelegramProxy.Secret == "dd00000000000000000000000000000000" || d.config().TelegramProxy.Secret == "" {
		t.Fatalf("expected updateSettings to replace placeholder secret, got %q", d.config().TelegramProxy.Secret)
	}

	tok := waitLocalToken(t, d)

	// 1. Test /api/tgproxy/status & secret rotation to ee FakeTLS
	rec := apiJSON(t, handler, tok, http.MethodGet, "/api/tgproxy/status", nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET /api/tgproxy/status code=%d body=%s", rec.Code, rec.Body.String())
	}
	rec = apiJSON(t, handler, tok, http.MethodPost, "/api/tgproxy/secret", map[string]string{
		"type":       "ee",
		"tls_domain": "web.telegram.org",
	})
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), `"type":"ee"`) {
		t.Fatalf("POST /api/tgproxy/secret failed: code=%d body=%s", rec.Code, rec.Body.String())
	}
	var secResp struct {
		Secret      string `json:"secret"`
		MTProtoLink string `json:"mtproto_link"`
		TMeLink     string `json:"tme_link"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &secResp); err != nil || secResp.Secret == "" ||
		!strings.Contains(secResp.MTProtoLink, "secret="+secResp.Secret) ||
		!strings.Contains(secResp.TMeLink, "secret="+secResp.Secret) {
		t.Fatalf("POST /api/tgproxy/secret should return canonical links for new secret: body=%s err=%v", rec.Body.String(), err)
	}
	// Immediately reading /api/tgproxy/status must reflect the rotated secret with zero race.
	recStatus := apiJSON(t, handler, tok, http.MethodGet, "/api/tgproxy/status", nil)
	if recStatus.Code != http.StatusOK || !strings.Contains(recStatus.Body.String(), secResp.Secret) {
		t.Fatalf("GET /api/tgproxy/status after rotation should immediately show new secret %q: body=%s", secResp.Secret, recStatus.Body.String())
	}

	// 2. Test /api/smartdns list & apply Comss AI Unlock preset
	rec = apiJSON(t, handler, tok, http.MethodGet, "/api/smartdns", nil)
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), "comss_ai") {
		t.Fatalf("GET /api/smartdns failed: code=%d body=%s", rec.Code, rec.Body.String())
	}
	rec = apiJSON(t, handler, tok, http.MethodPost, "/api/smartdns", map[string]string{"preset_id": "comss_ai"})
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), "comss.one") {
		t.Fatalf("POST /api/smartdns failed: code=%d body=%s", rec.Code, rec.Body.String())
	}

	// 3. Test /api/profiles/import rejecting .npvt cleanly
	rec = apiJSON(t, handler, tok, http.MethodPost, "/api/profiles/import", map[string]any{
		"raw": "npvt\x01\x02\x03\x04\x05\x06\x07\x08",
	})
	if rec.Code != http.StatusBadRequest || !strings.Contains(rec.Body.String(), "NPV Tunnel") {
		t.Fatalf("expected explicit .npvt error, got code=%d body=%s", rec.Code, rec.Body.String())
	}

	// 4. Spin up loopback Shadowsocks inbound + import + activate EngineModeProfiles + verify ConnectionTest!
	targetSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.WriteString(w, "OK")
	}))
	defer targetSrv.Close()

	tmpLn, _ := net.Listen("tcp", "127.0.0.1:0")
	ssPort := tmpLn.Addr().(*net.TCPAddr).Port
	_ = tmpLn.Close()

	ctx := t.Context()
	inReg := inbound.NewRegistry()
	ss.RegisterInbound(inReg)
	outReg := outbound.NewRegistry()
	direct.RegisterOutbound(outReg)
	dnsReg := dns.NewTransportRegistry()
	local.RegisterTransport(dnsReg)
	srvCtx := box.Context(ctx, inReg, outReg, endpoint.NewRegistry(), dnsReg, boxService.NewRegistry(), certificate.NewRegistry())
	listenAddr := badoption.Addr(netip.MustParseAddr("127.0.0.1"))
	ssSrv, err := box.New(box.Options{
		Context: srvCtx,
		Options: option.Options{
			Log: &option.LogOptions{Disabled: true},
			DNS: &option.DNSOptions{
				RawDNSOptions: option.RawDNSOptions{
					Servers: []option.DNSServerOptions{{Type: "local", Tag: "local", Options: &option.LocalDNSServerOptions{}}},
					Final:   "local",
				},
			},
			Inbounds: []option.Inbound{{
				Type: "shadowsocks",
				Tag:  "ss-in",
				Options: &option.ShadowsocksInboundOptions{
					ListenOptions: option.ListenOptions{Listen: &listenAddr, ListenPort: uint16(ssPort)},
					Method:        "aes-128-gcm",
					Password:      "daemon-test",
				},
			}},
			Outbounds: []option.Outbound{{Type: "direct", Tag: "direct", Options: &option.DirectOutboundOptions{}}},
		},
	})
	if err != nil || ssSrv.Start() != nil {
		t.Fatalf("loopback shadowsocks failed: %v", err)
	}
	defer ssSrv.Close()

	ssURI := "ss://" + base64.RawURLEncoding.EncodeToString([]byte("aes-128-gcm:daemon-test")) + "@127.0.0.1:" + strconv.Itoa(ssPort) + "#Daemon-SS"
	rec = apiJSON(t, handler, tok, http.MethodPost, "/api/profiles/import", map[string]any{
		"raw":      ssURI,
		"activate": true,
	})
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), "Daemon-SS") {
		t.Fatalf("POST /api/profiles/import failed: code=%d body=%s", rec.Code, rec.Body.String())
	}

	// Wait for Daemon restart into EngineModeProfiles!
	deadline = time.Now().Add(4 * time.Second)
	for time.Now().Before(deadline) {
		sv, _ := d.StatusView()
		if sv.EngineMode == config.EngineModeProfiles && sv.Proxy != nil && sv.Proxy.Listen != "" && sv.State.Phase == PhaseRunning {
			break
		}
		time.Sleep(25 * time.Millisecond)
	}

	sv, _ = d.StatusView()
	if sv.EngineMode != config.EngineModeProfiles || sv.Proxy == nil || sv.Proxy.Transport != "ss" {
		t.Fatalf("expected active profiles/ss engine, got status=%+v proxy=%+v", sv.State, sv.Proxy)
	}
	if !d.TunnelAllows("custom.game.example", "27015") || !d.TunnelAllowsUDP("1.2.3.4", "27015") {
		t.Fatal("expected EngineModeProfiles to permit non-HTTPS game/VoIP ports")
	}

	// Verify /api/profiles/ping & /api/profiles DELETE cleanup
	rec = apiJSON(t, handler, tok, http.MethodPost, "/api/profiles/ping", map[string]any{
		"auto_select": true,
	})
	if rec.Code != http.StatusOK {
		t.Fatalf("POST /api/profiles/ping failed: code=%d body=%s", rec.Code, rec.Body.String())
	}
	var pingResp struct {
		FastestID string             `json:"fastest_id"`
		Profiles  []profiles.Profile `json:"profiles"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &pingResp)
	if len(pingResp.Profiles) != 1 || pingResp.FastestID == "" || pingResp.Profiles[0].LatencyMs <= 0 {
		t.Fatalf("unexpected ping response: %+v", pingResp)
	}

	rec = apiJSON(t, handler, tok, http.MethodDelete, "/api/profiles/"+pingResp.FastestID, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("DELETE /api/profiles/{id} failed: code=%d body=%s", rec.Code, rec.Body.String())
	}

	// 5. Verify Connect() in EngineModeProfiles clears ConnectPending immediately (never 60s self-kill!),
	// plus offline tg_proxy link host normalization (0.0.0.0 -> 127.0.0.1) & subscription delete.
	rec = apiJSON(t, handler, tok, http.MethodPost, "/api/profiles/import", map[string]any{
		"raw":      ssURI,
		"activate": true,
	})
	if rec.Code != http.StatusOK {
		t.Fatalf("re-import ss failed: %s", rec.Body.String())
	}
	d.Connect()
	connDeadline := time.Now().Add(4 * time.Second)
	for time.Now().Before(connDeadline) {
		sv, _ := d.StatusView()
		if !sv.ConnectPending && d.IsOn() && sv.State.Phase == PhaseRunning {
			break
		}
		time.Sleep(25 * time.Millisecond)
	}
	sv, _ = d.StatusView()
	if sv.ConnectPending || !d.IsOn() || sv.State.Phase != PhaseRunning {
		t.Fatalf("expected Daemon.Connect in profiles mode to complete immediately, got pending=%v on=%v state=%+v", sv.ConnectPending, d.IsOn(), sv.State)
	}

	subSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Profile-Title", "Test-Sub")
		_, _ = io.WriteString(w, "vless://11111111-1111-1111-1111-111111111111@198.51.100.2:443#%F0%9F%87%A9%F0%9F%87%AA%20Node\n")
	}))
	defer subSrv.Close()
	rec = apiJSON(t, handler, tok, http.MethodPost, "/api/profiles/subscription", map[string]any{
		"url": subSrv.URL,
	})
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), `"country_code":"DE"`) {
		t.Fatalf("subscription fetch failed: code=%d body=%s", rec.Code, rec.Body.String())
	}
	var subResp struct {
		Subscription profiles.Subscription `json:"subscription"`
	}
	_ = json.Unmarshal(rec.Body.Bytes(), &subResp)
	rec = apiJSON(t, handler, tok, http.MethodDelete, "/api/profiles/subscription/"+subResp.Subscription.ID, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("DELETE /api/profiles/subscription/{id} failed: code=%d body=%s", rec.Code, rec.Body.String())
	}

	// Offline 0.0.0.0 tg:// normalization check
	cfgNow := d.config()
	cfgNow.EngineMode = config.EngineModeMozilla
	cfgNow.TelegramProxy.Enabled = false
	cfgNow.TelegramProxy.Listen = "0.0.0.0:1443"
	cfgNow.TelegramProxy.SocksListen = "0.0.0.0:1444"
	if _, err := d.updateSettings(cfgNow, nil); err != nil {
		t.Fatalf("updateSettings for offline tg link check: %v", err)
	}
	rec = apiJSON(t, handler, tok, http.MethodGet, "/api/tgproxy/status", nil)
	if rec.Code != http.StatusOK || strings.Contains(rec.Body.String(), "server=0.0.0.0") || !strings.Contains(rec.Body.String(), "server=127.0.0.1") {
		t.Fatalf("expected 127.0.0.1 in offline tg link, got: %s", rec.Body.String())
	}

	// Verify POST /api/qr/decode decodes an encoded PNG QR config cleanly
	qrPayload := "vless://11111111-1111-1111-1111-111111111111@198.51.100.3:443?security=tls#QR-Test"
	mat, err := qr.Encode(qrPayload, qr.ECCM)
	if err != nil {
		t.Fatalf("qr.Encode failed: %v", err)
	}
	pngBytes, err := mat.ToPNG(5, 4)
	if err != nil {
		t.Fatalf("ToPNG failed: %v", err)
	}
	rec = apiJSON(t, handler, tok, http.MethodPost, "/api/qr/decode", map[string]any{
		"image_base64": base64.StdEncoding.EncodeToString(pngBytes),
	})
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), qrPayload) {
		t.Fatalf("POST /api/qr/decode failed: code=%d body=%s", rec.Code, rec.Body.String())
	}

	// Verify each Telegram proxy entry gets its own distinct port (1443, 1444, ...).
	entries := buildTGProxyEntries(
		"127.0.0.1:1443",
		"",
		"dd00000000000000000000000000000001",
		[]string{"dd00000000000000000000000000000002", "dd00000000000000000000000000000003"},
	)
	if len(entries) != 3 {
		t.Fatalf("expected 3 mtproto entries, got %d", len(entries))
	}
	if entries[0].Port != 1443 || entries[1].Port != 1444 || entries[2].Port != 1445 {
		t.Fatalf("expected distinct ports 1443/1444/1445, got %d/%d/%d", entries[0].Port, entries[1].Port, entries[2].Port)
	}
	if !strings.Contains(entries[1].TGLink, "port=1444") || !strings.Contains(entries[2].TGLink, "port=1445") {
		t.Fatalf("expected distinct ports in tg_link, got %q and %q", entries[1].TGLink, entries[2].TGLink)
	}
}
