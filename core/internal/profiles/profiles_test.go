package profiles

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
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
)

func TestParseAllSupportedFormatsAndNPVTRefusal(t *testing.T) {
	vlessURI := "vless://11111111-1111-1111-1111-111111111111@vless.example.com:443?type=ws&security=reality&sni=google.com&fp=chrome&pbk=abc123&sid=deadbeef&path=%2Fws&host=cdn.example.com&flow=xtls-rprx-vision#Iran-Reality"
	vmessJSON := `{"v":"2","ps":"VMess-WS","add":"vm.example.com","port":"8443","id":"22222222-2222-2222-2222-222222222222","aid":"0","scy":"auto","net":"ws","host":"vm.example.com","path":"/vm","tls":"tls","sni":"vm.example.com","alpn":"h2,http/1.1","fp":"firefox"}`
	vmessURI := "vmess://" + base64.StdEncoding.EncodeToString([]byte(vmessJSON))
	trojanURI := "trojan://secretpass@tr.example.com:443?type=grpc&security=tls&sni=tr.example.com&serviceName=trsvc#Trojan-GRPC"
	ssURI := "ss://" + base64.RawURLEncoding.EncodeToString([]byte("aes-256-gcm:sspass")) + "@ss.example.com:8388#SS-Node"
	hy2URI := "hy2://hy2pass@hy.example.com:8443?sni=hy.example.com&obfs=salamander&obfs-password=salam&upmbps=50&downmbps=100&insecure=1#HY2-Fast"
	tuicURI := "tuic://33333333-3333-3333-3333-333333333333:tuicpw@tu.example.com:443?congestion_control=bbr&udp_relay_mode=quic&alpn=h3&sni=tu.example.com#TUIC-Node"
	sshURI := "ssh://tunnel:sshpass@ssh.example.com:2222#SSH-Box"
	wgURI := "wg://cHJpdmF0ZWtleWJhc2U2NA==@162.159.192.1:2408?publickey=cHVibGlja2V5YmFzZTY0&address=172.16.0.2/32&mtu=1280&reserved=1,2,3#WG-Manual"

	subPayload := strings.Join([]string{vlessURI, vmessURI, trojanURI, ssURI, hy2URI, tuicURI, sshURI, wgURI}, "\n")
	encodedSub := base64.StdEncoding.EncodeToString([]byte(subPayload))

	list, err := ParseInput(encodedSub)
	if err != nil {
		t.Fatalf("ParseInput subscription failed: %v", err)
	}
	if len(list) != 8 {
		t.Fatalf("expected 8 parsed profiles, got %d", len(list))
	}
	if list[0].Protocol != ProtoVLESS || !list[0].Reality || list[0].Flow != "xtls-rprx-vision" || list[0].Name != "Iran-Reality" {
		t.Fatalf("unexpected VLESS parse: %+v", list[0])
	}
	if list[1].Protocol != ProtoVMess || !list[1].TLS || list[1].Transport != "ws" {
		t.Fatalf("unexpected VMess parse: %+v", list[1])
	}
	if list[2].Protocol != ProtoTrojan || list[2].Transport != "grpc" || list[2].ServiceName != "trsvc" {
		t.Fatalf("unexpected Trojan parse: %+v", list[2])
	}
	if list[3].Protocol != ProtoShadowsocks || list[3].Method != "aes-256-gcm" || list[3].Password != "sspass" {
		t.Fatalf("unexpected SS parse: %+v", list[3])
	}
	if list[4].Protocol != ProtoHysteria2 || list[4].ObfsType != "salamander" || list[4].DownMbps != 100 {
		t.Fatalf("unexpected Hysteria2 parse: %+v", list[4])
	}
	if list[5].Protocol != ProtoTUIC || list[5].Congestion != "bbr" || list[5].UDPRelay != "quic" {
		t.Fatalf("unexpected TUIC parse: %+v", list[5])
	}
	if list[6].Protocol != ProtoSSH || list[6].Username != "tunnel" || list[6].Port != 2222 {
		t.Fatalf("unexpected SSH parse: %+v", list[6])
	}
	if list[7].Protocol != ProtoWireGuard || list[7].WireGuard == nil || len(list[7].WireGuard.Reserved) != 3 {
		t.Fatalf("unexpected WG URI parse: %+v", list[7])
	}

	// AmneziaWG INI config check (verifies both parsing & honest CapabilityNote)
	awgINI := `[Interface]
PrivateKey = AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
Address = 10.66.66.2/32
MTU = 1280
Jc = 4
Jmin = 40
Jmax = 70
S1 = 15
S2 = 20
H1 = 123456
[Peer]
PublicKey = BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=
Endpoint = 198.51.100.10:51820
PersistentKeepalive = 25`
	awgList, err := ParseInput(awgINI)
	if err != nil || len(awgList) != 1 {
		t.Fatalf("parseWireGuardINI failed: %v", err)
	}
	if awgList[0].WireGuard.AWG == nil || !awgList[0].WireGuard.AWG.HasCustomObfuscation() || awgList[0].CapabilityNote == "" {
		t.Fatalf("expected AmneziaWG obfuscation warning note, got %+v", awgList[0])
	}

	// OpenVPN .ovpn inline blocks check + BuildSingBoxOptions validation
	ovpn := `client
dev tun
proto udp
remote vpn.example.com 1194
cipher AES-256-GCM
auth SHA256
<ca>
-----BEGIN CERTIFICATE-----
MIIB
-----END CERTIFICATE-----
</ca>
<tls-crypt>
-----BEGIN OpenVPN Static key V1-----
abcd
-----END OpenVPN Static key V1-----
</tls-crypt>`
	ovList, err := ParseInput(ovpn)
	if err != nil || len(ovList) != 1 || ovList[0].Protocol != ProtoOpenVPN || ovList[0].OpenVPN == nil {
		t.Fatalf("parseOpenVPN failed: err=%v list=%+v", err, ovList)
	}
	if ovList[0].OpenVPN.TLSAuthType != "tls_crypt" || ovList[0].Port != 1194 {
		t.Fatalf("unexpected OpenVPN parsed config: %+v", ovList[0].OpenVPN)
	}
	if _, err := BuildSingBoxOptions(newBoxContext(context.Background()), ovList[0], EngineOptions{}); err != nil {
		t.Fatalf("BuildSingBoxOptions openvpn failed: %v", err)
	}

	// Sing-box JSON config check
	sbJSON := `{"outbounds":[{"type":"vless","tag":"SingVLESS","server":"1.2.3.4","server_port":443,"uuid":"11111111-1111-1111-1111-111111111111"}]}`
	sbList, err := ParseInput(sbJSON)
	if err != nil || len(sbList) != 1 || sbList[0].Name != "SingVLESS" {
		t.Fatalf("parse sing-box JSON failed: err=%v list=%+v", err, sbList)
	}

	// .npvt refusal check
	if _, err := ParseInput("npvt-encrypted-binary-header\x01\x02\x03\x04\x05\x06\x07\x08"); !errors.Is(err, ErrNPVTUnsupported) {
		t.Fatalf("expected ErrNPVTUnsupported, got %v", err)
	}
}

func TestWARPRegistrationSubscriptionAndAutoPilot(t *testing.T) {
	// 1. Mock Cloudflare WARP registration endpoint
	cfMock := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.Method == http.MethodPost && r.URL.Path == "/v0a2158/reg":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"id":    "dev-1",
				"token": "tok-1",
				"config": map[string]any{
					"client_id": base64.StdEncoding.EncodeToString([]byte{9, 8, 7}),
					"interface": map[string]any{
						"addresses": map[string]string{"v4": "172.16.0.2", "v6": "fd01::2"},
					},
					"peers": []map[string]any{
						{
							"public_key": "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
							"endpoint":   map[string]string{"v4": "162.159.192.1:2408"},
						},
					},
				},
			})
		case r.Method == http.MethodPut && r.URL.Path == "/v0a2158/reg/dev-1/account":
			w.WriteHeader(http.StatusOK)
			_, _ = w.Write([]byte(`{"account_type":"unlimited"}`))
		default:
			http.NotFound(w, r)
		}
	}))
	defer cfMock.Close()

	warpProf, err := RegisterWARP(context.Background(), cfMock.Client(), cfMock.URL, "LIC-1234-5678")
	if err != nil {
		t.Fatalf("RegisterWARP failed: %v", err)
	}
	if warpProf.Protocol != ProtoWARP || warpProf.Name != "Cloudflare WARP+" || len(warpProf.WireGuard.Reserved) != 3 {
		t.Fatalf("unexpected WARP profile: %+v", warpProf)
	}

	// 2. Mock Subscription fetch
	subSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Profile-Title", "IceDragon Test Sub")
		w.Header().Set("Subscription-Userinfo", "upload=10; download=20; total=1000")
		lines := "vless://11111111-1111-1111-1111-111111111111@1.1.1.1:443#Node-A\ntrojan://pw@2.2.2.2:443#Node-B"
		_, _ = w.Write([]byte(base64.StdEncoding.EncodeToString([]byte(lines))))
	}))
	defer subSrv.Close()

	subsList, subMeta, err := FetchSubscription(context.Background(), subSrv.Client(), subSrv.URL)
	if err != nil || len(subsList) != 2 || subMeta.Name != "IceDragon Test Sub" {
		t.Fatalf("FetchSubscription failed: len=%d meta=%+v err=%v", len(subsList), subMeta, err)
	}

	// 3. AutoPilot offline probe test (simulate port 80 reachable + DoH RTT)
	port80Ln, _ := net.Listen("tcp", "127.0.0.1:0")
	defer port80Ln.Close()
	go func() {
		for {
			c, err := port80Ln.Accept()
			if err != nil {
				return
			}
			_ = c.Close()
		}
	}()
	report := RunAutoPilot(context.Background(), "wifi-home", AutoPilotHooks{
		DialTCP: func(_ context.Context, addr string) (net.Conn, error) {
			if strings.HasSuffix(addr, ":80") {
				return net.DialTimeout("tcp", port80Ln.Addr().String(), time.Second)
			}
			return nil, errors.New("simulated TLS block")
		},
		ProbeDoH: func(_ context.Context, rawURL string) (int, error) {
			if strings.Contains(rawURL, "cloudflare") {
				return 18, nil
			}
			return 45, nil
		},
	})
	if !report.Port80Fallback || report.RecommendedPort != 80 || !strings.Contains(report.FastestDoH, "cloudflare") {
		t.Fatalf("unexpected AutoPilot report: %+v", report)
	}
}

func TestSingBoxEngineEndToEndShadowsocksLoopback(t *testing.T) {
	// Start a local HTTP target behind our loopback sing-box Shadowsocks server.
	targetSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.WriteString(w, "SINGBOX_ENGINE_OK")
	}))
	defer targetSrv.Close()
	targetHostPort := strings.TrimPrefix(targetSrv.URL, "http://")

	// Allocate a free port for the Shadowsocks inbound server.
	tmpLn, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("listen failed: %v", err)
	}
	ssPort := tmpLn.Addr().(*net.TCPAddr).Port
	_ = tmpLn.Close()

	// Spin up an isolated in-memory sing-box Shadowsocks inbound server.
	ctx := context.Background()
	inReg := inbound.NewRegistry()
	ss.RegisterInbound(inReg)
	outReg := outbound.NewRegistry()
	direct.RegisterOutbound(outReg)
	dnsReg := dns.NewTransportRegistry()
	local.RegisterTransport(dnsReg)
	srvCtx := box.Context(ctx, inReg, outReg, endpoint.NewRegistry(), dnsReg, boxService.NewRegistry(), certificate.NewRegistry())

	listenAddr := badoption.Addr(netip.MustParseAddr("127.0.0.1"))
	ssServer, err := box.New(box.Options{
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
					Password:      "test-secret-key",
				},
			}},
			Outbounds: []option.Outbound{{Type: "direct", Tag: "direct", Options: &option.DirectOutboundOptions{}}},
		},
	})
	if err != nil {
		t.Fatalf("create test shadowsocks server failed: %v", err)
	}
	if err := ssServer.Start(); err != nil {
		t.Fatalf("start test shadowsocks server failed: %v", err)
	}
	defer ssServer.Close()

	// Connect our Engine as a Shadowsocks client through URI import!
	ssURI := "ss://" + base64.RawURLEncoding.EncodeToString([]byte("aes-128-gcm:test-secret-key")) + "@127.0.0.1:" + strconv.Itoa(ssPort) + "#Local-SS"
	parsed, err := ParseInput(ssURI)
	if err != nil || len(parsed) != 1 {
		t.Fatalf("ParseInput ss failed: %v", err)
	}

	eng, err := StartEngine(ctx, parsed[0], EngineOptions{})
	if err != nil {
		t.Fatalf("StartEngine ss failed: %v", err)
	}
	defer eng.Close()

	httpClient := &http.Client{
		Transport: &http.Transport{
			DialContext: func(_ context.Context, _, addr string) (net.Conn, error) {
				return eng.OpenTunnel(addr)
			},
		},
	}
	resp, err := httpClient.Get("http://" + targetHostPort)
	if err != nil {
		t.Fatalf("HTTP GET via sing-box Engine failed: %v", err)
	}
	body, _ := io.ReadAll(resp.Body)
	_ = resp.Body.Close()
	if string(body) != "SINGBOX_ENGINE_OK" {
		t.Fatalf("unexpected tunneled body: %q", string(body))
	}

	// Verify BatchPing & SelectFastest end-to-end
	deadProfile := parsed[0]
	deadProfile.ID = "dead-1"
	deadProfile.Name = "Dead-Node"
	deadProfile.Port = 1

	tested := BatchPing(ctx, []Profile{deadProfile, parsed[0]}, "http://"+targetHostPort, 2)
	best, ok := SelectFastest(tested)
	if !ok || best.Name != "Local-SS" || best.LatencyMs <= 0 {
		t.Fatalf("SelectFastest mismatch: ok=%v best=%+v tested=%+v", ok, best, tested)
	}
}

func TestCountryInferenceModernWARPAndGVisorStart(t *testing.T) {
	cases := []struct {
		name string
		want string
	}{
		{"🇩🇪 Frankfurt VLESS", "DE"},
		{"🇳🇱 Amsterdam Speed", "NL"},
		{"[US] New York 01", "US"},
		{"آلمان سریع", "DE"},
		{"Finland-Helsinki", "FI"},
	}
	for _, tc := range cases {
		got, _ := InferCountryFromName(tc.name)
		if got != tc.want {
			t.Fatalf("InferCountryFromName(%q) = %q, want %q", tc.name, got, tc.want)
		}
	}

	// ParseInput populates CountryCode offline cleanly.
	parsed, err := ParseInput("vless://11111111-1111-1111-1111-111111111111@198.51.100.1:443?security=tls#%F0%9F%87%A9%F0%9F%87%AA%20Berlin")
	if err != nil || len(parsed) != 1 || parsed[0].CountryCode != "DE" {
		t.Fatalf("expected DE country code from URI fragment, got err=%v parsed=%+v", err, parsed)
	}

	// Verify Mirrly modern v0a4471 WARP registration payload & :0 endpoint port handling.
	mockModern := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.Method == http.MethodPost && r.URL.Path == "/v0a4471/reg":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"id":    "dev-modern",
				"token": "tok-modern",
				"config": map[string]any{
					"client_id": base64.StdEncoding.EncodeToString([]byte{1, 2, 3}),
					"interface": map[string]any{
						"addresses": map[string]string{"v4": "172.16.0.2", "v6": "fd01::2"},
					},
					"peers": []map[string]any{
						{
							"public_key": "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
							"endpoint": map[string]any{
								"v4":    "162.159.192.5:0",
								"ports": []int{500, 2408, 4500},
							},
						},
					},
				},
			})
		case r.Method == http.MethodPut && r.URL.Path == "/v0a4471/reg/dev-modern/account":
			w.WriteHeader(http.StatusOK)
		default:
			http.NotFound(w, r)
		}
	}))
	defer mockModern.Close()

	warpProf, err := RegisterWARP(context.Background(), mockModern.Client(), mockModern.URL, "LIC-TEST-4471")
	if err != nil {
		t.Fatalf("RegisterWARP modern failed: %v", err)
	}
	if warpProf.Server != "162.159.192.5" || warpProf.Port != 500 || warpProf.Name != "Cloudflare WARP+" {
		t.Fatalf("unexpected WARP modern profile: %+v", warpProf)
	}

	// Under `-tags with_gvisor`, Starting a WARP WireGuard engine must succeed!
	eng, err := StartEngine(context.Background(), warpProf, EngineOptions{})
	if err != nil {
		if strings.Contains(err.Error(), "with_gvisor") {
			t.Skip("gVisor stack disabled in default non-tagged build; verify with -tags with_gvisor")
		}
		t.Fatalf("StartEngine WARP failed: %v", err)
	}
	_ = eng.Close()
}
