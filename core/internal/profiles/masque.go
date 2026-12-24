package profiles

import (
	"bytes"
	"context"
	"crypto/ecdh"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

const (
	defaultMASQUEHost = "162.159.198.2"
	defaultMASQUEPort = 443
	// Live probes of 162.159.198.2:443 and 162.159.199.2:443 confirm the edge
	// certificate SAN/CN is "masque.cloudflareclient.com" (self-signed).
	defaultMASQUESNI = "masque.cloudflareclient.com"
	legacyMASQUESNI  = "consumer-masque.cloudflareclient.com"
)

var errMASQUESPKIPinMismatch = errors.New("profiles: MASQUE endpoint SPKI pin mismatch")

func normalizeMASQUESNI(sni string) string {
	s := strings.TrimSpace(sni)
	if s == "" || strings.EqualFold(s, legacyMASQUESNI) {
		return defaultMASQUESNI
	}
	return s
}

func isCommonMASQUEPort(port int) bool {
	switch port {
	case 443, 4443, 8443, 80:
		return true
	default:
		return false
	}
}

func normalizeMASQUEPort(port int) int {
	if isCommonMASQUEPort(port) {
		return port
	}
	return defaultMASQUEPort
}

var masqueFallbackEndpoints = []string{
	"162.159.198.2",
	"162.159.198.1",
	"162.159.199.1",
	"162.159.199.2",
}

type cfMasqueEnrollRequest struct {
	Key        string `json:"key"`
	KeyType    string `json:"key_type"`
	TunnelType string `json:"tunnel_type"`
	Name       string `json:"name,omitempty"`
}

// RegisterMASQUE creates a Cloudflare WARP identity and enrolls an ECDSA P-256
// credential for Cloudflare's HTTP/3 QUIC MASQUE (`cf-connect-ip`) transport.
func RegisterMASQUE(ctx context.Context, client *http.Client, baseURL, licenseKey string) (Profile, error) {
	// 1. Register base WARP device (with HelloSplit & Anycast bootstrap resilience).
	xPriv, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		return Profile{}, fmt.Errorf("profiles: generate x25519 key: %w", err)
	}
	reg, err := registerWARPRaw(ctx, client, baseURL, base64.StdEncoding.EncodeToString(xPriv.PublicKey().Bytes()), licenseKey)
	if err != nil {
		return Profile{}, err
	}

	// 2. Generate ECDSA P-256 keypair and enroll tunnel_type = "masque".
	mCfg, host, port, err := enrollMASQUEForRegistration(ctx, reg, client, baseURL)
	if err != nil {
		return Profile{}, err
	}

	name := "Cloudflare WARP MASQUE (HTTP/3)"
	if strings.TrimSpace(licenseKey) != "" {
		name = "Cloudflare WARP+ MASQUE (HTTP/3)"
	}
	p := Profile{
		Name:           name,
		Protocol:       ProtoMASQUE,
		Server:         host,
		Port:           port,
		Source:         "warp",
		TLS:            true,
		SNI:            defaultMASQUESNI,
		CapabilityNote: "Cloudflare MASQUE HTTP/2+HTTP/3 (cf-connect-ip)",
		MASQUE:         mCfg,
	}
	p.RawURI = BuildMASQUEShareURI(p)
	p.ComputeID()
	return p, nil
}

func enrollMASQUEForRegistration(ctx context.Context, reg warpRegResult, fallbackClient *http.Client, customBaseURL string) (*MASQUEConfig, string, int, error) {
	p256Priv, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return nil, "", 0, fmt.Errorf("profiles: generate p256 key: %w", err)
	}
	pkcs8DER, err := x509.MarshalPKCS8PrivateKey(p256Priv)
	if err != nil {
		return nil, "", 0, fmt.Errorf("profiles: marshal p256 private key: %w", err)
	}
	spkiDER, err := x509.MarshalPKIXPublicKey(&p256Priv.PublicKey)
	if err != nil {
		return nil, "", 0, fmt.Errorf("profiles: marshal p256 public key: %w", err)
	}
	privB64 := base64.StdEncoding.EncodeToString(pkcs8DER)
	pubSPKIB64 := base64.StdEncoding.EncodeToString(spkiDER)

	enrollBody, _ := json.Marshal(cfMasqueEnrollRequest{
		Key:        pubSPKIB64,
		KeyType:    "secp256r1",
		TunnelType: "masque",
		Name:       "IceDragon MASQUE",
	})

	type enrollTarget struct {
		base   string
		ver    string
		client *http.Client
	}
	baseClient := reg.usedClient
	if baseClient == nil {
		baseClient = fallbackClient
	}
	if baseClient == nil {
		baseClient = http.DefaultClient
	}

	var targets []enrollTarget
	if strings.TrimSpace(customBaseURL) != "" {
		targets = append(targets, enrollTarget{base: reg.usedBase, ver: reg.usedVer, client: baseClient})
	} else {
		// MASQUE enrollment requires a modern API version (v0a4471); if base
		// registration fell back to legacy v0a2158, try v0a4471 endpoints first
		// before attempting reg.usedVer.
		targets = append(targets, enrollTarget{base: reg.usedBase, ver: "v0a4471", client: baseClient})
		if reg.usedBase != defaultCloudflareDevicesBase {
			devURL := defaultCloudflareDevicesBase + "/v0a4471/reg/" + reg.parsed.ID
			targets = append(targets, enrollTarget{
				base:   defaultCloudflareDevicesBase,
				ver:    "v0a4471",
				client: buildWARPHTTPClient(devURL, "", true),
			})
		}
		if reg.usedVer != "" && reg.usedVer != "v0a4471" {
			targets = append(targets, enrollTarget{base: reg.usedBase, ver: reg.usedVer, client: baseClient})
		}
	}

	var enrolled cfRegResponse
	var errs []string
	succeeded := false
	for _, tgt := range targets {
		if ctx.Err() != nil {
			errs = append(errs, ctx.Err().Error())
			break
		}
		enrollURL := fmt.Sprintf("%s/%s/reg/%s", tgt.base, tgt.ver, reg.parsed.ID)
		attemptBudget := 4 * time.Second
		if dl, ok := ctx.Deadline(); ok {
			if rem := time.Until(dl); rem > 0 && rem < attemptBudget {
				attemptBudget = rem
			}
		}
		enrollCtx, cancel := context.WithTimeout(ctx, attemptBudget)
		req, err := http.NewRequestWithContext(enrollCtx, http.MethodPatch, enrollURL, bytes.NewReader(enrollBody))
		if err != nil {
			cancel()
			errs = append(errs, tgt.ver+": "+err.Error())
			continue
		}
		req.Header.Set("Content-Type", "application/json; charset=UTF-8")
		req.Header.Set("Authorization", "Bearer "+reg.parsed.Token)
		if tgt.ver == "v0a4471" {
			req.Header.Set("CF-Client-Version", "a-6.35-4471")
			req.Header.Set("User-Agent", "WARP for Android")
		} else {
			req.Header.Set("CF-Client-Version", "a-6.10-2158")
			req.Header.Set("User-Agent", "okhttp/3.12.1")
		}

		resp, err := tgt.client.Do(req)
		if err != nil {
			cancel()
			errs = append(errs, tgt.ver+": "+err.Error())
			continue
		}
		rawResp, _ := io.ReadAll(io.LimitReader(resp.Body, 512*1024))
		_ = resp.Body.Close()
		cancel()
		if resp.StatusCode < 200 || resp.StatusCode >= 300 {
			errs = append(errs, fmt.Sprintf("%s HTTP %d: %s", tgt.ver, resp.StatusCode, strings.TrimSpace(string(rawResp))))
			continue
		}
		if err := json.Unmarshal(rawResp, &enrolled); err != nil {
			errs = append(errs, fmt.Sprintf("%s parse JSON: %v", tgt.ver, err))
			continue
		}
		succeeded = true
		break
	}
	if !succeeded {
		return nil, "", 0, fmt.Errorf("profiles: MASQUE enroll failed (%s)", strings.Join(errs, " | "))
	}
	hadEnrolledPeers := len(enrolled.Config.Peers) > 0
	if !hadEnrolledPeers {
		// Reuse endpoint/addresses from base registration when the PATCH reply
		// omits them, but never copy the WireGuard Curve25519 peer public key
		// into MASQUE's SPKI TLS pin.
		enrolled.Config = reg.parsed.Config
	}

	peer := enrolled.Config.Peers[0]
	host, port := parseWARPEndpoint(peer.Endpoint.V4, peer.Endpoint.Host, peer.Endpoint.Ports, defaultMASQUEHost, defaultMASQUEPort)
	// MASQUE runs on HTTP/2+HTTP/3 TLS ports (443/4443/8443/80), never WireGuard/IKEv2 ports.
	port = normalizeMASQUEPort(port)
	addrs := extractWARPAddresses(enrolled.Config.Interface.Addresses.V4, enrolled.Config.Interface.Addresses.V6)
	var pinB64 string
	if hadEnrolledPeers {
		cand := normalizeSPKIPinB64(peer.PublicKey)
		if decoded, decErr := base64.StdEncoding.DecodeString(cand); decErr == nil && len(decoded) > 0 && len(decoded) != 32 {
			pinB64 = cand
		}
	}

	return &MASQUEConfig{
		DeviceID:        reg.parsed.ID,
		AccessToken:     reg.parsed.Token,
		PrivateKeyPKCS8: privB64,
		EndpointPinSPKI: pinB64,
		LocalAddresses:  addrs,
		SNI:             defaultMASQUESNI,
		MTU:             1280,
	}, host, port, nil
}

func normalizeSPKIPinB64(raw string) string {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return ""
	}
	if strings.Contains(raw, "BEGIN PUBLIC KEY") {
		if blk, _ := pem.Decode([]byte(raw)); blk != nil && len(blk.Bytes) > 0 {
			return base64.StdEncoding.EncodeToString(blk.Bytes)
		}
	}
	if b, err := base64.StdEncoding.DecodeString(raw); err == nil && len(b) > 0 {
		return base64.StdEncoding.EncodeToString(b)
	}
	return raw
}

// BuildMASQUEShareURI encodes a Cloudflare MASQUE profile as a portable URI.
func BuildMASQUEShareURI(p Profile) string {
	if p.MASQUE == nil || p.Server == "" {
		return p.RawURI
	}
	q := url.Values{}
	if p.MASQUE.DeviceID != "" {
		q.Set("id", p.MASQUE.DeviceID)
	}
	if p.MASQUE.EndpointPinSPKI != "" {
		q.Set("pin", p.MASQUE.EndpointPinSPKI)
	}
	if len(p.MASQUE.LocalAddresses) > 0 {
		q.Set("address", strings.Join(p.MASQUE.LocalAddresses, ","))
	}
	if p.MASQUE.SNI != "" {
		q.Set("sni", normalizeMASQUESNI(p.MASQUE.SNI))
	}
	if p.MASQUE.MTU > 0 {
		q.Set("mtu", strconv.Itoa(int(p.MASQUE.MTU)))
	}
	port := p.Port
	if port <= 0 {
		port = defaultMASQUEPort
	} else if !isLoopbackServer(p.Server) {
		port = normalizeMASQUEPort(port)
	}
	u := &url.URL{
		Scheme:   "warp-masque",
		User:     url.User(p.MASQUE.PrivateKeyPKCS8),
		Host:     net.JoinHostPort(p.Server, strconv.Itoa(port)),
		RawQuery: q.Encode(),
		Fragment: p.Name,
	}
	return u.String()
}

func parseMASQUEURI(raw string) (Profile, error) {
	norm := strings.Replace(raw, "warp-masque://", "masque://", 1)
	u, err := url.Parse(norm)
	if err != nil || u.Hostname() == "" {
		return Profile{}, errors.New("profiles: invalid MASQUE URI")
	}
	priv := ""
	if u.User != nil {
		// u.User.Username() is already unescaped by net/url.Parse for RFC 3986
		// userinfo; do not call url.QueryUnescape or raw '+' turns into ' '.
		priv = u.User.Username()
	}
	if priv == "" {
		return Profile{}, errors.New("profiles: MASQUE URI missing private key")
	}
	q := u.Query()
	addrs := []string{"172.16.0.2/32"}
	if a := q.Get("address"); a != "" {
		addrs = strings.Split(a, ",")
	}
	mtu, _ := strconv.Atoi(q.Get("mtu"))
	if mtu <= 0 {
		mtu = 1280
	}
	sni := normalizeMASQUESNI(q.Get("sni"))
	name := unescapeName(u.Fragment)
	if name == "" {
		name = fmt.Sprintf("MASQUE · %s", u.Hostname())
	}
	server := u.Hostname()
	port := parsePort(u.Port(), defaultMASQUEPort)
	if !isLoopbackServer(server) {
		port = normalizeMASQUEPort(port)
	}
	p := Profile{
		Name:           name,
		Protocol:       ProtoMASQUE,
		Server:         server,
		Port:           port,
		RawURI:         raw,
		TLS:            true,
		SNI:            sni,
		CapabilityNote: "Cloudflare MASQUE HTTP/3 QUIC (RFC 9484 CONNECT-IP)",
		MASQUE: &MASQUEConfig{
			DeviceID:        q.Get("id"),
			PrivateKeyPKCS8: priv,
			EndpointPinSPKI: normalizeSPKIPinB64(q.Get("pin")),
			LocalAddresses:  addrs,
			SNI:             sni,
			MTU:             uint32(mtu),
		},
	}
	p.ComputeID()
	return p, nil
}

func buildMASQUETLSConfig(cfg *MASQUEConfig) (*tls.Config, error) {
	if cfg == nil || strings.TrimSpace(cfg.PrivateKeyPKCS8) == "" {
		return nil, errors.New("profiles: MASQUE config missing P-256 private key")
	}
	privBytes, err := base64.StdEncoding.DecodeString(strings.TrimSpace(cfg.PrivateKeyPKCS8))
	if err != nil {
		return nil, fmt.Errorf("profiles: decode MASQUE private key: %w", err)
	}
	keyAny, err := x509.ParsePKCS8PrivateKey(privBytes)
	if err != nil {
		return nil, fmt.Errorf("profiles: parse MASQUE PKCS8 key: %w", err)
	}
	ecKey, ok := keyAny.(*ecdsa.PrivateKey)
	if !ok {
		return nil, errors.New("profiles: MASQUE key must be ECDSA P-256")
	}

	serial, err := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 62))
	if err != nil {
		return nil, err
	}
	now := time.Now().UTC()
	tmpl := &x509.Certificate{
		SerialNumber: serial,
		Subject:      pkix.Name{CommonName: "IceDragon MASQUE Client"},
		NotBefore:    now.Add(-1 * time.Hour),
		NotAfter:     now.Add(48 * time.Hour),
		KeyUsage:     x509.KeyUsageDigitalSignature,
		ExtKeyUsage:  []x509.ExtKeyUsage{x509.ExtKeyUsageClientAuth},
	}
	certDER, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &ecKey.PublicKey, ecKey)
	if err != nil {
		return nil, fmt.Errorf("profiles: create MASQUE client cert: %w", err)
	}

	var wantPinHash []byte
	if cfg.EndpointPinSPKI != "" {
		pinBytes, err := base64.StdEncoding.DecodeString(normalizeSPKIPinB64(cfg.EndpointPinSPKI))
		if err != nil || len(pinBytes) == 0 {
			return nil, errors.New("profiles: invalid MASQUE endpoint SPKI pin")
		}
		sum := sha256.Sum256(pinBytes)
		wantPinHash = sum[:]
	}

	sni := normalizeMASQUESNI(cfg.SNI)

	return &tls.Config{
		Certificates: []tls.Certificate{{
			Certificate: [][]byte{certDER},
			PrivateKey:  ecKey,
		}},
		ServerName:         sni,
		NextProtos:         []string{"h3"},
		MinVersion:         tls.VersionTLS13,
		InsecureSkipVerify: true, // Pin-verified in VerifyPeerCertificate (custom SNI allowed)
		VerifyPeerCertificate: func(rawCerts [][]byte, _ [][]*x509.Certificate) error {
			if len(rawCerts) == 0 {
				return errors.New("profiles: MASQUE peer presented no certificates")
			}
			cert, err := x509.ParseCertificate(rawCerts[0])
			if err != nil {
				return fmt.Errorf("profiles: parse MASQUE peer cert: %w", err)
			}
			if len(wantPinHash) > 0 {
				gotHash := sha256.Sum256(cert.RawSubjectPublicKeyInfo)
				if subtle.ConstantTimeCompare(gotHash[:], wantPinHash) != 1 {
					return errMASQUESPKIPinMismatch
				}
				return nil
			}
			// Without an explicit SPKI pin, verify against system roots and SNI.
			intermediates := x509.NewCertPool()
			for _, der := range rawCerts[1:] {
				if ic, err := x509.ParseCertificate(der); err == nil {
					intermediates.AddCert(ic)
				}
			}
			_, err = cert.Verify(x509.VerifyOptions{
				DNSName:       sni,
				Intermediates: intermediates,
			})
			if err != nil {
				var uae x509.UnknownAuthorityError
				if errors.As(err, &uae) {
					return fmt.Errorf("profiles: MASQUE peer certificate is untrusted (Cloudflare MASQUE uses a self-signed cert; specify ?pin=<spki>): %w", err)
				}
			}
			return err
		},
	}, nil
}
