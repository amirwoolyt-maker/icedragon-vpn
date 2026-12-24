package windscribe

import (
	"archive/zip"
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/profiles"
)

func TestLoginServerListAndMultiAccountSwitch(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.Method == http.MethodPost && r.URL.Path == "/AuthToken/login":
			_ = r.ParseForm()
			if r.FormValue("username") == "capuser" {
				_ = json.NewEncoder(w).Encode(map[string]any{
					"data": map[string]any{
						"token": "tok-cap-1",
						"captcha": map[string]any{
							"background": "iVBORw0KGgo=",
							"slider":     "iVBORw0KGgo=",
							"top":        42,
							"type":       "image",
						},
					},
				})
				return
			}
			_ = json.NewEncoder(w).Encode(map[string]any{
				"data": map[string]any{"token": "tok-clean-1"},
			})

		case r.Method == http.MethodPost && r.URL.Path == "/Session":
			_ = r.ParseForm()
			if r.FormValue("session_type_id") != "3" {
				t.Fatalf("expected desktop session_type_id=3, got %q", r.FormValue("session_type_id"))
			}
			if r.FormValue("username") == "capuser" && r.FormValue("captcha_solution") != "125" {
				t.Fatalf("expected human captcha solution forwarded to /Session, got %q", r.FormValue("captcha_solution"))
			}
			if r.FormValue("username") == "user2fa" && r.FormValue("2fa_code") == "" {
				_ = json.NewEncoder(w).Encode(map[string]any{
					"errorCode":    1340,
					"errorMessage": "2FA code required",
				})
				return
			}
			isPrem := 0
			maxBytes := int64(10 * 1024 * 1024 * 1024)
			if r.FormValue("username") == "prouser" {
				isPrem = 1
				maxBytes = -1
			}
			_ = json.NewEncoder(w).Encode(map[string]any{
				"data": map[string]any{
					"session_auth_hash": "hash-" + r.FormValue("username"),
					"username":          r.FormValue("username"),
					"is_premium":        isPrem,
					"status":            1,
					"traffic_used":      int64(2 * 1024 * 1024 * 1024),
					"traffic_max":       maxBytes,
					"last_reset":        "2026-12-01",
					"loc_hash":          "loc-h1",
				},
			})

		case r.Method == http.MethodGet && r.URL.Path == "/Session":
			tok := r.URL.Query().Get("session_auth_hash")
			if tok == "" {
				tok = strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
			}
			isPrem := 0
			maxBytes := int64(10 * 1024 * 1024 * 1024)
			uname := "freeuser"
			switch tok {
			case "hash-prouser":
				isPrem = 1
				maxBytes = -1
				uname = "prouser"
			case "hash-capuser":
				uname = "capuser"
			case "direct-hash-1":
				uname = "sessuser"
			}
			_ = json.NewEncoder(w).Encode(map[string]any{
				"data": map[string]any{
					"session_auth_hash": tok,
					"username":          uname,
					"is_premium":        isPrem,
					"status":            1,
					"traffic_used":      int64(3 * 1024 * 1024 * 1024),
					"traffic_max":       maxBytes,
					"loc_hash":          "loc-h1",
				},
			})

		case r.Method == http.MethodPost && r.URL.Path == "/WgConfigs/init":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"data": map[string]any{
					"config": map[string]any{
						"PresharedKey": "pSK+TestKey123456789012345678901234567890=",
						"AllowedIPs":   "0.0.0.0/0, ::/0",
						"HashedCIDR":   []string{"100.64.0.0/10"},
					},
				},
			})

		case r.Method == http.MethodGet && r.URL.Path == "/ServerCredentials":
			user := base64.StdEncoding.EncodeToString([]byte("ike_u"))
			pass := base64.StdEncoding.EncodeToString([]byte("ike_p"))
			_ = json.NewEncoder(w).Encode(map[string]any{
				"data": map[string]any{"username": user, "password": pass},
			})

		case r.Method == http.MethodGet && r.URL.Path == "/ServerConfigs":
			_, _ = w.Write([]byte("cipher AES-256-CBC\nauth SHA512\n<ca>\nCERTDATA\n</ca>\n"))

		case r.Method == http.MethodGet && strings.HasPrefix(r.URL.Path, "/serverlist/mob-v2/"):
			status1 := 1
			statusOff := 2
			_ = json.NewEncoder(w).Encode(map[string]any{
				"data": []map[string]any{
					{
						"name":         "Germany",
						"country_code": "DE",
						"status":       status1,
						"premium_only": 0,
						"dns_hostname": "de-001.windscribe.com",
						"groups": []map[string]any{
							{
								"city":        "Frankfurt",
								"pro":         0,
								"wg_pubkey":   "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
								"wg_endpoint": "fra-wg.whiskergalaxy.com",
								"ovpn_x509":   "fra.windscribe.com",
								"nodes": []map[string]any{
									{"hostname": "fra-12.windscribe.com", "ip": "198.51.100.9", "ip2": "198.51.100.10"},
								},
							},
						},
					},
					{
						"name":         "OfflinePlace",
						"country_code": "XX",
						"status":       statusOff,
						"premium_only": 0,
						"groups": []map[string]any{
							{
								"city":      "Offline",
								"pro":       0,
								"wg_pubkey": "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
								"nodes": []map[string]any{
									{"hostname": "off.windscribe.com", "ip2": "198.51.100.99"},
								},
							},
						},
					},
					{
						"name":         "Japan",
						"country_code": "JP",
						"status":       status1,
						"premium_only": 1,
						"groups": []map[string]any{
							{
								"city":      "Tokyo",
								"pro":       1,
								"wg_pubkey": "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
								"ovpn_x509": "tyo.windscribe.com",
								"nodes": []map[string]any{
									{"hostname": "jp-tyo.windscribe.com", "ip": "198.51.100.21", "ip2": "198.51.100.20"},
								},
							},
						},
					},
				},
			})
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()

	cl := &Client{APIBase: srv.URL, AssetsBase: srv.URL, HTTP: srv.Client()}

	if _, err := cl.Login(context.Background(), "user2fa", "pass", "", "2FA"); !errors.Is(err, ErrTwoFactorRequired) {
		t.Fatalf("expected ErrTwoFactorRequired, got %v", err)
	}

	// Captcha challenge must surface transparently instead of bypassing/auto-solving.
	if _, err := cl.Login(context.Background(), "capuser", "pass", "", "Cap"); !errors.Is(err, ErrCaptchaRequired) {
		t.Fatalf("expected ErrCaptchaRequired, got %v", err)
	}
	capAcc, err := cl.LoginWithOptions(context.Background(), LoginInput{
		Username:        "capuser",
		Password:        "pass",
		Label:           "Cap Solved",
		CaptchaToken:    "tok-cap-1",
		CaptchaSolution: "125",
		CaptchaTrailX:   []float64{10, 60, 125},
		CaptchaTrailY:   []float64{5, 7, 5},
	})
	if err != nil || capAcc.Username != "capuser" {
		t.Fatalf("captcha user login failed: err=%v acc=%+v", err, capAcc)
	}

	// Direct session_auth_hash login
	sessAcc, err := cl.LoginWithOptions(context.Background(), LoginInput{
		SessionAuthHash: "direct-hash-1",
		Label:           "Session Hash",
	})
	if err != nil || sessAcc.Username != "sessuser" {
		t.Fatalf("session hash login failed: err=%v acc=%+v", err, sessAcc)
	}

	freeAcc, err := cl.Login(context.Background(), "freeuser", "pass", "", "Free A")
	if err != nil {
		t.Fatalf("free login failed: %v", err)
	}
	if freeAcc.IsPremium || len(freeAcc.Nodes) != 1 || freeAcc.Nodes[0].Country != "DE" {
		t.Fatalf("expected 1 online free DE node, got isPrem=%v nodes=%+v", freeAcc.IsPremium, freeAcc.Nodes)
	}
	if len(freeAcc.WGAllowedIPs) == 0 || !strings.HasPrefix(freeAcc.WGAllowedIPs[0], "100.") {
		t.Fatalf("expected derived HashedCIDR address under 100.64.0.0/10, got %+v", freeAcc.WGAllowedIPs)
	}
	if freeAcc.IKEv2Username != "ike_u" || freeAcc.IKEv2Password != "ike_p" {
		t.Fatalf("expected decoded IKEv2 creds, got user=%q pass=%q", freeAcc.IKEv2Username, freeAcc.IKEv2Password)
	}

	// Protocol switching (IKEv2-500 must use per-node host identity, never generic region loc.dns_hostname or raw ovpn_x509)
	ikeProfs := BuildProfilesForProtocol(freeAcc, ProtocolIKEv2, 500)
	if len(ikeProfs) != 1 || ikeProfs[0].Protocol != profiles.ProtoIKEv2 || ikeProfs[0].Port != 500 || ikeProfs[0].Server != "fra-12-ike.windscribe.com" {
		t.Fatalf("unexpected IKEv2 profiles: %+v", ikeProfs)
	}
	ovProfs := BuildProfilesForProtocol(freeAcc, ProtocolOpenVPNTCP, 443)
	if len(ovProfs) != 1 || ovProfs[0].Protocol != profiles.ProtoOpenVPN || ovProfs[0].OpenVPN == nil || ovProfs[0].OpenVPN.Network != "tcp" {
		t.Fatalf("unexpected OpenVPN TCP profiles: %+v", ovProfs)
	}

	proAcc, err := cl.Login(context.Background(), "prouser", "pass", "", "Pro B")
	if err != nil {
		t.Fatalf("pro login failed: %v", err)
	}
	if !proAcc.IsPremium || len(proAcc.Nodes) != 2 {
		t.Fatalf("expected Pro account with 2 online nodes, got isPrem=%v nodes=%+v", proAcc.IsPremium, proAcc.Nodes)
	}

	existing := []profiles.Profile{{ID: "custom_vless", Name: "Custom VLESS", Source: "manual"}}
	mergedFree := MergeActiveAccountProfiles(existing, &freeAcc)
	if len(mergedFree) != 2 {
		t.Fatalf("expected custom + 1 free node, got %d", len(mergedFree))
	}
	mergedPro := MergeActiveAccountProfiles(mergedFree, &proAcc)
	if len(mergedPro) != 3 {
		t.Fatalf("expected 1-click switch to replace free node with 2 pro nodes + keep custom, got %d", len(mergedPro))
	}
}

func TestImportManualWindscribeWireGuardAndRejectV2Ray(t *testing.T) {
	if _, err := ImportManualAccount("Bad", "u", "vless://11111111-1111-1111-1111-111111111111@1.1.1.1:443#test", false); err == nil {
		t.Fatal("expected V2Ray link to be rejected inside Windscribe importer")
	}
	wgConf := `[Interface]
PrivateKey = YWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWE=
Address = 100.64.9.9/32
DNS = 10.255.255.1

[Peer]
PublicKey = YmJiYmJiYmJiYmJiYmJiYmJiYmJiYmJiYmJiYmJiYmI=
Endpoint = 198.51.100.42:443
AllowedIPs = 0.0.0.0/0`

	acc, err := ImportManualAccount("My Windscribe", "ali_ws", wgConf, false)
	if err != nil {
		t.Fatalf("ImportManualAccount failed: %v", err)
	}
	profs := BuildProfiles(acc)
	if len(profs) != 1 || profs[0].Source != ProfileSourceTag || profs[0].WireGuard == nil {
		t.Fatalf("unexpected Windscribe manual profiles: %+v", profs)
	}
}

func TestWindscribeVersionAndSessionHashSanitization(t *testing.T) {
	if got := sanitizeSessionHash(` ws_session_auth_hash="abc:def123"; Path=/ `); got != "abc:def123" {
		t.Fatalf("sanitizeSessionHash = %q, want abc:def123", got)
	}
	if got := sanitizeSessionHash(`session_auth_hash=xyz987`); got != "xyz987" {
		t.Fatalf("sanitizeSessionHash = %q, want xyz987", got)
	}

	var gotAppVersion, gotUA, gotServerConfigHash string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/Session":
			gotAppVersion = r.URL.Query().Get("app_version")
			gotUA = r.Header.Get("User-Agent")
			_ = json.NewEncoder(w).Encode(map[string]any{
				"data": map[string]any{
					"session_auth_hash": "clean:hash123",
					"username":          "tester",
					"is_premium":        0,
					"status":            1,
				},
			})
		case "/ServerConfigs":
			gotServerConfigHash = r.URL.Query().Get("session_auth_hash")
			_, _ = w.Write([]byte("cipher AES-256-CBC\ndata-ciphers-fallback AES-128-CBC\nauth SHA512\n<ca>\nCERTDATA\n</ca>\n"))
		case "/serverlist/mob-v2/0/default":
			_, _ = w.Write([]byte(`{"data":[{"name":"Germany","country_code":"DE","status":1,"groups":[{"city":"Frankfurt","status":1,"wg_pubkey":"bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=","nodes":[{"hostname":"fra-01.windscribe.com","ip":"198.51.100.1","ip2":"198.51.100.2"}]}]}]}`))
		case "/WgConfigs/init":
			_ = json.NewEncoder(w).Encode(map[string]any{"data": map[string]any{"config": map[string]any{"PresharedKey": "psk", "Address": "100.64.0.5/32"}}})
		case "/ServerCredentials":
			_ = json.NewEncoder(w).Encode(map[string]any{"data": map[string]any{"username": "u", "password": "p"}})
		default:
			_ = json.NewEncoder(w).Encode(map[string]any{"data": map[string]any{}})
		}
	}))
	defer srv.Close()

	cl := &Client{
		APIBase:    srv.URL,
		AssetsBase: srv.URL,
		HTTP:       srv.Client(),
	}
	acc, err := cl.LoginWithOptions(context.Background(), LoginInput{
		SessionAuthHash: `ws_session_auth_hash="clean:hash123"; HttpOnly`,
	})
	if err != nil {
		t.Fatalf("LoginWithOptions(session): %v", err)
	}
	if acc.SessionAuthHash != "clean:hash123" {
		t.Fatalf("SessionAuthHash = %q, want clean:hash123", acc.SessionAuthHash)
	}
	if gotAppVersion != clientAppVersion || !strings.Contains(gotUA, clientAppVersion) {
		t.Fatalf("expected app_version/UA %s, got app_version=%q ua=%q", clientAppVersion, gotAppVersion, gotUA)
	}
	if gotServerConfigHash != "clean:hash123" {
		t.Fatalf("ServerConfigs session_auth_hash = %q, want clean:hash123", gotServerConfigHash)
	}
}

func TestIKEv2HostnameFallbackFreeTierPortsAndProbe(t *testing.T) {
	// Legacy cached node without DNSHostname must derive -ike SAN from city node hostname,
	// never using raw ovpn_x509 (which caused x509 SAN mismatch on Android).
	legacy := ServerNode{
		Hostname: "osl-169.windscribe.com",
		OVPNX509: "osl-169.windscribe.com",
		IP:       "198.51.100.5",
		Country:  "NO",
		Location: "Norway",
		City:     "Oslo",
	}
	if got := ikeRemoteHostname(legacy); got != "osl-169-ike.windscribe.com" {
		t.Fatalf("ikeRemoteHostname(legacy) = %q, want osl-169-ike.windscribe.com", got)
	}
	withRegionDNS := legacy
	withRegionDNS.DNSHostname = "no.windscribe.com" // legacy cached loc.dns_hostname must NOT override node hostname
	if got := ikeRemoteHostname(withRegionDNS); got != "osl-169-ike.windscribe.com" {
		t.Fatalf("ikeRemoteHostname(withRegionDNS) = %q, want osl-169-ike.windscribe.com", got)
	}

	// BuildProfilesForProtocol must strictly exclude ProOnly cached nodes on Free accounts.
	freeAcc := Account{
		ID:            "acc1",
		Username:      "free",
		IsPremium:     false,
		IKEv2Username: "u",
		IKEv2Password: "p",
		Nodes: []ServerNode{
			withRegionDNS,
			{Hostname: "tyo-01.windscribe.com", DNSHostname: "jp-001.windscribe.com", IP: "198.51.100.20", Country: "JP", Location: "Japan", ProOnly: true},
		},
	}
	profs := BuildProfilesForProtocol(freeAcc, ProtocolIKEv2, 9999)
	if len(profs) != 1 || profs[0].CountryCode != "NO" || profs[0].Port != 500 || profs[0].Server != "osl-169-ike.windscribe.com" {
		t.Fatalf("expected only unlocked NO node normalized to IKEv2:500, got %+v", profs)
	}

	// Official port normalization checks.
	if got := NormalizePortForProtocol(ProtocolIKEv2, 443); got != 500 {
		t.Fatalf("ikev2 port 443 should normalize to 500, got %d", got)
	}
	if got := NormalizePortForProtocol(ProtocolIKEv2, 4500); got != 500 {
		t.Fatalf("ikev2 port 4500 should normalize to 500, got %d", got)
	}
	if got := NormalizePortForProtocol(ProtocolWireGuard, 65142); got != 65142 {
		t.Fatalf("wireguard port 65142 should be valid, got %d", got)
	}
	if got := NormalizePortForProtocol(ProtocolOpenVPNUDP, 54783); got != 54783 {
		t.Fatalf("openvpn_udp port 54783 should be valid, got %d", got)
	}
	if got := NormalizePortForProtocol(ProtocolOpenVPNTCP, 8080); got != 8080 {
		t.Fatalf("openvpn_tcp port 8080 should be valid, got %d", got)
	}
	if got := NormalizePortForProtocol(ProtocolOpenVPNTCP, 53); got != 443 {
		t.Fatalf("openvpn_tcp port 53 should normalize to 443, got %d", got)
	}

	// FlexBool parsing in FetchLocations (string "1", bool true, group status != 1, force_disconnect).
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"data":[
			{"name":"FreeOk","country_code":"NO","status":1,"premium_only":0,"dns_hostname":"no-016.windscribe.com","groups":[
				{"city":"Oslo","status":1,"pro":0,"nodes":[{"hostname":"osl-169.windscribe.com","ip":"198.51.100.1"}]},
				{"city":"DownCity","status":2,"pro":0,"nodes":[{"hostname":"osl-170.windscribe.com","ip":"198.51.100.2"}]},
				{"city":"ProCity","status":1,"pro":true,"nodes":[{"hostname":"osl-171.windscribe.com","ip":"198.51.100.3"}]},
				{"city":"ForceDisc","status":1,"pro":0,"nodes":[{"hostname":"osl-172.windscribe.com","ip":"198.51.100.4","force_disconnect":"1"}]}
			]},
			{"name":"ProStr","country_code":"CH","status":1,"premium_only":"1","groups":[
				{"city":"Zurich","status":1,"pro":0,"nodes":[{"hostname":"zrh-01.windscribe.com","ip":"198.51.100.5"}]}
			]}
		]}`))
	}))
	defer srv.Close()
	cl := &Client{AssetsBase: srv.URL, HTTP: srv.Client()}
	nodes, err := cl.FetchLocations(context.Background(), "h", false)
	if err != nil {
		t.Fatalf("FetchLocations failed: %v", err)
	}
	if len(nodes) != 1 || nodes[0].City != "Oslo" || nodes[0].DNSHostname != "" {
		t.Fatalf("expected only unlocked healthy Oslo node without region-level DNSHostname, got %+v", nodes)
	}

	// ProbeProtocols ranks fastest reachable (protocol, port) first.
	report := ProbeProtocols(context.Background(), freeAcc, withRegionDNS, func(_ context.Context, p profiles.Profile) int {
		if p.Protocol == profiles.ProtoIKEv2 && p.Port == 500 {
			return 42
		}
		if p.Protocol == profiles.ProtoOpenVPN && p.OpenVPN != nil && p.OpenVPN.Network == "tcp" && p.Port == 443 {
			return 115
		}
		return -1
	})
	if report.BestProtocol != ProtocolIKEv2 || report.BestPort != 500 || report.BestMs != 42 {
		t.Fatalf("unexpected probe report best: %+v", report)
	}
}

func TestExtractOVPNTemplateFormats(t *testing.T) {
	sampleOVPN := "cipher AES-256-GCM\nauth SHA512\n<ca>\n-----BEGIN CERTIFICATE-----\nFAKE\n-----END CERTIFICATE-----\n</ca>\n"

	// 1. Raw template without remote/dev/proto
	rawSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(sampleOVPN))
	}))
	defer rawSrv.Close()
	acc := Account{SessionAuthHash: "h"}
	if err := (&Client{APIBase: rawSrv.URL, HTTP: rawSrv.Client()}).fetchOVPNTemplate(context.Background(), &acc); err != nil {
		t.Fatalf("raw template failed: %v", err)
	}
	if !strings.Contains(acc.OVPNCA, "FAKE") {
		t.Fatalf("expected CA extracted from raw template, got %q", acc.OVPNCA)
	}

	// 2. JSON envelope with base64-encoded config
	b64 := base64.StdEncoding.EncodeToString([]byte(sampleOVPN))
	jsonText, err := extractOVPNTemplateText([]byte(`{"data":{"config":"` + b64 + `"}}`))
	if err != nil || !strings.Contains(jsonText, "<ca>") {
		t.Fatalf("JSON base64 unwrap failed: err=%v text=%q", err, jsonText)
	}

	// 3. JSON API error must surface clearly (not "no recognized proxy/VPN configuration found")
	if _, err := extractOVPNTemplateText([]byte(`{"errorCode":700,"errorMessage":"Invalid session"}`)); err == nil || !strings.Contains(err.Error(), "Invalid session") {
		t.Fatalf("expected clear JSON API error, got %v", err)
	}

	// 4. ZIP archive containing an .ovpn template
	var zb bytes.Buffer
	zw := zip.NewWriter(&zb)
	fw, err := zw.Create("windscribe.ovpn")
	if err != nil {
		t.Fatal(err)
	}
	_, _ = fw.Write([]byte(sampleOVPN))
	_ = zw.Close()
	zipText, err := extractOVPNTemplateText(zb.Bytes())
	if err != nil || !strings.Contains(zipText, "<ca>") {
		t.Fatalf("ZIP unwrap failed: err=%v text=%q", err, zipText)
	}
}

func TestRefreshAccountPropagatesErrorsAndGuardsBrokenProfiles(t *testing.T) {
	// 1. Invalid /Session JSON must return an error instead of being swallowed.
	badJSONSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"data":"not-an-object"}`))
	}))
	defer badJSONSrv.Close()
	acc := Account{SessionAuthHash: "h1"}
	if err := (&Client{APIBase: badJSONSrv.URL, AssetsBase: badJSONSrv.URL, HTTP: badJSONSrv.Client()}).RefreshAccount(context.Background(), &acc); err == nil {
		t.Fatal("expected RefreshAccount to fail on invalid /Session JSON")
	}

	// 2. Empty serverlist with no error must return an error when account has no nodes.
	emptyLocSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.URL.Path == "/Session":
			_, _ = w.Write([]byte(`{"data":{"session_auth_hash":"h2","username":"u","status":1,"loc_hash":"lh"}}`))
		case strings.HasPrefix(r.URL.Path, "/serverlist/"):
			_, _ = w.Write([]byte(`{"data":[]}`))
		case r.URL.Path == "/WgConfigs/init":
			_, _ = w.Write([]byte(`{"data":{"config":{"Address":"100.64.1.2/32"}}}`))
		case r.URL.Path == "/ServerCredentials":
			_, _ = w.Write([]byte(`{"data":{"username":"u","password":"p"}}`))
		case r.URL.Path == "/ServerConfigs":
			_, _ = w.Write([]byte("<ca>\nCERT\n</ca>\n"))
		}
	}))
	defer emptyLocSrv.Close()
	accEmpty := Account{SessionAuthHash: "h2"}
	if err := (&Client{APIBase: emptyLocSrv.URL, AssetsBase: emptyLocSrv.URL, HTTP: emptyLocSrv.Client()}).RefreshAccount(context.Background(), &accEmpty); err == nil {
		t.Fatal("expected RefreshAccount to fail when serverlist returns zero unlocked nodes")
	}

	// 3. BuildProfilesForProtocol must never emit credential-less IKEv2/OpenVPN or fallback-IP WireGuard profiles.
	node := ServerNode{
		Hostname:    "fra-12.windscribe.com",
		DNSHostname: "de-001.windscribe.com",
		OVPNX509:    "fra.windscribe.com",
		IP:          "198.51.100.1",
		IP2:         "198.51.100.2",
		WGPubKey:    "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
		Country:     "DE",
		Location:    "Germany",
		City:        "Frankfurt",
	}
	bare := Account{ID: "a1", WGPrivateKey: "priv", Nodes: []ServerNode{node}}
	if got := BuildProfilesForProtocol(bare, ProtocolIKEv2, 500); len(got) != 0 {
		t.Fatalf("expected empty IKEv2 profiles without creds, got %d", len(got))
	}
	if got := BuildProfilesForProtocol(bare, ProtocolOpenVPNTCP, 443); len(got) != 0 {
		t.Fatalf("expected empty OpenVPN TCP profiles without CA/password, got %d", len(got))
	}
	if got := BuildProfilesForProtocol(bare, ProtocolWireGuard, 443); len(got) != 0 {
		t.Fatalf("expected empty WireGuard profiles without WGAllowedIPs (no 100.64.0.2/32 fallback), got %d", len(got))
	}

	// 4. OpenVPN DataCiphersFallback & VerifyX509Name (node.OVPNX509) must be preserved.
	fullOVPN := Account{
		ID:                      "a2",
		OVPNCA:                  "CA-PEM",
		OVPNUsername:            "ou",
		OVPNPassword:            "op",
		OVPNDataCiphersFallback: "AES-128-CBC",
		Nodes:                   []ServerNode{node},
	}
	ovProfs := BuildProfilesForProtocol(fullOVPN, ProtocolOpenVPNTCP, 443)
	if len(ovProfs) != 1 || ovProfs[0].OpenVPN == nil {
		t.Fatalf("expected 1 OpenVPN TCP profile, got %+v", ovProfs)
	}
	if ovProfs[0].OpenVPN.DataCiphersFallback != "AES-128-CBC" || ovProfs[0].OpenVPN.VerifyX509Name != "fra.windscribe.com" {
		t.Fatalf("unexpected OpenVPN fallback/x509 fields: %+v", ovProfs[0].OpenVPN)
	}
}

func TestMiamiSnowIKEv2HostnameAndProxyFallback(t *testing.T) {
	// Real Windscribe /serverlist/mob-v2 structure for US East -> Miami Snow:
	// loc.dns_hostname is region-level ("us-east.windscribe.com"), grp.dns_hostname is null,
	// grp.ovpn_x509 is "mia-206.windscribe.com", and node.hostname is "us-east-188.whiskergalaxy.com".
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"data":[{
			"name":"US East",
			"country_code":"US",
			"status":1,
			"premium_only":0,
			"dns_hostname":"us-east.windscribe.com",
			"groups":[{
				"city":"Miami",
				"nick":"Snow",
				"pro":0,
				"wg_pubkey":"bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
				"wg_endpoint":"mia-206-wg.whiskergalaxy.com",
				"ovpn_x509":"mia-206.windscribe.com",
				"nodes":[{
					"ip":"23.82.138.110",
					"ip2":"23.108.49.33",
					"ip3":"23.108.49.34",
					"hostname":"us-east-188.whiskergalaxy.com"
				}]
			}]
		}]}`))
	}))
	defer srv.Close()

	cl := &Client{AssetsBase: srv.URL, HTTP: srv.Client()}
	nodes, err := cl.FetchLocations(context.Background(), "default", false)
	if err != nil {
		t.Fatalf("FetchLocations(Miami Snow): %v", err)
	}
	if len(nodes) != 1 {
		t.Fatalf("expected 1 node, got %+v", nodes)
	}
	if nodes[0].Hostname != "us-east-188.whiskergalaxy.com" || nodes[0].DNSHostname != "" {
		t.Fatalf("expected per-node hostname without region DNSHostname, got %+v", nodes[0])
	}

	acc := Account{
		ID:            "ws_miami",
		Username:      "u",
		IKEv2Username: "ike_u",
		IKEv2Password: "ike_p",
		Nodes:         nodes,
	}
	profs := BuildProfilesForProtocol(acc, ProtocolIKEv2, 500)
	if len(profs) != 1 || profs[0].IKEv2 == nil {
		t.Fatalf("expected 1 IKEv2 profile, got %+v", profs)
	}
	p := profs[0]
	if p.Name != "Miami Snow" || p.Port != 500 {
		t.Fatalf("expected UI name Miami Snow and port 500 preserved, got name=%q port=%d", p.Name, p.Port)
	}
	if p.Server != "us-east-188.whiskergalaxy.com" || p.IKEv2.RemoteHost != "us-east-188.whiskergalaxy.com" || p.IKEv2.RemoteIP != "23.82.138.110" {
		t.Fatalf("unexpected Miami Snow IKEv2 identity: Server=%q RemoteHost=%q RemoteIP=%q", p.Server, p.IKEv2.RemoteHost, p.IKEv2.RemoteIP)
	}

	// Legacy cached node already carrying stale region loc.dns_hostname must ALSO resolve to node.Hostname.
	cachedLegacy := nodes[0]
	cachedLegacy.DNSHostname = "us-east.windscribe.com"
	if got := ikeRemoteHostname(cachedLegacy); got != "us-east-188.whiskergalaxy.com" {
		t.Fatalf("expected cached stale region DNSHostname ignored in favor of node.Hostname, got %q", got)
	}

	// Node with only ovpn_x509 fallback must derive -ike SAN cleanly.
	x509Only := ServerNode{OVPNX509: "mia-206.windscribe.com"}
	if got := ikeRemoteHostname(x509Only); got != "mia-206-ike.windscribe.com" {
		t.Fatalf("expected mia-206-ike.windscribe.com from ovpn_x509 fallback, got %q", got)
	}

	// Proxy-backed client must fall back directly when local SOCKS5 proxy is unreachable.
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	deadProxyAddr := ln.Addr().String()
	_ = ln.Close()

	directTarget := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"data":{"username":"fallback-ok"}}`))
	}))
	defer directTarget.Close()

	proxyCl := NewClientWithProxyAuth(deadProxyAddr, "u", "p")
	proxyCl.APIBase = directTarget.URL
	resp, err := proxyCl.HTTP.Get(directTarget.URL)
	if err != nil {
		t.Fatalf("expected NewClientWithProxyAuth to fall back direct when proxy is dead, got err=%v", err)
	}
	_ = resp.Body.Close()
}

func TestWindscribeStealthWStunnelAndPortMap(t *testing.T) {
	if NormalizeProtocol("stunnel") != ProtocolStealth || NormalizeProtocol("stealth") != ProtocolStealth {
		t.Fatal("expected stunnel/stealth to normalize to stealth")
	}
	if NormalizeProtocol("ws") != ProtocolWStunnel || NormalizeProtocol("wstunnel") != ProtocolWStunnel {
		t.Fatal("expected ws/wstunnel to normalize to wstunnel")
	}
	for _, p := range []int{21, 22, 143, 3306, 443, 587, 80, 123, 8080, 54783} {
		if NormalizePortForProtocol(ProtocolOpenVPNTCP, p) != p {
			t.Fatalf("expected openvpn_tcp port %d to be valid", p)
		}
		if NormalizePortForProtocol(ProtocolStealth, p) != p {
			t.Fatalf("expected stealth port %d to be valid", p)
		}
	}
	if NormalizePortForProtocol(ProtocolStealth, 8443) != 8443 {
		t.Fatal("expected stealth port 8443 to be valid")
	}
	if NormalizePortForProtocol(ProtocolWStunnel, 443) != 443 || NormalizePortForProtocol(ProtocolWStunnel, 80) != 443 {
		t.Fatal("expected wstunnel to normalize strictly to official port 443")
	}

	node := ServerNode{
		Hostname: "us-east-188.whiskergalaxy.com",
		OVPNX509: "mia-206.windscribe.com",
		IP:       "23.82.138.110",
		IP2:      "23.108.49.33",
		IP3:      "23.108.49.34",
		WGPubKey: "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
		Country:  "US",
		Location: "US East",
		City:     "Miami",
		Nick:     "Snow",
	}
	acc := Account{
		ID:           "ws_ports",
		Username:     "u",
		WGPrivateKey: "priv",
		WGAllowedIPs: []string{"100.64.0.2/32"},
		OVPNCA:       "CA-PEM",
		OVPNUsername: "ou",
		OVPNPassword: "op",
		Nodes:        []ServerNode{node},
	}

	udp := BuildProfilesForProtocol(acc, ProtocolOpenVPNUDP, 54783)
	if len(udp) != 1 || udp[0].Server != node.IP2 || udp[0].OpenVPN == nil || udp[0].OpenVPN.Network != "udp" {
		t.Fatalf("expected OpenVPN UDP to target ip2 (%s), got %+v", node.IP2, udp)
	}
	tcp := BuildProfilesForProtocol(acc, ProtocolOpenVPNTCP, 3306)
	if len(tcp) != 1 || tcp[0].Server != node.IP2 || tcp[0].Port != 3306 || tcp[0].OpenVPN.Network != "tcp" {
		t.Fatalf("expected OpenVPN TCP:3306 to target ip2, got %+v", tcp)
	}
	wg := BuildProfilesForProtocol(acc, ProtocolWireGuard, 65142)
	if len(wg) != 1 || wg[0].Server != node.IP3 {
		t.Fatalf("expected WireGuard to prefer ip3 (%s), got %+v", node.IP3, wg)
	}
	stealth := BuildProfilesForProtocol(acc, ProtocolStealth, 8443)
	if len(stealth) != 1 || stealth[0].Server != node.IP3 || stealth[0].Port != 8443 ||
		stealth[0].OpenVPN == nil || stealth[0].OpenVPN.Transport != "stunnel" || stealth[0].OpenVPN.Network != "tcp" {
		t.Fatalf("unexpected Stealth profile: %+v", stealth)
	}
	ws := BuildProfilesForProtocol(acc, ProtocolWStunnel, 443)
	if len(ws) != 1 || ws[0].Server != node.Hostname || ws[0].Port != 443 ||
		ws[0].OpenVPN == nil || ws[0].OpenVPN.Transport != "wstunnel" ||
		ws[0].OpenVPN.TransportPath != "/tcp/127.0.0.1/1194" || ws[0].OpenVPN.TransportHost != node.Hostname {
		t.Fatalf("unexpected WStunnel profile: %+v", ws)
	}

	report := ProbeProtocols(context.Background(), acc, node, func(_ context.Context, p profiles.Profile) int {
		if p.OpenVPN != nil && p.OpenVPN.Transport == "wstunnel" && p.Port == 443 {
			return 55
		}
		if p.OpenVPN != nil && p.OpenVPN.Transport == "stunnel" && p.Port == 8443 {
			return 80
		}
		return -1
	})
	if report.BestProtocol != ProtocolWStunnel || report.BestPort != 443 || report.BestMs != 55 {
		t.Fatalf("expected ProbeProtocols to rank wstunnel:443 first, got %+v", report)
	}
}
