package windscribe

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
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
						"groups": []map[string]any{
							{
								"city":        "Frankfurt",
								"pro":         0,
								"wg_pubkey":   "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
								"wg_endpoint": "fra-wg.whiskergalaxy.com",
								"ovpn_x509":   "fra.windscribe.com",
								"nodes": []map[string]any{
									{"hostname": "de-fra.windscribe.com", "ip": "198.51.100.9", "ip2": "198.51.100.10"},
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

	// Protocol switching (IKEv2-500, WireGuard-443, OpenVPN UDP/TCP)
	ikeProfs := BuildProfilesForProtocol(freeAcc, ProtocolIKEv2, 500)
	if len(ikeProfs) != 1 || ikeProfs[0].Protocol != profiles.ProtoIKEv2 || ikeProfs[0].Port != 500 || ikeProfs[0].Server != "fra.windscribe.com" {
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
			w.WriteHeader(http.StatusOK)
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
