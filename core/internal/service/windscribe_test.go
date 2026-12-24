package service

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/config"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/profiles"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/windscribe"
)

func TestWindscribeDashboardUnlimitedMultiAccountEndpoints(t *testing.T) {
	wsMock := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.URL.Path == "/AuthToken/login" && r.Method == http.MethodPost:
			_ = json.NewEncoder(w).Encode(map[string]any{
				"data": map[string]any{
					"token": "auth-tok-123",
				},
			})
		case r.URL.Path == "/Session" && r.Method == http.MethodPost:
			_ = r.ParseForm()
			u := r.FormValue("username")
			isPrem := 0
			maxB := int64(10 * 1024 * 1024 * 1024)
			if u == "vip_acc" {
				isPrem = 1
				maxB = -1
			}
			_ = json.NewEncoder(w).Encode(map[string]any{
				"data": map[string]any{
					"session_auth_hash": "tok-" + u,
					"username":          u,
					"is_premium":        isPrem,
					"status":            1,
					"traffic_used":      int64(1024 * 1024 * 1024),
					"traffic_max":       maxB,
					"loc_hash":          "h1",
				},
			})
		case r.URL.Path == "/Session" && r.Method == http.MethodGet:
			tok := r.Header.Get("Authorization") + "|" + r.URL.Query().Get("session_auth_hash")
			isPrem := 0
			uname := "free_acc"
			maxB := int64(10 * 1024 * 1024 * 1024)
			if strings.Contains(tok, "tok-vip_acc") {
				isPrem = 1
				uname = "vip_acc"
				maxB = -1
			}
			_ = json.NewEncoder(w).Encode(map[string]any{
				"data": map[string]any{
					"username":    uname,
					"is_premium":  isPrem,
					"status":      1,
					"traffic_max": maxB,
					"loc_hash":    "h1",
				},
			})
		case r.URL.Path == "/WgConfigs/init":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"data": map[string]any{
					"config": map[string]any{
						"PresharedKey": "pSK+TestKey123456789012345678901234567890=",
						"Address":      "100.65.10.2/32",
					},
				},
			})
		case r.URL.Path == "/WgConfigs/connect":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"data": map[string]any{"success": 1},
			})
		case r.URL.Path == "/ServerCredentials":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"data": map[string]any{
					"username": "cred-user",
					"password": "cred-pass",
				},
			})
		case r.URL.Path == "/ServerConfigs":
			_, _ = w.Write([]byte("client\ndev tun\nproto udp\nremote nl-ams.windscribe.com 443\ncipher AES-256-GCM\n"))
		default:
			_ = json.NewEncoder(w).Encode(map[string]any{
				"data": []map[string]any{
					{
						"name":         "Netherlands",
						"country_code": "NL",
						"status":       1,
						"premium_only": 0,
						"groups": []map[string]any{
							{
								"city":      "Amsterdam",
								"pro":       0,
								"wg_pubkey": "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
								"nodes": []map[string]any{
									{"hostname": "nl-ams.windscribe.com", "ip": "198.51.100.79", "ip2": "198.51.100.80", "ip3": "198.51.100.81"},
								},
							},
						},
					},
					{
						"name":         "Switzerland",
						"country_code": "CH",
						"status":       1,
						"premium_only": 1,
						"groups": []map[string]any{
							{
								"city":      "Zurich",
								"pro":       1,
								"wg_pubkey": "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
								"nodes": []map[string]any{
									{"hostname": "ch-zrh.windscribe.com", "ip": "198.51.100.90", "ip2": "198.51.100.91", "ip3": "198.51.100.92"},
								},
							},
						},
					},
				},
			})
		}
	}))
	defer wsMock.Close()

	oldFactory := newWindscribeClient
	newWindscribeClient = func() *windscribe.Client {
		return &windscribe.Client{APIBase: wsMock.URL, AssetsBase: wsMock.URL, HTTP: wsMock.Client()}
	}
	defer func() { newWindscribeClient = oldFactory }()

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
	d, err := NewDaemon(paths, false)
	if err != nil {
		t.Fatal(err)
	}
	origNet := networkConnected
	networkConnected = func() bool { return true }
	defer func() { networkConnected = origNet }()
	done := make(chan error, 1)
	go func() { done <- d.Run() }()
	defer func() {
		d.Shutdown()
		<-done
	}()
	srv := newDashboardServer(d)
	h := srv.handler()
	tok := waitLocalToken(t, d)

	// 1. Add Free account #1 (must exclude locked Pro-only Switzerland node, default IKEv2 500)
	w1 := apiJSON(t, h, tok, http.MethodPost, "/api/windscribe/accounts/login", map[string]any{
		"username": "free_acc", "password": "p", "label": "Free One",
	})
	if w1.Code != http.StatusOK {
		t.Fatalf("login #1 failed: %d %s", w1.Code, w1.Body.String())
	}
	var resp1 struct {
		Protocol   string `json:"protocol"`
		Port       int    `json:"port"`
		AddedNodes int    `json:"added_nodes"`
	}
	_ = json.Unmarshal(w1.Body.Bytes(), &resp1)
	if resp1.Protocol != "ikev2" || resp1.Port != 500 || resp1.AddedNodes != 1 {
		t.Fatalf("expected free_acc default ikev2:500 with 1 unlocked node, got %+v", resp1)
	}

	// 2. Add Pro account #2 (unlocks both Netherlands & Switzerland = 2 nodes)
	w2 := apiJSON(t, h, tok, http.MethodPost, "/api/windscribe/accounts/login", map[string]any{
		"username": "vip_acc", "password": "p", "label": "Pro Two",
	})
	if w2.Code != http.StatusOK {
		t.Fatalf("login #2 failed: %d %s", w2.Code, w2.Body.String())
	}
	var resp2 struct {
		AddedNodes int `json:"added_nodes"`
	}
	_ = json.Unmarshal(w2.Body.Bytes(), &resp2)
	if resp2.AddedNodes != 2 {
		t.Fatalf("expected vip_acc to unlock 2 nodes, got %+v", resp2)
	}

	// 3. Import manual Windscribe account #3
	wgConf := "[Interface]\nPrivateKey = YWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWFhYWE=\nAddress = 100.64.9.9/32\n[Peer]\nPublicKey = YmJiYmJiYmJiYmJiYmJiYmJiYmJiYmJiYmJiYmJiYmI=\nEndpoint = 198.51.100.42:443\nAllowedIPs = 0.0.0.0/0"
	w3 := apiJSON(t, h, tok, http.MethodPost, "/api/windscribe/accounts/import", map[string]any{
		"label": "Manual Three", "username": "m3", "config_text": wgConf, "is_premium": false,
	})
	if w3.Code != http.StatusOK {
		t.Fatalf("manual import #3 failed: %d %s", w3.Code, w3.Body.String())
	}

	var listResp struct {
		Accounts []windscribeAccountView `json:"accounts"`
		ActiveID string                  `json:"active_id"`
	}
	if err := json.Unmarshal(w3.Body.Bytes(), &listResp); err != nil || len(listResp.Accounts) != 3 {
		t.Fatalf("expected 3 accounts without limit, got err=%v len=%d", err, len(listResp.Accounts))
	}

	// 4. 1-click switch back to account #1
	firstID := listResp.Accounts[0].ID
	wSwitch := apiJSON(t, h, tok, http.MethodPost, "/api/windscribe/accounts/"+firstID+"/activate", map[string]any{})
	if wSwitch.Code != http.StatusOK {
		t.Fatalf("activate #1 failed: %d %s", wSwitch.Code, wSwitch.Body.String())
	}
	_ = json.Unmarshal(wSwitch.Body.Bytes(), &listResp)
	if listResp.ActiveID != firstID {
		t.Fatalf("expected active_id=%s after 1-click switch, got %s", firstID, listResp.ActiveID)
	}

	// 4b. Activate must switch ActiveProfileID to a Windscribe profile even when a non-WS profile was active.
	cfgCheck := d.config()
	cfgCheck.Profiles = append(cfgCheck.Profiles, profiles.Profile{ID: "non_ws_vless", Name: "VLESS", Source: "manual", Protocol: profiles.ProtoVLESS, Server: "1.2.3.4", Port: 443})
	cfgCheck.ActiveProfileID = "non_ws_vless"
	if _, err := d.updateSettings(cfgCheck, nil); err != nil {
		t.Fatal(err)
	}
	wSwitch2 := apiJSON(t, h, tok, http.MethodPost, "/api/windscribe/accounts/"+firstID+"/activate", map[string]any{})
	if wSwitch2.Code != http.StatusOK {
		t.Fatalf("activate #1 from non-WS profile failed: %d %s", wSwitch2.Code, wSwitch2.Body.String())
	}
	if got := d.config().ActiveProfileID; !strings.HasPrefix(got, "ws_") {
		t.Fatalf("expected ActiveProfileID switched to Windscribe profile on activate, got %q", got)
	}

	// 5. Switch Windscribe protocol from default IKEv2 (500) to WireGuard (443)
	wProto := apiJSON(t, h, tok, http.MethodPost, "/api/windscribe/protocol", map[string]any{
		"protocol": "wireguard", "port": 443,
	})
	if wProto.Code != http.StatusOK {
		t.Fatalf("protocol switch failed: %d %s", wProto.Code, wProto.Body.String())
	}
	var protoResp struct {
		Protocol string `json:"protocol"`
		Port     int    `json:"port"`
		Profiles []struct {
			Protocol string `json:"protocol"`
		} `json:"profiles"`
	}
	_ = json.Unmarshal(wProto.Body.Bytes(), &protoResp)
	hasWG := false
	for _, pr := range protoResp.Profiles {
		if pr.Protocol == "wireguard" {
			hasWG = true
		}
		if pr.Protocol == "ikev2" {
			t.Fatalf("expected old ikev2 profile to be replaced after switch: %+v", protoResp)
		}
	}
	if protoResp.Protocol != "wireguard" || protoResp.Port != 443 || !hasWG {
		t.Fatalf("unexpected protocol state after switch: %+v", protoResp)
	}

	// 6. Invalid port must normalize to protocol's official default port
	wBadPort := apiJSON(t, h, tok, http.MethodPost, "/api/windscribe/protocol", map[string]any{
		"protocol": "ikev2", "port": 12345,
	})
	if wBadPort.Code != http.StatusOK {
		t.Fatalf("bad port protocol call failed: %d %s", wBadPort.Code, wBadPort.Body.String())
	}
	_ = json.Unmarshal(wBadPort.Body.Bytes(), &protoResp)
	if protoResp.Protocol != "ikev2" || protoResp.Port != 500 {
		t.Fatalf("expected invalid ikev2 port 12345 to normalize to 500, got %+v", protoResp)
	}

	// 7. Probe best protocol & port endpoint
	origProbe := windscribeProtocolProbeFn
	windscribeProtocolProbeFn = func(_ context.Context, p profiles.Profile) int {
		if p.Protocol == profiles.ProtoIKEv2 && p.Port == 500 {
			return 35
		}
		return -1
	}
	defer func() { windscribeProtocolProbeFn = origProbe }()

	wProbe := apiJSON(t, h, tok, http.MethodPost, "/api/windscribe/probe-protocols", map[string]any{})
	if wProbe.Code != http.StatusOK {
		t.Fatalf("probe-protocols failed: %d %s", wProbe.Code, wProbe.Body.String())
	}
	var probeResp windscribe.ProtocolProbeReport
	if err := json.Unmarshal(wProbe.Body.Bytes(), &probeResp); err != nil {
		t.Fatalf("decode probe-protocols: %v", err)
	}
	if probeResp.BestProtocol != "ikev2" || probeResp.BestPort != 500 || probeResp.BestMs != 35 {
		t.Fatalf("unexpected probe-protocols report: %+v", probeResp)
	}
}

func TestHealCachedWindscribeIKEv2Profiles(t *testing.T) {
	cfg := config.Config{}
	cfg.ActiveWindscribeID = "ws1"
	cfg.WindscribeProtocol = windscribe.ProtocolIKEv2
	cfg.WindscribePort = 500
	cfg.WindscribeAccounts = []windscribe.Account{{
		ID:            "ws1",
		Username:      "u",
		IKEv2Username: "ike_u",
		IKEv2Password: "ike_p",
		Nodes: []windscribe.ServerNode{{
			Hostname:    "us-east-188.whiskergalaxy.com",
			DNSHostname: "us-east.windscribe.com",
			OVPNX509:    "mia-206.windscribe.com",
			IP:          "23.82.138.110",
			City:        "Miami",
			Nick:        "Snow",
			Country:     "US",
			Location:    "US East",
		}},
	}}
	cfg.Profiles = []profiles.Profile{{
		ID:        "ws_ws1_us_east_188_whiskergalaxy_com",
		Name:      "Miami Snow",
		Protocol:  profiles.ProtoIKEv2,
		Server:    "us-east.windscribe.com",
		Port:      500,
		LatencyMs: 77,
		Source:    windscribe.ProfileSourceTag,
		IKEv2: &profiles.IKEv2Config{
			RemoteHost: "us-east.windscribe.com",
			RemoteIP:   "23.82.138.110",
			Username:   "ike_u",
			Password:   "ike_p",
		},
	}}
	if !healCachedWindscribeIKEv2Profiles(&cfg) {
		t.Fatal("expected healCachedWindscribeIKEv2Profiles to repair stale region host")
	}
	p := cfg.Profiles[0]
	if p.Server != "us-east-188.whiskergalaxy.com" || p.IKEv2.RemoteHost != "us-east-188.whiskergalaxy.com" || p.LatencyMs != 77 {
		t.Fatalf("unexpected healed profile: %+v", p)
	}
}
