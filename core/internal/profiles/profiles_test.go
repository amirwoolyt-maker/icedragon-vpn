package profiles

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"encoding/pem"
	"errors"
	"io"
	"math/big"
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
	"github.com/sagernet/sing-box/protocol/openvpn"
	ss "github.com/sagernet/sing-box/protocol/shadowsocks"
	"github.com/sagernet/sing-box/transport/v2raywebsocket"
	"github.com/sagernet/sing/common/auth"
	"github.com/sagernet/sing/common/buf"
	"github.com/sagernet/sing/common/bufio"
	sjson "github.com/sagernet/sing/common/json"
	"github.com/sagernet/sing/common/json/badoption"
	"github.com/sagernet/ws"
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

	// AmneziaWG INI config check (verifies parsing, RawURI & active CapabilityNote)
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
H2 = 234567
H3 = 345678
H4 = 456789
[Peer]
PublicKey = BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=
Endpoint = 198.51.100.10:51820
PersistentKeepalive = 25`
	awgList, err := ParseInput(awgINI)
	if err != nil || len(awgList) != 1 {
		t.Fatalf("parseWireGuardINI failed: %v", err)
	}
	if awgList[0].WireGuard.AWG == nil || !awgList[0].WireGuard.AWG.HasCustomObfuscation() || awgList[0].RawURI == "" {
		t.Fatalf("expected active AmneziaWG obfuscation and RawURI, got %+v", awgList[0])
	}
	reparsedAWG, err := ParseInput(awgList[0].RawURI)
	if err != nil || len(reparsedAWG) != 1 || !reparsedAWG[0].WireGuard.AWG.HasCustomObfuscation() || reparsedAWG[0].WireGuard.AWG.H4 != 456789 {
		t.Fatalf("round-trip wg:// AmneziaWG URI parse failed: err=%v got=%+v", err, reparsedAWG)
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

	// OpenVPN BOM, tab-separated remote, tcp4-client normalization, and inline <auth-user-pass>
	ovpnEdge := "\ufeffclient\nproto\ttcp4-client\nremote\tvpn2.example.com\t443\t# primary\nnobind\n<auth-user-pass>\nwinduser\nwindpass123\n</auth-user-pass>"
	ovEdgeList, err := ParseInput(ovpnEdge)
	if err != nil || len(ovEdgeList) != 1 || ovEdgeList[0].OpenVPN == nil {
		t.Fatalf("edge parseOpenVPN failed: err=%v list=%+v", err, ovEdgeList)
	}
	if ovEdgeList[0].OpenVPN.Network != "tcp" || ovEdgeList[0].OpenVPN.Username != "winduser" || ovEdgeList[0].OpenVPN.Password != "windpass123" || ovEdgeList[0].Port != 443 {
		t.Fatalf("unexpected OpenVPN edge fields: %+v %+v", ovEdgeList[0], ovEdgeList[0].OpenVPN)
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

func TestAutoPilotPrefersRecordOverSNIAndKeepsPort443(t *testing.T) {
	if got, port := selectAutoPilotRecommendation(false, true, true, true); got != "record" || port != 443 {
		t.Fatalf("got (%q, %d), want (record, 443)", got, port)
	}
	if got, port := selectAutoPilotRecommendation(false, true, false, true); got != "record" || port != 443 {
		t.Fatalf("record-only got (%q, %d), want (record, 443)", got, port)
	}
	if got, port := selectAutoPilotRecommendation(false, false, true, true); got != "sni" || port != 443 {
		t.Fatalf("sni-only got (%q, %d), want (sni, 443)", got, port)
	}
	if got, port := selectAutoPilotRecommendation(true, true, true, true); got != "off" || port != 443 {
		t.Fatalf("direct-ok got (%q, %d), want (off, 443)", got, port)
	}
	if got, port := selectAutoPilotRecommendation(false, false, false, true); got != "off" || port != 80 {
		t.Fatalf("all-tls-failed got (%q, %d), want (off, 80)", got, port)
	}

	// Verify probeAutoPilotDoH rejects non-2xx HTTP status (e.g. 404/415) and accepts 200.
	badDoH := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusUnsupportedMediaType)
	}))
	defer badDoH.Close()
	if rtt, err := probeAutoPilotDoH(context.Background(), badDoH.Client(), badDoH.URL); err == nil || rtt >= 0 {
		t.Fatalf("expected non-2xx DoH to fail, got rtt=%d err=%v", rtt, err)
	}
	okDoH := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(`{"Status":0}`))
	}))
	defer okDoH.Close()
	if rtt, err := probeAutoPilotDoH(context.Background(), okDoH.Client(), okDoH.URL); err != nil || rtt < 0 {
		t.Fatalf("expected HTTP 200 DoH to succeed, got rtt=%d err=%v", rtt, err)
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
	if err := eng.Close(); err != nil {
		t.Fatalf("close WARP engine: %v", err)
	}
}

func TestAmneziaWGWireObfuscationAndEngine(t *testing.T) {
	srvConn, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("listen udp: %v", err)
	}
	defer srvConn.Close()
	cliConn, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("listen cli udp: %v", err)
	}
	defer cliConn.Close()

	params := AmneziaWGParams{
		Jc:   3,
		Jmin: 24,
		Jmax: 48,
		S1:   15,
		S2:   20,
		H1:   123456,
		H2:   234567,
		H3:   345678,
		H4:   456789,
	}
	awgCli := newAWGPacketConn(cliConn, params)

	// Send 148-byte WireGuard initiation packet -> must emit 3 junk datagrams + padded H1 packet
	initPkt := make([]byte, 148)
	binary.LittleEndian.PutUint32(initPkt[:4], 1)
	initPkt[10] = 0xAA
	if _, err := awgCli.WriteTo(initPkt, srvConn.LocalAddr()); err != nil {
		t.Fatalf("awg WriteTo initiation failed: %v", err)
	}

	_ = srvConn.SetReadDeadline(time.Now().Add(2 * time.Second))
	buf := make([]byte, 2048)
	for i := 0; i < 3; i++ {
		n, _, err := srvConn.ReadFrom(buf)
		if err != nil {
			t.Fatalf("expected junk packet %d: %v", i, err)
		}
		if n < 24 || n > 48 {
			t.Fatalf("junk packet %d len=%d outside [24,48]", i, n)
		}
	}
	n, clientAddr, err := srvConn.ReadFrom(buf)
	if err != nil {
		t.Fatalf("expected padded initiation: %v", err)
	}
	if n != 15+148 {
		t.Fatalf("expected padded initiation len=%d, got %d", 15+148, n)
	}
	if gotH1 := binary.LittleEndian.Uint32(buf[15:19]); gotH1 != 123456 {
		t.Fatalf("expected H1=%d, got %d", 123456, gotH1)
	}
	if buf[15+10] != 0xAA {
		t.Fatalf("initiation payload mismatch")
	}

	// Send server junk + S2-padded response with H2 header -> client must drop junk and restore type=2
	_, _ = srvConn.WriteTo([]byte("random-junk-burst"), clientAddr)
	respPkt := make([]byte, 20+92)
	binary.LittleEndian.PutUint32(respPkt[20:24], 234567)
	respPkt[20+8] = 0xBB
	if _, err := srvConn.WriteTo(respPkt, clientAddr); err != nil {
		t.Fatalf("srv write response: %v", err)
	}

	_ = awgCli.SetReadDeadline(time.Now().Add(2 * time.Second))
	recvBuf := make([]byte, 256)
	rn, _, err := awgCli.ReadFrom(recvBuf)
	if err != nil || rn != 92 || binary.LittleEndian.Uint32(recvBuf[:4]) != 2 || recvBuf[8] != 0xBB {
		t.Fatalf("awg ReadFrom response failed: n=%d err=%v type=%d byte=%x", rn, err, binary.LittleEndian.Uint32(recvBuf[:4]), recvBuf[8])
	}

	// Verify StartEngine boots cleanly with AmneziaWG detour outbound
	awgProf := Profile{
		Name:     "AWG-Engine-Test",
		Protocol: ProtoWireGuard,
		Server:   "127.0.0.1",
		Port:     51820,
		WireGuard: &WireGuardConfig{
			PrivateKey:     "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=",
			PeerPublicKey:  "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=",
			LocalAddresses: []string{"10.66.66.2/32"},
			AWG:            &params,
		},
	}
	eng, err := StartEngine(context.Background(), awgProf, EngineOptions{})
	if err != nil {
		if strings.Contains(err.Error(), "with_gvisor") {
			t.Skip("gVisor stack disabled in default non-tagged build")
		}
		t.Fatalf("StartEngine AmneziaWG failed: %v", err)
	}
	if err := eng.Close(); err != nil {
		t.Fatalf("close AWG engine: %v", err)
	}
}

func TestMASQUERegistrationAndURIRoundTrip(t *testing.T) {
	srvPriv, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	srvSPKI, _ := x509.MarshalPKIXPublicKey(&srvPriv.PublicKey)
	srvSPKIB64 := base64.StdEncoding.EncodeToString(srvSPKI)

	cfMock := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.Method == http.MethodPost && r.URL.Path == "/v0a4471/reg":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"id":    "dev-masque-reg",
				"token": "tok-masque-reg",
				"config": map[string]any{
					"interface": map[string]any{
						"addresses": map[string]string{"v4": "172.16.0.9", "v6": "fd01::9"},
					},
					"peers": []map[string]any{
						{"public_key": "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=", "endpoint": map[string]string{"v4": "162.159.192.1:2408"}},
					},
				},
			})
		case r.Method == http.MethodPatch && r.URL.Path == "/v0a4471/reg/dev-masque-reg":
			body, _ := io.ReadAll(r.Body)
			if !strings.Contains(string(body), `"tunnel_type":"masque"`) || !strings.Contains(string(body), `"key_type":"secp256r1"`) {
				t.Fatalf("unexpected MASQUE enroll payload: %s", string(body))
			}
			_ = json.NewEncoder(w).Encode(map[string]any{
				"id":    "dev-masque-reg",
				"token": "tok-masque-reg",
				"config": map[string]any{
					"interface": map[string]any{
						"addresses": map[string]string{"v4": "172.16.0.9", "v6": "fd01::9"},
					},
					"peers": []map[string]any{
						{
							"public_key": srvSPKIB64,
							"endpoint":   map[string]string{"v4": "162.159.198.2:443"},
						},
					},
				},
			})
		case r.Method == http.MethodPut && r.URL.Path == "/v0a4471/reg/dev-masque-reg/account":
			w.WriteHeader(http.StatusOK)
		default:
			http.NotFound(w, r)
		}
	}))
	defer cfMock.Close()

	prof, err := RegisterMASQUE(context.Background(), cfMock.Client(), cfMock.URL, "LIC-MASQUE-1")
	if err != nil {
		t.Fatalf("RegisterMASQUE failed: %v", err)
	}
	if prof.Protocol != ProtoMASQUE || prof.Server != "162.159.198.2" || prof.Port != 443 || prof.MASQUE == nil {
		t.Fatalf("unexpected MASQUE profile: %+v", prof)
	}
	if prof.MASQUE.EndpointPinSPKI != srvSPKIB64 || !strings.HasPrefix(prof.RawURI, "warp-masque://") {
		t.Fatalf("expected enrolled pin + warp-masque RawURI, got %+v", prof)
	}
	reparsed, err := ParseInput(prof.RawURI)
	if err != nil || len(reparsed) != 1 || reparsed[0].Protocol != ProtoMASQUE || reparsed[0].MASQUE.EndpointPinSPKI != srvSPKIB64 || reparsed[0].MASQUE.PrivateKeyPKCS8 != prof.MASQUE.PrivateKeyPKCS8 {
		t.Fatalf("ParseInput(warp-masque://) round-trip failed: err=%v parsed=%+v", err, reparsed)
	}
}

func TestEgressDetourAndTunnelDNSAndSSTrailingSlash(t *testing.T) {
	// Verify ss:// URIs with trailing slash before ? or # parse cleanly.
	ssSlash := "ss://" + base64.RawURLEncoding.EncodeToString([]byte("chacha20-ietf-poly1305:pw123")) + "@198.51.100.77:8443/?outline=1#SS-Slash"
	parsed, err := ParseInput(ssSlash)
	if err != nil || len(parsed) != 1 {
		t.Fatalf("ParseInput ss trailing slash failed: err=%v parsed=%+v", err, parsed)
	}
	if parsed[0].Server != "198.51.100.77" || parsed[0].Port != 8443 || parsed[0].Name != "SS-Slash" {
		t.Fatalf("unexpected ss trailing-slash profile: %+v", parsed[0])
	}

	samples := []string{
		"vless://11111111-1111-1111-1111-111111111111@1.2.3.4:443?security=tls#VLESS-Node",
		"trojan://secret@1.2.3.5:443#Trojan-Node",
		ssSlash,
		"hy2://pw@1.2.3.6:443#HY2-Node",
		"ssh://user:pw@1.2.3.7:22#SSH-Node",
		"wg://cHJpdmF0ZWtleWJhc2U2NA==@162.159.192.1:2408?publickey=cHVibGlja2V5YmFzZTY0#WG-Node",
	}
	ctx := newBoxContext(context.Background())
	for _, uri := range samples {
		list, err := ParseInput(uri)
		if err != nil || len(list) == 0 {
			t.Fatalf("ParseInput(%q) failed: %v", uri, err)
		}
		opts, err := BuildSingBoxOptions(ctx, list[0], EngineOptions{})
		if err != nil {
			t.Fatalf("BuildSingBoxOptions(%q) failed: %v", list[0].Protocol, err)
		}
		raw, err := sjson.MarshalContext(ctx, opts)
		if err != nil {
			t.Fatalf("sjson.MarshalContext(%q) failed: %v", list[0].Protocol, err)
		}
		s := string(raw)
		if !strings.Contains(s, `"type":"egress"`) || !strings.Contains(s, `"tag":"egress-direct"`) {
			t.Fatalf("expected egress-direct outbound in %s: %s", list[0].Protocol, s)
		}
		if !strings.Contains(s, `"detour":"egress-direct"`) {
			t.Fatalf("expected upstream detour=egress-direct in %s: %s", list[0].Protocol, s)
		}
		if !strings.Contains(s, `"type":"egress-dns"`) || !strings.Contains(s, `"tag":"egress-dns"`) {
			t.Fatalf("expected egress-dns transport in %s: %s", list[0].Protocol, s)
		}
		if !strings.Contains(s, `"tunnel-dns"`) {
			t.Fatalf("expected tunnel-dns in %s: %s", list[0].Protocol, s)
		}
	}
}

func TestOpenVPNLegacyCipherTranslatesToDataCiphersAndIKEv2UDPPing(t *testing.T) {
	// 1. Verify OpenVPN .ovpn with `cipher AES-256-CBC` builds valid sing-box options
	// in `tls` mode (moving `cipher` into `data_ciphers_fallback` / `data_ciphers`,
	// which sing-box 1.14+ requires instead of failing on `cipher`!).
	ovpnRaw := strings.Join([]string{
		"client",
		"dev tun",
		"proto udp",
		"remote 198.51.100.88 1194",
		"cipher AES-256-CBC",
		"auth SHA256",
		"comp-lzo no",
		"<ca>",
		"-----BEGIN CERTIFICATE-----",
		"MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAtest",
		"-----END CERTIFICATE-----",
		"</ca>",
	}, "\n")
	parsed, err := ParseInput(ovpnRaw)
	if err != nil || len(parsed) != 1 || parsed[0].Protocol != ProtoOpenVPN {
		t.Fatalf("ParseInput(.ovpn) failed: err=%v parsed=%+v", err, parsed)
	}
	ep, err := buildOpenVPNEndpoint(parsed[0])
	if err != nil {
		t.Fatalf("buildOpenVPNEndpoint failed: %v", err)
	}
	ovOpts, ok := ep.Options.(*option.OpenVPNClientEndpointOptions)
	if !ok {
		t.Fatalf("unexpected OpenVPN endpoint options type: %T", ep.Options)
	}
	if ovOpts.Cipher != "" {
		t.Fatalf("expected OpenVPN TLS mode Cipher field to be cleared for sing-box, got %q", ovOpts.Cipher)
	}
	if ovOpts.DataCiphersFallback != "AES-256-CBC" || len(ovOpts.DataCiphers) == 0 {
		t.Fatalf("expected cipher translated into DataCiphersFallback/DataCiphers, got fallback=%q list=%v", ovOpts.DataCiphersFallback, ovOpts.DataCiphers)
	}
	if parsed[0].OpenVPN.CompressionLZO != "no" {
		t.Fatalf("expected comp-lzo parsed cleanly, got %q", parsed[0].OpenVPN.CompressionLZO)
	}

	// 1b. Verify VerifyX509Name propagates into sing-box OpenVPN TLS ServerName/ServerNameType.
	parsed[0].OpenVPN.VerifyX509Name = "nl-001.windscribe.com"
	epX509, err := buildOpenVPNEndpoint(parsed[0])
	if err != nil {
		t.Fatalf("buildOpenVPNEndpoint(x509) failed: %v", err)
	}
	ovOptsX509 := epX509.Options.(*option.OpenVPNClientEndpointOptions)
	if ovOptsX509.TLS == nil || ovOptsX509.TLS.ServerName != "nl-001.windscribe.com" || ovOptsX509.TLS.ServerNameType != "name" {
		t.Fatalf("expected VerifyX509Name mapped to TLS ServerName/ServerNameType=name, got %+v", ovOptsX509.TLS)
	}

	// 2. Verify RFC 7296 IKE_SA_INIT UDP probe measures real loopback UDP responder RTT,
	// rejects NO_PROPOSAL_CHOSEN, and rejects mismatched Initiator SPI.
	runMockIKE := func(replyMode string) int {
		pc, err := net.ListenPacket("udp", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		defer pc.Close()
		go func() {
			buf := make([]byte, 2048)
			n, addr, rerr := pc.ReadFrom(buf)
			if rerr != nil || n < 28 {
				return
			}
			var body []byte
			if replyMode == "no_proposal" {
				// Notify payload: [next=0, flags=0, len=8, proto=0, spiSize=0, msgType=14 (NO_PROPOSAL_CHOSEN)]
				body = []byte{0, 0, 0, 8, 0, 0, 0, 14}
			} else {
				// SA payload (4 + 36 = 40B): proposal len=36, num=1, proto=IKE(1), spiLen=0, transforms=3:
				// T1: ENCR_AES_GCM_16 (20) + keyLen=256 (12B)
				// T2: PRF_HMAC_SHA2_256 (5) (8B)
				// T3: DH_ECP_256 (19) (8B)
				// Total transforms = 12 + 8 + 8 = 28B; proposal = 8 + 28 = 36B; SA payload = 4 + 36 = 40B.
				body = []byte{
					0, 0, 0, 40, // Generic SA payload header (next=0, len=40)
					0, 0, 0, 36, 1, 1, 0, 3, // Proposal header (last, len=36, num=1, proto=IKE, spiLen=0, count=3)
					3, 0, 0, 12, 1, 0, 0, 20, 0x80, 0x0e, 0x01, 0x00, // ENCR_AES_GCM_16 256-bit
					3, 0, 0, 8, 2, 0, 0, 5, // PRF_HMAC_SHA2_256
					0, 0, 0, 8, 4, 0, 0, 19, // DH_ECP_256
				}
			}
			reply := make([]byte, 28+len(body))
			copy(reply[:8], buf[:8])
			if replyMode == "bad_spi" {
				reply[0] ^= 0xff
			}
			binary.BigEndian.PutUint64(reply[8:16], 0x0102030405060708) // Responder SPI
			if replyMode == "no_proposal" {
				reply[16] = 41 // Notify
			} else {
				reply[16] = 33 // SA
			}
			reply[17] = 0x20 // IKEv2
			reply[18] = 34   // IKE_SA_INIT
			reply[19] = 0x20 // Response flag
			binary.BigEndian.PutUint32(reply[24:28], uint32(len(reply)))
			copy(reply[28:], body)
			_, _ = pc.WriteTo(reply, addr)
		}()
		addr := pc.LocalAddr().(*net.UDPAddr)
		ikeProf := Profile{
			ID:       "ws_ike_test",
			Name:     "Windscribe IKEv2",
			Protocol: ProtoIKEv2,
			Server:   "127.0.0.1",
			Port:     addr.Port,
		}
		return PingProfile(context.Background(), ikeProf, "")
	}
	if rtt := runMockIKE("ok"); rtt <= 0 {
		t.Fatalf("expected positive RTT from valid IKEv2 SA response, got %d", rtt)
	}
	if rtt := runMockIKE("no_proposal"); rtt > 0 {
		t.Fatalf("expected NO_PROPOSAL_CHOSEN to return failure (<=0), got %d", rtt)
	}
	if rtt := runMockIKE("bad_spi"); rtt > 0 {
		t.Fatalf("expected mismatched Initiator SPI to return failure (<=0), got %d", rtt)
	}
}

func TestMASQUEShareURIRoundTripSpecialChars(t *testing.T) {
	// Include '+', '/', '=', and '%' so any QueryUnescape or double-unescape regression fails loudly.
	keyWithSpecials := "MIGHAgEAMBMGByqGSM49+AgEGCCqGSM49/AwEHBG0=+%2B/"
	orig := Profile{
		Name:     "WARP MASQUE Special",
		Protocol: ProtoMASQUE,
		Server:   "162.159.198.2",
		Port:     443,
		MASQUE: &MASQUEConfig{
			DeviceID:        "dev-special-1",
			PrivateKeyPKCS8: keyWithSpecials,
			EndpointPinSPKI: "AbCd+EfG/HiJ=KlM",
			LocalAddresses:  []string{"172.16.0.2/32"},
			SNI:             defaultMASQUESNI,
			MTU:             1280,
		},
	}

	uri := BuildMASQUEShareURI(orig)
	parsed, err := ParseInput(uri)
	if err != nil || len(parsed) != 1 {
		t.Fatalf("ParseInput(BuildMASQUEShareURI) failed: err=%v len=%d uri=%s", err, len(parsed), uri)
	}
	if got := parsed[0].MASQUE.PrivateKeyPKCS8; got != keyWithSpecials {
		t.Fatalf("PrivateKeyPKCS8 corrupted on round-trip: got %q want %q (uri=%s)", got, keyWithSpecials, uri)
	}
	if got := parsed[0].MASQUE.EndpointPinSPKI; got != orig.MASQUE.EndpointPinSPKI {
		t.Fatalf("EndpointPinSPKI corrupted on round-trip: got %q want %q", got, orig.MASQUE.EndpointPinSPKI)
	}

	// Also confirm externally percent-encoded userinfo (%2B, %2F, %3D, %25) decodes losslessly.
	extURI := "warp-masque://MIGH%2BAgEG%2FAwEHBG0%3D%252B@162.159.198.2:443?sni=masque.cloudflareclient.com#Ext"
	wantExt := "MIGH+AgEG/AwEHBG0=%2B"
	extParsed, err := ParseInput(extURI)
	if err != nil || len(extParsed) != 1 {
		t.Fatalf("ParseInput(extURI) failed: err=%v len=%d", err, len(extParsed))
	}
	if got := extParsed[0].MASQUE.PrivateKeyPKCS8; got != wantExt {
		t.Fatalf("extURI PrivateKeyPKCS8 = %q, want %q", got, wantExt)
	}
}

func TestWireGuardShareURIRoundTripSpecialChars(t *testing.T) {
	// Confirm wg:// and wireguard:// preserve '+', '/', '=', and '%' without
	// QueryUnescape turning '+' into ' ' or double-unescaping '%2B'.
	privWithSpecials := "AbCd+EfGh/IjKl+MnOp=+%2B/"
	orig := Profile{
		Name:     "WARP Special",
		Protocol: ProtoWARP,
		Server:   "162.159.192.1",
		Port:     2408,
		WireGuard: &WireGuardConfig{
			PrivateKey:     privWithSpecials,
			PeerPublicKey:  "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
			LocalAddresses: []string{"172.16.0.2/32"},
			MTU:            1280,
		},
	}
	uri := BuildWireGuardShareURI(orig)
	parsed, err := ParseInput(uri)
	if err != nil || len(parsed) != 1 {
		t.Fatalf("ParseInput(BuildWireGuardShareURI) failed: err=%v len=%d uri=%s", err, len(parsed), uri)
	}
	if got := parsed[0].WireGuard.PrivateKey; got != privWithSpecials {
		t.Fatalf("WireGuard PrivateKey corrupted on round-trip: got %q want %q (uri=%s)", got, privWithSpecials, uri)
	}
	if got := parsed[0].WireGuard.PeerPublicKey; got != orig.WireGuard.PeerPublicKey {
		t.Fatalf("WireGuard PeerPublicKey corrupted on round-trip: got %q want %q", got, orig.WireGuard.PeerPublicKey)
	}

	extURI := "wireguard://AbCd%2BEfGh%2FIjKl%3D%252B@162.159.192.1:2408?publickey=bmXOC%2BF1FxEMF9dyiK2H5%2F1SUtzH0JuVo51h2wPfgyo%3D#Ext"
	wantExt := "AbCd+EfGh/IjKl=%2B"
	extParsed, err := ParseInput(extURI)
	if err != nil || len(extParsed) != 1 {
		t.Fatalf("ParseInput(extURI) failed: err=%v len=%d", err, len(extParsed))
	}
	if got := extParsed[0].WireGuard.PrivateKey; got != wantExt {
		t.Fatalf("extURI WireGuard PrivateKey = %q, want %q", got, wantExt)
	}
}

func TestOpenVPNPortDirectiveWaitReadyStealthAndWStunnelEndToEnd(t *testing.T) {
	// 1. Verify separate `port <N>` directive overrides default 1194 even when placed after `remote`.
	sepOVPN := strings.Join([]string{
		"client",
		"dev tun",
		"remote 198.51.100.77",
		"port 443",
		"proto tcp-client",
		"<ca>",
		"-----BEGIN CERTIFICATE-----",
		"MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAtest",
		"-----END CERTIFICATE-----",
		"</ca>",
	}, "\n")
	sepParsed, err := ParseInput(sepOVPN)
	if err != nil || len(sepParsed) != 1 || sepParsed[0].Port != 443 || sepParsed[0].OpenVPN == nil || sepParsed[0].OpenVPN.Network != "tcp" {
		t.Fatalf("ParseInput(separate port directive) failed: err=%v parsed=%+v", err, sepParsed)
	}

	// 2. Generate self-signed OpenVPN CA + server cert (with ServerAuth EKU & SAN) + outer TLS cert.
	genCert := func(cn string, isCA bool, parentCert *x509.Certificate, parentKey *ecdsa.PrivateKey) (string, string, *x509.Certificate, *ecdsa.PrivateKey) {
		key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
		if err != nil {
			t.Fatal(err)
		}
		tmpl := &x509.Certificate{
			SerialNumber: big.NewInt(time.Now().UnixNano()),
			Subject:      pkix.Name{CommonName: cn},
			NotBefore:    time.Now().Add(-time.Hour),
			NotAfter:     time.Now().Add(24 * time.Hour),
			DNSNames:     []string{cn},
			IPAddresses:  []net.IP{net.ParseIP("127.0.0.1")},
		}
		if isCA {
			tmpl.IsCA = true
			tmpl.BasicConstraintsValid = true
			tmpl.KeyUsage = x509.KeyUsageCertSign | x509.KeyUsageCRLSign
		} else {
			tmpl.KeyUsage = x509.KeyUsageDigitalSignature | x509.KeyUsageKeyEncipherment
			tmpl.ExtKeyUsage = []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth, x509.ExtKeyUsageClientAuth}
		}
		signerCert, signerKey := tmpl, key
		if parentCert != nil {
			signerCert, signerKey = parentCert, parentKey
		}
		der, err := x509.CreateCertificate(rand.Reader, tmpl, signerCert, &key.PublicKey, signerKey)
		if err != nil {
			t.Fatal(err)
		}
		parsedCert, err := x509.ParseCertificate(der)
		if err != nil {
			t.Fatal(err)
		}
		keyBytes, err := x509.MarshalPKCS8PrivateKey(key)
		if err != nil {
			t.Fatal(err)
		}
		certPEM := string(pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der}))
		keyPEM := string(pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: keyBytes}))
		return certPEM, keyPEM, parsedCert, key
	}

	caPEM, _, caCert, caKey := genCert("test-ovpn-ca", true, nil, nil)
	srvCertPEM, srvKeyPEM, _, _ := genCert("ovpn-loopback.windscribe.com", false, caCert, caKey)

	targetHTTP := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte("OVPN_E2E_OK"))
	}))
	defer targetHTTP.Close()
	_, targetPort, _ := net.SplitHostPort(strings.TrimPrefix(targetHTTP.URL, "http://"))
	tunProbeURL := "http://" + net.JoinHostPort("10.99.0.1", targetPort)

	// Allocate loopback TCP port for authentic in-process sing-box OpenVPN TCP server.
	ovProbe, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	ovPort := ovProbe.Addr().(*net.TCPAddr).Port
	_ = ovProbe.Close()

	inReg := inbound.NewRegistry()
	outReg := outbound.NewRegistry()
	direct.RegisterOutbound(outReg)
	epReg := endpoint.NewRegistry()
	openvpn.RegisterEndpoint(epReg)
	dnsReg := dns.NewTransportRegistry()
	local.RegisterTransport(dnsReg)
	boxCtx := box.Context(context.Background(), inReg, outReg, epReg, dnsReg, boxService.NewRegistry(), certificate.NewRegistry())

	listenAddr := badoption.Addr(netip.MustParseAddr("127.0.0.1"))
	poolNet := netip.MustParsePrefix("10.99.0.1/24")
	ovServer, err := box.New(box.Options{
		Context: boxCtx,
		Options: option.Options{
			Log: &option.LogOptions{Disabled: true},
			DNS: &option.DNSOptions{
				RawDNSOptions: option.RawDNSOptions{
					Servers: []option.DNSServerOptions{{Type: "local", Tag: "local", Options: &option.LocalDNSServerOptions{}}},
					Final:   "local",
				},
			},
			Endpoints: []option.Endpoint{{
				Type: "openvpn-server",
				Tag:  "ovpn-srv",
				Options: &option.OpenVPNServerEndpointOptions{
					ListenOptions: option.ListenOptions{Listen: &listenAddr, ListenPort: uint16(ovPort)},
					Mode:          "tls",
					Network:       "tcp",
					Address:       badoption.Listable[netip.Prefix]{poolNet},
					Users:         []auth.User{{Username: "ovuser", Password: "ovpass"}},
					DataCiphers:   badoption.Listable[string]{"AES-256-GCM", "AES-128-GCM", "CHACHA20-POLY1305"},
					TLS: &option.OpenVPNInboundTLSOptions{
						Certificate:             badoption.Listable[string]{srvCertPEM},
						Key:                     badoption.Listable[string]{srvKeyPEM},
						ClientCertificate:       badoption.Listable[string]{caPEM},
						VerifyClientCertificate: "none",
						RemoteCertificateTLS:    "none",
					},
				},
			}},
			Outbounds: []option.Outbound{{Type: "direct", Tag: "direct", Options: &option.DirectOutboundOptions{}}},
		},
	})
	if err != nil {
		t.Fatalf("create OpenVPN server failed: %v", err)
	}
	if err := ovServer.Start(); err != nil {
		t.Fatalf("start OpenVPN server failed: %v", err)
	}
	defer ovServer.Close()

	baseOVPN := Profile{
		ID:       "ovpn_e2e",
		Name:     "OpenVPN E2E",
		Protocol: ProtoOpenVPN,
		Server:   "127.0.0.1",
		Port:     ovPort,
		OpenVPN: &OpenVPNConfig{
			Mode:           "tls",
			Network:        "tcp",
			Servers:        []string{net.JoinHostPort("127.0.0.1", strconv.Itoa(ovPort))},
			CA:             caPEM,
			VerifyX509Name: "ovpn-loopback.windscribe.com",
			DataCiphers:    []string{"AES-256-GCM", "AES-128-GCM", "CHACHA20-POLY1305"},
			Username:       "ovuser",
			Password:       "ovpass",
		},
	}

	// 2a. Plain OpenVPN TCP: PingProfile must wait for async OpenVPN handshake (not fail with "endpoint is not ready yet")!
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	if rtt := PingProfile(ctx, baseOVPN, tunProbeURL); rtt <= 0 {
		t.Fatalf("PingProfile(OpenVPN TCP) failed: got rtt=%d (async OpenVPN handshake not awaited)", rtt)
	}

	// 2b. Start TLS Stealth wrapper listener forwarding decrypted TLS bytes -> OpenVPN TCP server.
	outerTLS, err := tls.X509KeyPair([]byte(srvCertPEM), []byte(srvKeyPEM))
	if err != nil {
		t.Fatal(err)
	}
	stunnelLn, err := tls.Listen("tcp", "127.0.0.1:0", &tls.Config{Certificates: []tls.Certificate{outerTLS}})
	if err != nil {
		t.Fatal(err)
	}
	defer stunnelLn.Close()
	go func() {
		for {
			c, aerr := stunnelLn.Accept()
			if aerr != nil {
				return
			}
			go func(src net.Conn) {
				defer src.Close()
				dst, derr := net.Dial("tcp", net.JoinHostPort("127.0.0.1", strconv.Itoa(ovPort)))
				if derr != nil {
					return
				}
				defer dst.Close()
				go io.Copy(dst, src)
				_, _ = io.Copy(src, dst)
			}(c)
		}
	}()
	stunnelPort := stunnelLn.Addr().(*net.TCPAddr).Port
	stealthProf := baseOVPN
	stealthProf.ID = "ovpn_stealth_e2e"
	stealthProf.Port = stunnelPort
	stealthCfg := *baseOVPN.OpenVPN
	stealthCfg.Servers = []string{net.JoinHostPort("127.0.0.1", strconv.Itoa(stunnelPort))}
	stealthCfg.Transport = "stunnel"
	stealthProf.OpenVPN = &stealthCfg
	if rtt := PingProfile(ctx, stealthProf, tunProbeURL); rtt <= 0 {
		t.Fatalf("PingProfile(OpenVPN Stealth) failed: got rtt=%d", rtt)
	}

	// 2c. Start WStunnel WSS server wrapping WebSocket Binary frames -> OpenVPN TCP server.
	var gotWSPath string
	wsHTTP := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotWSPath = r.URL.Path
		conn, brw, _, uerr := ws.UpgradeHTTP(r, w)
		if uerr != nil {
			t.Logf("ws.UpgradeHTTP err: %v", uerr)
			return
		}
		var underlying net.Conn = conn
		if brw != nil && brw.Reader.Buffered() > 0 {
			b := buf.NewSize(brw.Reader.Buffered())
			_, _ = b.ReadFullFrom(brw.Reader, b.FreeLen())
			underlying = bufio.NewCachedConn(conn, b)
		}
		wsConn := v2raywebsocket.NewConn(underlying, nil, ws.StateServerSide)
		defer wsConn.Close()
		dst, derr := net.Dial("tcp", net.JoinHostPort("127.0.0.1", strconv.Itoa(ovPort)))
		if derr != nil {
			return
		}
		defer dst.Close()
		go io.Copy(dst, wsConn)
		_, _ = io.Copy(wsConn, dst)
	}))
	wsHTTP.TLS = &tls.Config{Certificates: []tls.Certificate{outerTLS}}
	wsHTTP.StartTLS()
	defer wsHTTP.Close()

	wsAddr := strings.TrimPrefix(wsHTTP.URL, "https://")
	wsHost, wsPortStr, _ := net.SplitHostPort(wsAddr)
	wsPort, _ := strconv.Atoi(wsPortStr)
	wsProf := baseOVPN
	wsProf.ID = "ovpn_wstunnel_e2e"
	wsProf.Server = wsHost
	wsProf.Port = wsPort
	wsCfg := *baseOVPN.OpenVPN
	wsCfg.Servers = []string{wsAddr}
	wsCfg.Transport = "wstunnel"
	wsCfg.TransportHost = "ovpn-loopback.windscribe.com"
	wsCfg.TransportPath = "/tcp/127.0.0.1/1194"
	wsProf.OpenVPN = &wsCfg
	if rtt := PingProfile(ctx, wsProf, tunProbeURL); rtt <= 0 {
		if eng, eerr := StartEngine(ctx, wsProf, EngineOptions{DisableMASQUEEnroll: true}); eerr != nil {
			t.Fatalf("PingProfile(OpenVPN WStunnel) failed: got rtt=%d startErr=%v", rtt, eerr)
		} else {
			werr := eng.WaitReady(ctx)
			_, derr := eng.OpenTunnelContext(ctx, strings.TrimPrefix(tunProbeURL, "http://"))
			_ = eng.Close()
			t.Fatalf("PingProfile(OpenVPN WStunnel) failed: got rtt=%d waitErr=%v dialErr=%v", rtt, werr, derr)
		}
	}
	if gotWSPath != "/tcp/127.0.0.1/1194" {
		t.Fatalf("WStunnel path = %q, want /tcp/127.0.0.1/1194", gotWSPath)
	}
}
