package windscribe

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/profiles"
)

func TestLoginServerListAndMultiAccountSwitch(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.Method == http.MethodPost && r.URL.Path == "/Session":
			_ = r.ParseForm()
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
			isPrem := 0
			maxBytes := int64(10 * 1024 * 1024 * 1024)
			uname := "freeuser"
			if tok == "hash-prouser" {
				isPrem = 1
				maxBytes = -1
				uname = "prouser"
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
						"Address":      "100.65.10.2/32",
					},
				},
			})
		case r.Method == http.MethodGet && len(r.URL.Path) > len("/ServerList"):
			_ = json.NewEncoder(w).Encode(map[string]any{
				"data": []map[string]any{
					{
						"name":         "Germany",
						"country_code": "DE",
						"premium_only": 0,
						"groups": []map[string]any{
							{
								"city":      "Frankfurt",
								"pro":       0,
								"wg_pubkey": "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
								"nodes": []map[string]any{
									{"hostname": "de-fra.windscribe.com", "ip2": "198.51.100.10"},
								},
							},
						},
					},
					{
						"name":         "Japan",
						"country_code": "JP",
						"premium_only": 1,
						"groups": []map[string]any{
							{
								"city":      "Tokyo",
								"pro":       1,
								"wg_pubkey": "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=",
								"nodes": []map[string]any{
									{"hostname": "jp-tyo.windscribe.com", "ip2": "198.51.100.20"},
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

	freeAcc, err := cl.Login(context.Background(), "freeuser", "pass", "", "Free A")
	if err != nil {
		t.Fatalf("free login failed: %v", err)
	}
	if freeAcc.IsPremium || len(freeAcc.Nodes) != 1 || freeAcc.Nodes[0].Country != "DE" {
		t.Fatalf("expected 1 free DE node, got isPrem=%v nodes=%+v", freeAcc.IsPremium, freeAcc.Nodes)
	}

	proAcc, err := cl.Login(context.Background(), "prouser", "pass", "", "Pro B")
	if err != nil {
		t.Fatalf("pro login failed: %v", err)
	}
	if !proAcc.IsPremium || len(proAcc.Nodes) != 2 {
		t.Fatalf("expected Pro account with 2 nodes, got isPrem=%v nodes=%+v", proAcc.IsPremium, proAcc.Nodes)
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

func TestImportManualWindscribeWireGuard(t *testing.T) {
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
