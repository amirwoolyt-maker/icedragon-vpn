package profiles

import (
	"bytes"
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"crypto/tls"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/egress"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/hellosplit"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/logx"
)

const (
	defaultCloudflareDevicesBase = "https://api.devices.cloudflare.com"
	defaultCloudflareClientBase  = "https://api.cloudflareclient.com"
)

// Official Cloudflare Anycast IPs used as fallback when carrier DNS resolvers
// poison or drop api.devices.cloudflare.com / api.cloudflareclient.com.
var cfAnycastRegistrationIPs = []string{
	"162.159.197.3",
	"162.159.197.4",
	"104.16.132.229",
	"104.16.133.229",
}

// Default clean Cloudflare WireGuard Anycast endpoints for fallback probing.
var warpFallbackPorts = []int{2408, 500, 4500, 1701}

type cfRegRequestModern struct {
	Key          string `json:"key"`
	InstallID    string `json:"install_id"`
	FCMToken     string `json:"fcm_token"`
	TOS          string `json:"tos"`
	Model        string `json:"model"`
	SerialNumber string `json:"serial_number"`
	OSVersion    string `json:"os_version"`
	KeyType      string `json:"key_type"`
	TunnelType   string `json:"tunnel_type"`
	Locale       string `json:"locale"`
}

type cfRegRequestLegacy struct {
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
				V4    string `json:"v4"`
				V6    string `json:"v6"`
				Host  string `json:"host"`
				Ports []int  `json:"ports"`
			} `json:"endpoint"`
		} `json:"peers"`
	} `json:"config"`
}

type warpAttemptSpec struct {
	endpoint   string
	apiVer     string
	modern     bool
	bootstrap  string // optional direct IP override while keeping Host/SNI verification
	useSplit   bool
}

// RegisterWARP registers a fresh WireGuard Cloudflare WARP account (with optional
// WARP+ license key) and returns a ready-to-connect Profile. When client/baseURL
// are omitted, it automatically tries modern Cloudflare device endpoints plus
// record-layer ClientHello splitting and Cloudflare Anycast bootstrap IPs for censored ISPs.
func RegisterWARP(ctx context.Context, client *http.Client, baseURL, licenseKey string) (Profile, error) {
	// Keep total registration + probe + MASQUE enrollment comfortably inside
	// the Flutter client's 60s _slow request timeout.
	totalCtx, cancelTotal := context.WithTimeout(ctx, 48*time.Second)
	defer cancelTotal()

	privKey, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		return Profile{}, fmt.Errorf("profiles: generate x25519 key: %w", err)
	}
	privB64 := base64.StdEncoding.EncodeToString(privKey.Bytes())
	pubB64 := base64.StdEncoding.EncodeToString(privKey.PublicKey().Bytes())

	regCtx, cancelReg := context.WithTimeout(totalCtx, 30*time.Second)
	reg, err := registerWARPRaw(regCtx, client, baseURL, pubB64, licenseKey)
	cancelReg()
	if err != nil {
		return Profile{}, err
	}
	parsed := reg.parsed

	var reserved []uint8
	if parsed.Config.ClientID != "" {
		if rawCID, err := base64.StdEncoding.DecodeString(parsed.Config.ClientID); err == nil && len(rawCID) >= 3 {
			reserved = []uint8{rawCID[0], rawCID[1], rawCID[2]}
		}
	}

	peer := parsed.Config.Peers[0]
	host, port := parseWARPEndpoint(peer.Endpoint.V4, peer.Endpoint.Host, peer.Endpoint.Ports, "162.159.192.1", 2408)
	addrs := extractWARPAddresses(parsed.Config.Interface.Addresses.V4, parsed.Config.Interface.Addresses.V6)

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
			PeerPublicKey:  peer.PublicKey,
			LocalAddresses: addrs,
			Reserved:       reserved,
			MTU:            1280,
			Keepalive:      25,
		},
	}
	if client == nil && strings.TrimSpace(baseURL) == "" {
		// Quick 2s raw WireGuard UDP probe (with MASQUE enrollment disabled so we
		// never spam Cloudflare /reg across 7 parallel UDP port checks).
		p = selectReachableWARPEndpoint(totalCtx, p)
		// Reuse the first WARP registration to enroll MASQUE HTTP/2 TCP/443
		// credentials once (no second Cloudflare device registration).
		enrollCtx, cancelEnroll := context.WithTimeout(totalCtx, 12*time.Second)
		if mCfg, _, _, mErr := enrollMASQUEForRegistration(enrollCtx, reg, nil, ""); mErr == nil && mCfg != nil {
			p.MASQUE = mCfg
			if p.LatencyMs <= 0 {
				if dl, ok := totalCtx.Deadline(); !ok || time.Until(dl) >= 3*time.Second {
					pingCtx, cancelPing := context.WithTimeout(totalCtx, 3*time.Second)
					if rtt := pingProfileInternal(pingCtx, p, "", true); rtt > 0 {
						p.LatencyMs = rtt
					}
					cancelPing()
				}
			}
		} else if mErr != nil {
			logx.Warn("warp: MASQUE enrollment failed, falling back to WireGuard-only err=%s", logx.Err(mErr))
		}
		cancelEnroll()
	}
	p.RawURI = BuildWireGuardShareURI(p)
	p.ComputeID()
	return p, nil
}

// selectReachableWARPEndpoint tests the registered WARP endpoint plus clean
// Anycast IP/port fallbacks in parallel so filtered ISPs get a working port automatically.
func selectReachableWARPEndpoint(ctx context.Context, base Profile) Profile {
	cands := []struct {
		host string
		port int
	}{
		{base.Server, base.Port},
		{base.Server, 500},
		{base.Server, 4500},
		{"162.159.192.9", 2408},
		{"162.159.193.10", 500},
		{"188.114.97.3", 4500},
		{"188.114.96.3", 1701},
	}
	probeCtx, cancel := context.WithTimeout(ctx, 2*time.Second)
	defer cancel()
	type res struct {
		host string
		port int
		rtt  int
	}
	ch := make(chan res, len(cands))
	for _, c := range cands {
		cand := base
		cand.Server = c.host
		cand.Port = c.port
		go func(h string, pt int, p Profile) {
			rtt := pingProfileUDPOnly(probeCtx, p)
			ch <- res{host: h, port: pt, rtt: rtt}
		}(c.host, c.port, cand)
	}
	bestHost, bestPort, bestRTT := base.Server, base.Port, -1
	for i := 0; i < len(cands); i++ {
		select {
		case r := <-ch:
			if r.rtt > 0 && (bestRTT <= 0 || r.rtt < bestRTT) {
				bestHost, bestPort, bestRTT = r.host, r.port, r.rtt
			}
		case <-probeCtx.Done():
			i = len(cands)
		}
	}
	if bestRTT > 0 {
		base.Server = bestHost
		base.Port = bestPort
		base.LatencyMs = bestRTT
	}
	return base
}

type warpRegResult struct {
	parsed     cfRegResponse
	usedBase   string
	usedVer    string
	usedClient *http.Client
}

func registerWARPRaw(ctx context.Context, client *http.Client, baseURL, pubB64, licenseKey string) (warpRegResult, error) {
	var serialBuf [8]byte
	_, _ = rand.Read(serialBuf[:])
	serialHex := hex.EncodeToString(serialBuf[:])

	customBase := strings.TrimRight(strings.TrimSpace(baseURL), "/")
	if customBase == "" {
		var cancelBudget context.CancelFunc
		ctx, cancelBudget = context.WithTimeout(ctx, 30*time.Second)
		defer cancelBudget()
	}

	var attempts []warpAttemptSpec
	if customBase != "" {
		attempts = append(attempts,
			warpAttemptSpec{endpoint: customBase + "/v0a4471/reg", apiVer: "v0a4471", modern: true},
			warpAttemptSpec{endpoint: customBase + "/v0a2158/reg", apiVer: "v0a2158", modern: false},
		)
	} else {
		for _, base := range []string{defaultCloudflareDevicesBase, defaultCloudflareClientBase} {
			attempts = append(attempts,
				warpAttemptSpec{endpoint: base + "/v0a4471/reg", apiVer: "v0a4471", modern: true, useSplit: true},
				warpAttemptSpec{endpoint: base + "/v0a4471/reg", apiVer: "v0a4471", modern: true, useSplit: false},
			)
		}
		for _, ip := range cfAnycastRegistrationIPs {
			attempts = append(attempts,
				warpAttemptSpec{endpoint: defaultCloudflareDevicesBase + "/v0a4471/reg", apiVer: "v0a4471", modern: true, bootstrap: ip, useSplit: true},
				warpAttemptSpec{endpoint: defaultCloudflareClientBase + "/v0a2158/reg", apiVer: "v0a2158", modern: false, bootstrap: ip, useSplit: true},
			)
		}
		attempts = append(attempts,
			warpAttemptSpec{endpoint: defaultCloudflareClientBase + "/v0a2158/reg", apiVer: "v0a2158", modern: false, useSplit: false},
		)
	}

	var parsed cfRegResponse
	var usedBase, usedVer string
	var usedClient *http.Client
	var errs []string
	succeeded := false

	for _, spec := range attempts {
		if ctx.Err() != nil {
			errs = append(errs, ctx.Err().Error())
			break
		}
		c := client
		if c == nil {
			c = buildWARPHTTPClient(spec.endpoint, spec.bootstrap, spec.useSplit)
		}
		attemptBudget := 3500 * time.Millisecond
		if dl, ok := ctx.Deadline(); ok {
			if rem := time.Until(dl); rem > 0 && rem < attemptBudget {
				attemptBudget = rem
			}
		}
		attemptCtx, cancel := context.WithTimeout(ctx, attemptBudget)
		res, err := doWARPRegisterOnce(attemptCtx, c, spec, pubB64, serialHex)
		cancel()
		if err == nil {
			parsed = res
			u, _ := url.Parse(spec.endpoint)
			if u != nil {
				usedBase = u.Scheme + "://" + u.Host
			}
			usedVer = spec.apiVer
			usedClient = c
			succeeded = true
			break
		}
		label := spec.apiVer
		if spec.bootstrap != "" {
			label += "@" + spec.bootstrap
		}
		if spec.useSplit {
			label += "+record"
		}
		errs = append(errs, label+": "+err.Error())
		if customBase != "" && len(errs) >= 2 {
			break
		}
	}

	if !succeeded {
		if len(errs) > 6 {
			errs = append(append([]string{}, errs[:3]...), errs[len(errs)-3:]...)
		}
		return warpRegResult{}, fmt.Errorf("profiles: WARP registration failed (%s)", strings.Join(errs, " | "))
	}

	if key := strings.TrimSpace(licenseKey); key != "" && parsed.ID != "" && parsed.Token != "" && usedBase != "" {
		licPayload, _ := json.Marshal(map[string]string{"license": key})
		licURL := fmt.Sprintf("%s/%s/reg/%s/account", usedBase, usedVer, parsed.ID)
		licBudget := 5 * time.Second
		if dl, ok := ctx.Deadline(); ok {
			if rem := time.Until(dl); rem > 0 && rem < licBudget {
				licBudget = rem
			}
		}
		licCtx, cancel := context.WithTimeout(ctx, licBudget)
		defer cancel()
		licReq, err := http.NewRequestWithContext(licCtx, http.MethodPut, licURL, bytes.NewReader(licPayload))
		if err != nil {
			return warpRegResult{}, fmt.Errorf("profiles: build WARP+ license request: %w", err)
		}
		licReq.Header.Set("Content-Type", "application/json; charset=UTF-8")
		licReq.Header.Set("Authorization", "Bearer "+parsed.Token)
		if usedVer == "v0a4471" {
			licReq.Header.Set("CF-Client-Version", "a-6.35-4471")
			licReq.Header.Set("User-Agent", "WARP for Android")
		}
		licResp, err := usedClient.Do(licReq)
		if err != nil {
			return warpRegResult{}, fmt.Errorf("profiles: apply WARP+ license failed: %w", err)
		}
		licBody, _ := io.ReadAll(io.LimitReader(licResp.Body, 4096))
		_ = licResp.Body.Close()
		if licResp.StatusCode < 200 || licResp.StatusCode >= 300 {
			return warpRegResult{}, fmt.Errorf("profiles: WARP+ license rejected HTTP %d: %s", licResp.StatusCode, strings.TrimSpace(string(licBody)))
		}
	}

	return warpRegResult{
		parsed:     parsed,
		usedBase:   usedBase,
		usedVer:    usedVer,
		usedClient: usedClient,
	}, nil
}

func parseWARPEndpoint(v4Raw, hostRaw string, ports []int, defHost string, defPort int) (string, int) {
	host := defHost
	port := defPort
	if len(ports) > 0 && ports[0] > 0 {
		port = ports[0]
	}
	ep := strings.TrimSpace(v4Raw)
	if ep == "" {
		ep = strings.TrimSpace(hostRaw)
	}
	if ep != "" {
		if h, pStr, splitErr := net.SplitHostPort(ep); splitErr == nil {
			if cleanH := strings.TrimSpace(strings.Trim(h, "[]")); cleanH != "" {
				host = cleanH
			}
			if pVal, convErr := strconv.Atoi(pStr); convErr == nil && pVal > 0 {
				port = pVal
			}
		} else if idx := strings.LastIndexByte(ep, ':'); idx > 0 {
			if cleanH := strings.Trim(ep[:idx], "[]"); cleanH != "" {
				host = cleanH
			}
			if pVal, convErr := strconv.Atoi(ep[idx+1:]); convErr == nil && pVal > 0 {
				port = pVal
			}
		}
	}
	return host, port
}

func extractWARPAddresses(v4, v6 string) []string {
	var addrs []string
	if v4 != "" {
		if !strings.Contains(v4, "/") {
			v4 += "/32"
		}
		addrs = append(addrs, v4)
	} else {
		addrs = append(addrs, "172.16.0.2/32")
	}
	if v6 != "" {
		if !strings.Contains(v6, "/") {
			v6 += "/128"
		}
		addrs = append(addrs, v6)
	}
	return addrs
}

func buildWARPHTTPClient(endpoint, bootstrapIP string, useSplit bool) *http.Client {
	u, _ := url.Parse(endpoint)
	serverName := ""
	if u != nil {
		serverName = u.Hostname()
	}
	tr := &http.Transport{
		ForceAttemptHTTP2:   false, // Record-layer ClientHello split uses clean TLS over HTTP/1.1 or standard ALPN
		TLSHandshakeTimeout: 3500 * time.Millisecond,
		TLSClientConfig: &tls.Config{
			ServerName: serverName,
			MinVersion: tls.VersionTLS12,
		},
		DialContext: func(ctx context.Context, network, addr string) (net.Conn, error) {
			target := addr
			if bootstrapIP != "" {
				_, port, err := net.SplitHostPort(addr)
				if err != nil || port == "" {
					port = "443"
				}
				target = net.JoinHostPort(bootstrapIP, port)
			}
			baseDialer := egress.ClientDialer(3 * time.Second)
			baseDialer.KeepAlive = 15 * time.Second
			conn, err := baseDialer.DialContext(ctx, network, target)
			if err != nil {
				return nil, err
			}
			if useSplit {
				return hellosplit.WrapWithMode(conn, hellosplit.Record), nil
			}
			return conn, nil
		},
	}
	return &http.Client{Timeout: 4500 * time.Millisecond, Transport: tr}
}

func doWARPRegisterOnce(ctx context.Context, client *http.Client, spec warpAttemptSpec, pubB64, serialHex string) (cfRegResponse, error) {
	tos := time.Now().UTC().Format("2006-01-02T15:04:05.000Z")
	var reqBody []byte
	if spec.modern {
		reqBody, _ = json.Marshal(cfRegRequestModern{
			Key:          pubB64,
			TOS:          tos,
			Model:        "PC",
			SerialNumber: serialHex,
			KeyType:      "curve25519",
			TunnelType:   "wireguard",
			Locale:       "en_US",
		})
	} else {
		reqBody, _ = json.Marshal(cfRegRequestLegacy{
			Key:    pubB64,
			TOS:    tos,
			Type:   "Android",
			Locale: "en_US",
		})
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, spec.endpoint, bytes.NewReader(reqBody))
	if err != nil {
		return cfRegResponse{}, err
	}
	req.Header.Set("Content-Type", "application/json; charset=UTF-8")
	if spec.modern {
		req.Header.Set("CF-Client-Version", "a-6.35-4471")
		req.Header.Set("User-Agent", "WARP for Android")
	} else {
		req.Header.Set("CF-Client-Version", "a-6.10-2158")
		req.Header.Set("User-Agent", "okhttp/3.12.1")
	}

	resp, err := client.Do(req)
	if err != nil {
		return cfRegResponse{}, err
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 512*1024))
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return cfRegResponse{}, fmt.Errorf("HTTP %d: %s", resp.StatusCode, strings.TrimSpace(string(body)))
	}
	var parsed cfRegResponse
	if err := json.Unmarshal(body, &parsed); err != nil {
		return cfRegResponse{}, fmt.Errorf("parse JSON: %w", err)
	}
	if len(parsed.Config.Peers) == 0 || parsed.Config.Peers[0].PublicKey == "" {
		return cfRegResponse{}, errors.New("missing peer public key")
	}
	return parsed, nil
}
