package service

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/config"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/windscribe"
)

func TestWindscribeDashboardUnlimitedMultiAccountEndpoints(t *testing.T) {
	wsMock := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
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
			_ = json.NewEncoder(w).Encode(map[string]any{
				"data": map[string]any{
					"username":   "vip_acc",
					"is_premium": 1,
					"status":     1,
					"traffic_max": -1,
					"loc_hash":   "h1",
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
		default:
			_ = json.NewEncoder(w).Encode(map[string]any{
				"data": []map[string]any{
					{
						"name":         "Netherlands",
						"country_code": "NL",
						"groups": []map[string]any{
							{
								"city":      "Amsterdam",
								"wg_pubkey": "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
								"nodes": []map[string]any{
									{"hostname": "nl-ams.windscribe.com", "ip2": "198.51.100.80"},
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

	// 1. Add Free account #1
	w1 := apiJSON(t, h, tok, http.MethodPost, "/api/windscribe/accounts/login", map[string]any{
		"username": "free_acc", "password": "p", "label": "Free One",
	})
	if w1.Code != http.StatusOK {
		t.Fatalf("login #1 failed: %d %s", w1.Code, w1.Body.String())
	}

	// 2. Add Pro account #2
	w2 := apiJSON(t, h, tok, http.MethodPost, "/api/windscribe/accounts/login", map[string]any{
		"username": "vip_acc", "password": "p", "label": "Pro Two",
	})
	if w2.Code != http.StatusOK {
		t.Fatalf("login #2 failed: %d %s", w2.Code, w2.Body.String())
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
}
