package profiles

import (
	"bytes"
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strconv"
	"strings"
	"time"
)

const defaultCloudflareAPIBase = "https://api.cloudflareclient.com"

type cfRegRequest struct {
	Key       string `json:"key"`
	InstallID string `json:"install_id"`
	FCMToken  string `json:"fcm_token"`
	TOS       string `json:"tos"`
	Type      string `json:"type"`
	Locale    string `json:"locale"`
}

type cfRegResponse struct {
	ID     string `json:"id"`
	Token  string `json:"token"`
	Config struct {
		ClientID  string `json:"client_id"`
		Interface struct {
			Addresses struct {
				V4 string `json:"v4"`
				V6 string `json:"v6"`
			} `json:"addresses"`
		} `json:"interface"`
		Peers []struct {
			PublicKey string `json:"public_key"`
			Endpoint  struct {
				V4   string `json:"v4"`
				Host string `json:"host"`
			} `json:"endpoint"`
		} `json:"peers"`
	} `json:"config"`
}

// RegisterWARP registers a fresh WireGuard Cloudflare WARP account (with optional
// WARP+ license key) and returns a ready-to-connect Profile.
func RegisterWARP(ctx context.Context, client *http.Client, baseURL, licenseKey string) (Profile, error) {
	privKey, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		return Profile{}, fmt.Errorf("profiles: generate x25519 key: %w", err)
	}
	privB64 := base64.StdEncoding.EncodeToString(privKey.Bytes())
	pubB64 := base64.StdEncoding.EncodeToString(privKey.PublicKey().Bytes())

	if baseURL == "" {
		baseURL = defaultCloudflareAPIBase
	}
	baseURL = strings.TrimRight(baseURL, "/")
	if client == nil {
		client = &http.Client{Timeout: 12 * time.Second}
	}

	reqBody, _ := json.Marshal(cfRegRequest{
		Key:    pubB64,
		TOS:    time.Now().UTC().Format("2006-01-02T15:04:05.000Z"),
		Type:   "Android",
		Locale: "en_US",
	})
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, baseURL+"/v0a2158/reg", bytes.NewReader(reqBody))
	if err != nil {
		return Profile{}, err
	}
	req.Header.Set("Content-Type", "application/json; charset=UTF-8")
	req.Header.Set("CF-Client-Version", "a-6.10-2158")
	req.Header.Set("User-Agent", "okhttp/3.12.1")

	resp, err := client.Do(req)
	if err != nil {
		return Profile{}, fmt.Errorf("profiles: warp register request: %w", err)
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 512*1024))
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return Profile{}, fmt.Errorf("profiles: warp register status %d: %s", resp.StatusCode, strings.TrimSpace(string(body)))
	}

	var parsed cfRegResponse
	if err := json.Unmarshal(body, &parsed); err != nil {
		return Profile{}, fmt.Errorf("profiles: parse warp response: %w", err)
	}
	if len(parsed.Config.Peers) == 0 || parsed.Config.Peers[0].PublicKey == "" {
		return Profile{}, errors.New("profiles: warp response missing peer public key")
	}

	// Optional WARP+ license application
	if key := strings.TrimSpace(licenseKey); key != "" && parsed.ID != "" && parsed.Token != "" {
		licPayload, _ := json.Marshal(map[string]string{"license": key})
		licReq, _ := http.NewRequestWithContext(ctx, http.MethodPut, fmt.Sprintf("%s/v0a2158/reg/%s/account", baseURL, parsed.ID), bytes.NewReader(licPayload))
		licReq.Header.Set("Content-Type", "application/json; charset=UTF-8")
		licReq.Header.Set("Authorization", "Bearer "+parsed.Token)
		if licResp, err := client.Do(licReq); err == nil {
			_ = licResp.Body.Close()
		}
	}

	var reserved []uint8
	if parsed.Config.ClientID != "" {
		if rawCID, err := base64.StdEncoding.DecodeString(parsed.Config.ClientID); err == nil && len(rawCID) >= 3 {
			reserved = []uint8{rawCID[0], rawCID[1], rawCID[2]}
		}
	}

	host := "engage.cloudflareclient.com"
	port := 2408
	ep := parsed.Config.Peers[0].Endpoint.V4
	if ep == "" {
		ep = parsed.Config.Peers[0].Endpoint.Host
	}
	if ep != "" {
		if idx := strings.LastIndexByte(ep, ':'); idx > 0 {
			host = strings.Trim(ep[:idx], "[]")
			if p, err := strconv.Atoi(ep[idx+1:]); err == nil && p > 0 {
				port = p
			}
		}
	}

	var addrs []string
	if parsed.Config.Interface.Addresses.V4 != "" {
		v4 := parsed.Config.Interface.Addresses.V4
		if !strings.Contains(v4, "/") {
			v4 += "/32"
		}
		addrs = append(addrs, v4)
	} else {
		addrs = append(addrs, "172.16.0.2/32")
	}
	if parsed.Config.Interface.Addresses.V6 != "" {
		v6 := parsed.Config.Interface.Addresses.V6
		if !strings.Contains(v6, "/") {
			v6 += "/128"
		}
		addrs = append(addrs, v6)
	}

	name := "Cloudflare WARP"
	if strings.TrimSpace(licenseKey) != "" {
		name = "Cloudflare WARP+"
	}
	p := Profile{
		Name:     name,
		Protocol: ProtoWARP,
		Server:   host,
		Port:     port,
		Source:   "warp",
		WireGuard: &WireGuardConfig{
			PrivateKey:     privB64,
			PeerPublicKey:  parsed.Config.Peers[0].PublicKey,
			LocalAddresses: addrs,
			Reserved:       reserved,
			MTU:            1280,
			Keepalive:      25,
		},
	}
	p.ComputeID()
	return p, nil
}
