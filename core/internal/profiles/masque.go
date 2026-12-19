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
	defaultMASQUESNI  = "consumer-masque.cloudflareclient.com"
)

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
	p256Priv, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return Profile{}, fmt.Errorf("profiles: generate p256 key: %w", err)
	}
	pkcs8DER, err := x509.MarshalPKCS8PrivateKey(p256Priv)
	if err != nil {
		return Profile{}, fmt.Errorf("profiles: marshal p256 private key: %w", err)
	}
	spkiDER, err := x509.MarshalPKIXPublicKey(&p256Priv.PublicKey)
	if err != nil {
		return Profile{}, fmt.Errorf("profiles: marshal p256 public key: %w", err)
	}
	privB64 := base64.StdEncoding.EncodeToString(pkcs8DER)
	pubSPKIB64 := base64.StdEncoding.EncodeToString(spkiDER)

	enrollBody, _ := json.Marshal(cfMasqueEnrollRequest{
		Key:        pubSPKIB64,
		KeyType:    "secp256r1",
		TunnelType: "masque",
		Name:       "IceDragon MASQUE",
	})
	enrollURL := fmt.Sprintf("%s/%s/reg/%s", reg.usedBase, reg.usedVer, reg.parsed.ID)
	enrollCtx, cancel := context.WithTimeout(ctx, 8*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(enrollCtx, http.MethodPatch, enrollURL, bytes.NewReader(enrollBody))
	if err != nil {
		return Profile{}, err
	}
	req.Header.Set("Content-Type", "application/json; charset=UTF-8")
	req.Header.Set("Authorization", "Bearer "+reg.parsed.Token)
	req.Header.Set("CF-Client-Version", "a-6.35-4471")
	req.Header.Set("User-Agent", "WARP for Android")

	c := reg.usedClient
	if c == nil {
		c = client
	}
	if c == nil {
		c = http.DefaultClient
	}
	resp, err := c.Do(req)
	if err != nil {
		return Profile{}, fmt.Errorf("profiles: MASQUE enroll request failed: %w", err)
	}
	defer resp.Body.Close()
	rawResp, _ := io.ReadAll(io.LimitReader(resp.Body, 512*1024))
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return Profile{}, fmt.Errorf("profiles: MASQUE enroll HTTP %d: %s", resp.StatusCode, strings.TrimSpace(string(rawResp)))
	}

	var enrolled cfRegResponse
	if err := json.Unmarshal(rawResp, &enrolled); err != nil {
		return Profile{}, fmt.Errorf("profiles: parse MASQUE enroll response: %w", err)
	}
	if len(enrolled.Config.Peers) == 0 {
		enrolled.Config = reg.parsed.Config
	}

	peer := enrolled.Config.Peers[0]
	host, port := parseWARPEndpoint(peer.Endpoint.V4, peer.Endpoint.Host, peer.Endpoint.Ports, defaultMASQUEHost, defaultMASQUEPort)
	// MASQUE runs on HTTP/3 UDP port 443 rather than WireGuard 2408.
	if port == 2408 || port == 0 {
		port = defaultMASQUEPort
	}
	addrs := extractWARPAddresses(enrolled.Config.Interface.Addresses.V4, enrolled.Config.Interface.Addresses.V6)
	pinB64 := normalizeSPKIPinB64(peer.PublicKey)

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
		CapabilityNote: "Cloudflare MASQUE HTTP/3 QUIC (RFC 9484 CONNECT-IP)",
		MASQUE: &MASQUEConfig{
			DeviceID:        reg.parsed.ID,
			AccessToken:     reg.parsed.Token,
			PrivateKeyPKCS8: privB64,
			EndpointPinSPKI: pinB64,
			LocalAddresses:  addrs,
			SNI:             defaultMASQUESNI,
			MTU:             1280,
		},
	}
	p.RawURI = BuildMASQUEShareURI(p)
	p.ComputeID()
	return p, nil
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
		q.Set("sni", p.MASQUE.SNI)
	}
	if p.MASQUE.MTU > 0 {
		q.Set("mtu", strconv.Itoa(int(p.MASQUE.MTU)))
	}
	port := p.Port
	if port <= 0 {
		port = defaultMASQUEPort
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
		priv, _ = url.QueryUnescape(u.User.Username())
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
	sni := q.Get("sni")
	if sni == "" {
		sni = defaultMASQUESNI
	}
	name := unescapeName(u.Fragment)
	if name == "" {
		name = fmt.Sprintf("MASQUE · %s", u.Hostname())
	}
	p := Profile{
		Name:           name,
		Protocol:       ProtoMASQUE,
		Server:         u.Hostname(),
		Port:           parsePort(u.Port(), defaultMASQUEPort),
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

	sni := cfg.SNI
	if sni == "" {
		sni = defaultMASQUESNI
	}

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
					return errors.New("profiles: MASQUE endpoint SPKI pin mismatch")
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
			return err
		},
	}, nil
}
