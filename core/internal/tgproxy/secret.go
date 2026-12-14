package tgproxy

import (
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"net"
	"net/url"
	"strconv"
	"strings"
	"time"
)

// SecretType identifies the MTProto client-side obfuscation format.
type SecretType string

const (
	// SecretPlain is the legacy 16-byte raw secret (32 hex chars).
	SecretPlain SecretType = "plain"
	// SecretPadded is the 17-byte "dd" + 16-byte random padding secret.
	SecretPadded SecretType = "dd"
	// SecretFakeTLS is the "ee" + 16-byte secret + hex-encoded TLS SNI domain.
	SecretFakeTLS SecretType = "ee"
)

// ParsedSecret holds a decoded MTProto proxy secret.
type ParsedSecret struct {
	Raw       []byte
	Hex       string
	Type      SecretType
	TLSDomain string
}

// DefaultSecretHex is the legacy placeholder "dd" secret (all-zero key) used by
// older configs. Production daemons must replace it via EnsureRealSecret before
// starting listeners or building Telegram deep links.
const DefaultSecretHex = "dd00000000000000000000000000000000"

// IsPlaceholderSecret reports whether input is empty, invalid, or an all-zero
// placeholder key (such as DefaultSecretHex) that Telegram clients or users
// should never receive as a real proxy secret.
func IsPlaceholderSecret(input string) bool {
	s := strings.TrimSpace(input)
	if s == "" || strings.EqualFold(s, DefaultSecretHex) {
		return true
	}
	parsed, err := ParseSecret(s)
	if err != nil {
		return true
	}
	for _, b := range parsed.Raw {
		if b != 0 {
			return false
		}
	}
	return true
}

// EnsureRealSecret returns input unchanged if it is a valid non-placeholder
// MTProto secret; otherwise it generates a fresh cryptographically random
// padded ("dd") secret and reports replaced=true.
func EnsureRealSecret(input string) (secret string, replaced bool, err error) {
	if !IsPlaceholderSecret(input) {
		parsed, parseErr := ParseSecret(input)
		if parseErr == nil {
			return parsed.Hex, false, nil
		}
	}
	gen, err := GenerateSecret(SecretPadded, "")
	if err != nil {
		return "", false, err
	}
	return gen, true, nil
}

// ParseSecret decodes a hex or base64 MTProto secret into its 16-byte key,
// type prefix (plain/dd/ee), and optional FakeTLS SNI domain.
func ParseSecret(input string) (ParsedSecret, error) {
	s := strings.TrimSpace(input)
	if s == "" {
		return ParsedSecret{}, errors.New("tgproxy: empty secret")
	}

	rawBytes, err := decodeSecretBytes(s)
	if err != nil {
		return ParsedSecret{}, err
	}

	switch {
	case len(rawBytes) == 16:
		return ParsedSecret{
			Raw:  rawBytes,
			Hex:  hex.EncodeToString(rawBytes),
			Type: SecretPlain,
		}, nil
	case len(rawBytes) == 17 && rawBytes[0] == 0xdd:
		return ParsedSecret{
			Raw:  rawBytes[1:17],
			Hex:  hex.EncodeToString(rawBytes),
			Type: SecretPadded,
		}, nil
	case len(rawBytes) > 17 && rawBytes[0] == 0xee:
		return ParsedSecret{
			Raw:       rawBytes[1:17],
			Hex:       hex.EncodeToString(rawBytes),
			Type:      SecretFakeTLS,
			TLSDomain: string(rawBytes[17:]),
		}, nil
	default:
		return ParsedSecret{}, fmt.Errorf("tgproxy: unsupported secret length (%d bytes)", len(rawBytes))
	}
}

func decodeSecretBytes(s string) ([]byte, error) {
	lower := strings.ToLower(s)
	if b, err := hex.DecodeString(lower); err == nil {
		return b, nil
	}
	// Accept URL-safe or standard base64 encoded secrets (as used by newer Telegram links).
	for _, enc := range []*base64.Encoding{
		base64.RawURLEncoding,
		base64.URLEncoding,
		base64.RawStdEncoding,
		base64.StdEncoding,
	} {
		if b, err := enc.DecodeString(s); err == nil && len(b) >= 16 {
			return b, nil
		}
	}
	return nil, errors.New("tgproxy: secret must be hex or base64")
}

// GenerateSecret creates a new random MTProto secret of the requested type.
func GenerateSecret(secretType SecretType, tlsDomain string) (string, error) {
	var raw [16]byte
	if _, err := rand.Read(raw[:]); err != nil {
		return "", fmt.Errorf("tgproxy: generate random secret: %w", err)
	}
	switch secretType {
	case SecretPlain:
		return hex.EncodeToString(raw[:]), nil
	case SecretFakeTLS:
		domain := strings.TrimSpace(tlsDomain)
		if domain == "" {
			domain = "google.com"
		}
		out := make([]byte, 0, 1+16+len(domain))
		out = append(out, 0xee)
		out = append(out, raw[:]...)
		out = append(out, []byte(domain)...)
		return hex.EncodeToString(out), nil
	default:
		out := make([]byte, 17)
		out[0] = 0xdd
		copy(out[1:], raw[:])
		return hex.EncodeToString(out), nil
	}
}

func normalizeLinkHost(host string) string {
	h := strings.TrimSpace(host)
	if h == "" || h == "0.0.0.0" || h == "::" || h == "[::]" {
		return "127.0.0.1"
	}
	if ip := net.ParseIP(h); ip != nil && ip.IsUnspecified() {
		return "127.0.0.1"
	}
	return h
}

// BuildTGProxyLink returns a canonical one-tap tg://proxy deep link with
// parameter order server, port, secret (matching Telegram's link spec).
func BuildTGProxyLink(host string, port int, secret string) string {
	host = normalizeLinkHost(host)
	return fmt.Sprintf("tg://proxy?server=%s&port=%d&secret=%s",
		url.QueryEscape(host), port, url.QueryEscape(strings.TrimSpace(secret)))
}

// BuildTMeProxyLink returns an HTTPS https://t.me/proxy link with the same
// canonical server, port, secret parameters for browsers / fallback launch.
func BuildTMeProxyLink(host string, port int, secret string) string {
	host = normalizeLinkHost(host)
	return fmt.Sprintf("https://t.me/proxy?server=%s&port=%d&secret=%s",
		url.QueryEscape(host), port, url.QueryEscape(strings.TrimSpace(secret)))
}

// BuildTGSocksLink returns a canonical one-tap tg://socks deep link.
func BuildTGSocksLink(host string, port int, user, pass string) string {
	host = normalizeLinkHost(host)
	var b strings.Builder
	fmt.Fprintf(&b, "tg://socks?server=%s&port=%d", url.QueryEscape(host), port)
	if user != "" {
		b.WriteString("&user=")
		b.WriteString(url.QueryEscape(user))
	}
	if pass != "" {
		b.WriteString("&pass=")
		b.WriteString(url.QueryEscape(pass))
	}
	return b.String()
}

// PortConflict describes a local TCP port check result.
type PortConflict struct {
	Label    string `json:"label"`
	Host     string `json:"host"`
	Port     int    `json:"port"`
	Occupied bool   `json:"occupied"`
	Protocol string `json:"protocol,omitempty"`
	Detail   string `json:"detail,omitempty"`
}

// CheckPortAvailable probes whether a local TCP host:port is free to bind.
// When occupied, it performs a quick non-blocking probe to identify SOCKS5 or HTTP listeners.
func CheckPortAvailable(label, host string, port int) PortConflict {
	if host == "" {
		host = "127.0.0.1"
	}
	addr := net.JoinHostPort(host, strconv.Itoa(port))
	res := PortConflict{
		Label: label,
		Host:  host,
		Port:  port,
	}
	if port <= 0 || port > 65535 {
		res.Occupied = true
		res.Detail = "invalid port"
		return res
	}
	ln, err := net.Listen("tcp", addr)
	if err == nil {
		_ = ln.Close()
		return res
	}
	res.Occupied = true
	res.Detail = err.Error()
	res.Protocol = detectLocalListenerProtocol(addr)
	return res
}

func detectLocalListenerProtocol(addr string) string {
	c, err := net.DialTimeout("tcp", addr, 250*time.Millisecond)
	if err != nil {
		return "unknown"
	}
	defer c.Close()
	_ = c.SetDeadline(time.Now().Add(300 * time.Millisecond))

	// Send SOCKS5 NO_AUTH greeting: if the listener speaks SOCKS5, it answers 0x05 <method>.
	if _, err := c.Write([]byte{0x05, 0x01, 0x00}); err == nil {
		var buf [4]byte
		if n, _ := c.Read(buf[:]); n >= 2 && buf[0] == 0x05 {
			return "socks5"
		}
	}
	return "tcp_active"
}
