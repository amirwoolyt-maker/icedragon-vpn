// Package windscribe implements multi-account management, server list
// discovery, and IKEv2/WireGuard/OpenVPN credential synchronization for
// Windscribe VPN accounts (Free and Pro) without spoofing device identity.
package windscribe

import (
	"archive/zip"
	"bytes"
	"context"
	"crypto/md5"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"golang.org/x/crypto/curve25519"
	xproxy "golang.org/x/net/proxy"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/egress"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/hellosplit"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/profiles"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/resolver"
)

const (
	DefaultAPIBase        = "https://api.windscribe.com"
	DefaultAssetsBase     = "https://assets.windscribe.com"
	clientAuthSecret      = "952b4412f002315aa50751032fcaab03"
	captchaSignatureToken = "if_you_copy_this_you_might_die_a_painful_death"
	clientPlatform        = "windows"
	clientAppVersion      = "2.26.8"
	clientUserAgent       = "Windscribe/" + clientAppVersion + " (" + clientPlatform + ")"
	desktopSessionTypeID  = "3"
	ProfileSourceTag      = "windscribe"

	ProtocolIKEv2      = "ikev2"
	ProtocolWireGuard  = "wireguard"
	ProtocolOpenVPNUDP = "openvpn_udp"
	ProtocolOpenVPNTCP = "openvpn_tcp"
	ProtocolStealth    = "stealth"
	ProtocolWStunnel   = "wstunnel"
)

var (
	ErrTwoFactorRequired = errors.New("windscribe: two-factor authentication code required")
	ErrInvalidLogin      = errors.New("windscribe: invalid username, password, or session")
	ErrCaptchaRequired   = errors.New("windscribe: human puzzle verification required")
)

// CaptchaChallenge holds Windscribe's official interactive slider CAPTCHA returned
// by POST /AuthToken/login for presentation directly to the human user.
type CaptchaChallenge struct {
	Token      string `json:"token"`
	Background string `json:"background,omitempty"`
	Slider     string `json:"slider,omitempty"`
	Top        int    `json:"top,omitempty"`
	AsciiArt   string `json:"ascii_art,omitempty"`
	Type       string `json:"type,omitempty"`
}

// CaptchaError carries a human puzzle challenge required by Windscribe before /Session.
type CaptchaError struct {
	Challenge CaptchaChallenge
	Message   string
}

func (e *CaptchaError) Error() string {
	if e.Message != "" {
		return e.Message
	}
	return ErrCaptchaRequired.Error()
}

func (e *CaptchaError) Unwrap() error { return ErrCaptchaRequired }

// LoginInput captures Windscribe sign-in credentials, optional SessionAuthHash,
// optional 2FA code, and optional user-solved interactive CAPTCHA fields.
type LoginInput struct {
	Username        string
	Password        string
	TwoFA           string
	Label           string
	SessionAuthHash string
	CaptchaToken    string
	CaptchaSolution string
	CaptchaTrailX   []float64
	CaptchaTrailY   []float64
}

// NormalizeProtocol maps user/API strings to canonical Windscribe protocol modes,
// defaulting to IKEv2 (UDP 500).
func NormalizeProtocol(raw string) string {
	switch strings.ToLower(strings.TrimSpace(raw)) {
	case "", "ikev2", "ike", "ipsec":
		return ProtocolIKEv2
	case "wireguard", "wg":
		return ProtocolWireGuard
	case "openvpn_udp", "udp", "openvpn":
		return ProtocolOpenVPNUDP
	case "openvpn_tcp", "tcp":
		return ProtocolOpenVPNTCP
	case "stealth", "stunnel":
		return ProtocolStealth
	case "wstunnel", "ws_tunnel", "ws":
		return ProtocolWStunnel
	default:
		return ProtocolIKEv2
	}
}

// DefaultPortForProtocol returns Windscribe's canonical port for a protocol mode.
func DefaultPortForProtocol(proto string) int {
	switch NormalizeProtocol(proto) {
	case ProtocolIKEv2:
		return 500
	case ProtocolWireGuard, ProtocolOpenVPNUDP, ProtocolOpenVPNTCP, ProtocolStealth, ProtocolWStunnel:
		return 443
	default:
		return 500
	}
}

// ValidPortsForProtocol returns Windscribe's official supported port list for
// the given protocol mode matching Windscribe's PortMap API.
func ValidPortsForProtocol(proto string) []int {
	switch NormalizeProtocol(proto) {
	case ProtocolIKEv2:
		return []int{500}
	case ProtocolWireGuard:
		return []int{443, 80, 53, 123, 1194, 65142}
	case ProtocolOpenVPNUDP:
		return []int{443, 80, 53, 123, 1194, 54783}
	case ProtocolOpenVPNTCP:
		return []int{443, 587, 21, 22, 80, 123, 143, 3306, 8080, 54783, 1194}
	case ProtocolStealth:
		return []int{443, 587, 21, 22, 80, 123, 143, 3306, 8080, 54783, 8443}
	case ProtocolWStunnel:
		return []int{443}
	default:
		return []int{500}
	}
}

// NormalizePortForProtocol validates port against Windscribe's official port
// list for proto, falling back to DefaultPortForProtocol(proto) if invalid.
func NormalizePortForProtocol(proto string, port int) int {
	for _, valid := range ValidPortsForProtocol(proto) {
		if port == valid {
			return port
		}
	}
	return DefaultPortForProtocol(proto)
}

// flexBool unmarshals JSON flags that Windscribe may encode as 0/1, bool, or "0"/"1"/"true".
type flexBool bool

func (b *flexBool) UnmarshalJSON(data []byte) error {
	s := strings.TrimSpace(string(data))
	if s == "" || s == "null" {
		*b = false
		return nil
	}
	if s == "true" {
		*b = true
		return nil
	}
	if s == "false" {
		*b = false
		return nil
	}
	if strings.HasPrefix(s, `"`) && strings.HasSuffix(s, `"`) {
		unq, err := strconv.Unquote(s)
		if err != nil {
			*b = false
			return nil
		}
		switch strings.ToLower(strings.TrimSpace(unq)) {
		case "1", "true", "yes":
			*b = true
		default:
			*b = false
		}
		return nil
	}
	if n, err := strconv.Atoi(s); err == nil {
		*b = n != 0
		return nil
	}
	if f, err := strconv.ParseFloat(s, 64); err == nil {
		*b = f != 0
		return nil
	}
	return nil
}

// ServerNode describes a Windscribe datacenter host returned by /serverlist/mob-v2.
type ServerNode struct {
	Hostname    string `json:"hostname"`
	DNSHostname string `json:"dns_hostname,omitempty"`
	WGEndpoint  string `json:"wg_endpoint,omitempty"`
	OVPNX509    string `json:"ovpn_x509,omitempty"`
	IP          string `json:"ip,omitempty"`
	IP2         string `json:"ip2,omitempty"`
	IP3         string `json:"ip3,omitempty"`
	Group       string `json:"group,omitempty"`
	City        string `json:"city,omitempty"`
	Nick        string `json:"nick,omitempty"`
	Country     string `json:"country_code"`
	Location    string `json:"location"`
	ProOnly     bool   `json:"pro_only,omitempty"`
	P2P         bool   `json:"p2p,omitempty"`
	WGPubKey    string `json:"wg_pubkey,omitempty"`
	WGPort      int    `json:"wg_port,omitempty"`
}

// ikeRemoteHostname returns the official per-server DNS hostname for Windscribe
// IKEv2 responders (`node.hostname`, e.g. `us-east-188.whiskergalaxy.com`), falling
// back to group-level `dns_hostname` or `-ike`-suffixed `ovpn_x509`
// (`mia-206.windscribe.com` -> `mia-206-ike.windscribe.com`), and NEVER using
// the generic region-level `loc.dns_hostname` (`us-east.windscribe.com`).
func ikeRemoteHostname(node ServerNode) string {
	host := strings.TrimSpace(node.Hostname)
	if host != "" {
		if _, err := netip.ParseAddr(host); err == nil {
			return host
		}
		lowerHost := strings.ToLower(host)
		if !strings.HasSuffix(lowerHost, ".whiskergalaxy.com") {
			if dot := strings.IndexByte(host, '.'); dot > 0 {
				label := host[:dot]
				rest := host[dot:]
				lowerLabel := strings.ToLower(label)
				if !strings.HasSuffix(lowerLabel, "-ike") && isCityNodeLabel(lowerLabel) {
					return label + "-ike" + rest
				}
			}
		}
		return host
	}
	if dns := strings.TrimSpace(node.DNSHostname); dns != "" {
		return dns
	}
	ovpn := strings.TrimSpace(node.OVPNX509)
	if ovpn == "" {
		return ""
	}
	if dot := strings.IndexByte(ovpn, '.'); dot > 0 {
		label := ovpn[:dot]
		rest := ovpn[dot:]
		lowerLabel := strings.ToLower(label)
		if !strings.HasSuffix(lowerLabel, "-ike") && isCityNodeLabel(lowerLabel) {
			return label + "-ike" + rest
		}
	}
	return ovpn
}

// isCityNodeLabel matches Windscribe node labels such as "osl-169" or "fra-12"
// (3 ASCII letters, '-', digits), distinguishing them from location DNS labels
// such as "no-016" or "us-central".
func isCityNodeLabel(label string) bool {
	dash := strings.IndexByte(label, '-')
	if dash != 3 || dash+1 >= len(label) {
		return false
	}
	for i := 0; i < 3; i++ {
		if label[i] < 'a' || label[i] > 'z' {
			return false
		}
	}
	for i := dash + 1; i < len(label); i++ {
		if label[i] < '0' || label[i] > '9' {
			return false
		}
	}
	return true
}

// Account holds a user's saved Windscribe account synced via official Windscribe API.
type Account struct {
	ID              string            `json:"id"`
	Username        string            `json:"username"`
	Label           string            `json:"label,omitempty"`
	SessionAuthHash string            `json:"session_auth_hash,omitempty"`
	IsPremium       bool              `json:"is_premium,omitempty"`
	Status          int               `json:"status,omitempty"` // 1=OK, 2=OutOfData, 3=Disabled
	TrafficUsed     int64             `json:"traffic_used,omitempty"`
	TrafficMax      int64             `json:"traffic_max,omitempty"` // -1 for unlimited Pro
	ResetDate       string            `json:"reset_date,omitempty"`
	LocHash         string            `json:"loc_hash,omitempty"`
	WGPrivateKey            string            `json:"wg_private_key,omitempty"`
	WGPublicKey             string            `json:"wg_public_key,omitempty"`
	WGPresharedKey          string            `json:"wg_preshared_key,omitempty"`
	WGAllowedIPs            []string          `json:"wg_allowed_ips,omitempty"`
	WGConfigUpdatedAt       time.Time         `json:"wg_config_updated_at,omitzero"`
	OVPNUsername            string            `json:"ovpn_username,omitempty"`
	OVPNPassword            string            `json:"ovpn_password,omitempty"`
	OVPNCA                  string            `json:"ovpn_ca,omitempty"`
	OVPNTLSAuth             string            `json:"ovpn_tls_auth,omitempty"`
	OVPNTLSAuthType         string            `json:"ovpn_tls_auth_type,omitempty"`
	OVPNKeyDir              string            `json:"ovpn_key_dir,omitempty"`
	OVPNAuth                string            `json:"ovpn_auth,omitempty"`
	OVPNCipher              string            `json:"ovpn_cipher,omitempty"`
	OVPNDataCiphers         []string          `json:"ovpn_data_ciphers,omitempty"`
	OVPNDataCiphersFallback string            `json:"ovpn_data_ciphers_fallback,omitempty"`
	IKEv2Username   string            `json:"ikev2_username,omitempty"`
	IKEv2Password   string            `json:"ikev2_password,omitempty"`
	ManualProfile   *profiles.Profile `json:"manual_profile,omitempty"`
	Nodes           []ServerNode      `json:"nodes,omitempty"`
	Source          string            `json:"source,omitempty"` // "api" | "manual"
	AddedAt         time.Time         `json:"added_at,omitzero"`
	LastCheckedAt   time.Time         `json:"last_checked_at,omitzero"`
	LastError       string            `json:"last_error,omitempty"`
}

// DisplayName returns the friendly label or username for display.
func (a Account) DisplayName() string {
	if s := strings.TrimSpace(a.Label); s != "" {
		return s
	}
	if s := strings.TrimSpace(a.Username); s != "" {
		return s
	}
	return a.ID
}

// Client interacts with the Windscribe REST API using official desktop/wsnet conventions.
type Client struct {
	APIBase    string
	AssetsBase string
	HTTP       *http.Client
	Now        func() time.Time
	httpMu     sync.Mutex
}

// NewClient constructs a Windscribe API client backed by the IceDragon DoH resolver,
// TLS HelloSplit Record fragmentation, and dialer.
func NewClient() *Client {
	return NewClientWithProxy("")
}

// NewClientWithProxy constructs a Windscribe API client that uses an active local
// SOCKS5 tunnel proxy (if provided) and falls back to DoH + HelloSplit Record fragmentation.
func NewClientWithProxy(socksProxyAddr string) *Client {
	return NewClientWithProxyAuth(socksProxyAddr, "", "")
}

// NewClientWithProxyAuth constructs a Windscribe API client that uses an authenticated
// local SOCKS5 tunnel proxy (if provided) and falls back to DoH + HelloSplit Record fragmentation.
func NewClientWithProxyAuth(socksProxyAddr, user, password string) *Client {
	var tunnelDialer xproxy.ContextDialer
	if addr := strings.TrimSpace(socksProxyAddr); addr != "" {
		var auth *xproxy.Auth
		if user != "" || password != "" {
			auth = &xproxy.Auth{User: user, Password: password}
		}
		if pd, err := xproxy.SOCKS5("tcp", addr, auth, xproxy.Direct); err == nil {
			if cd, ok := pd.(xproxy.ContextDialer); ok {
				tunnelDialer = cd
			}
		}
	}
	return &Client{
		APIBase:    DefaultAPIBase,
		AssetsBase: DefaultAssetsBase,
		HTTP: &http.Client{
			Timeout: 35 * time.Second,
			Transport: &http.Transport{
				DialContext: func(ctx context.Context, network, addr string) (net.Conn, error) {
					capTimeout := func(want time.Duration) time.Duration {
						if dl, ok := ctx.Deadline(); ok {
							if rem := time.Until(dl); rem > 0 && rem < want {
								return rem
							}
						}
						return want
					}
					if tunnelDialer != nil {
						tctx, tcancel := context.WithTimeout(ctx, capTimeout(12*time.Second))
						conn, err := tunnelDialer.DialContext(tctx, network, addr)
						tcancel()
						if err == nil {
							return conn, nil
						}
						if ctx.Err() != nil {
							return nil, ctx.Err()
						}
					}
					if ctx.Err() != nil {
						return nil, ctx.Err()
					}
					if conn, err := resolver.DialWithin(ctx, capTimeout(12*time.Second), network, addr); err == nil {
						return hellosplit.WrapWithMode(conn, hellosplit.Record), nil
					}
					if ctx.Err() != nil {
						return nil, ctx.Err()
					}
					directDialer := egress.ClientDialer(capTimeout(12 * time.Second))
					conn, err := directDialer.DialContext(ctx, network, addr)
					if err != nil {
						return nil, err
					}
					return hellosplit.WrapWithMode(conn, hellosplit.Record), nil
				},
			},
		},
		Now: time.Now,
	}
}

func (c *Client) apiBase() string {
	if strings.TrimSpace(c.APIBase) != "" {
		return strings.TrimRight(c.APIBase, "/")
	}
	return DefaultAPIBase
}

func (c *Client) assetsBase() string {
	if strings.TrimSpace(c.AssetsBase) != "" {
		return strings.TrimRight(c.AssetsBase, "/")
	}
	return DefaultAssetsBase
}

func (c *Client) client() *http.Client {
	c.httpMu.Lock()
	defer c.httpMu.Unlock()
	if c.HTTP != nil {
		return c.HTTP
	}
	c.HTTP = NewClient().HTTP
	return c.HTTP
}

func (c *Client) now() time.Time {
	if c.Now != nil {
		return c.Now()
	}
	return time.Now()
}

func authParams(ts int64) url.Values {
	tsStr := strconv.FormatInt(ts, 10)
	sum := md5.Sum([]byte(clientAuthSecret + tsStr))
	v := url.Values{}
	v.Set("time", tsStr)
	v.Set("client_auth_hash", hex.EncodeToString(sum[:]))
	v.Set("platform", clientPlatform)
	v.Set("app_version", clientAppVersion)
	return v
}

type apiEnvelope struct {
	Data             json.RawMessage `json:"data"`
	ErrorCode        int             `json:"errorCode"`
	ErrorMessage     string          `json:"errorMessage"`
	ErrorDescription string          `json:"errorDescription"`
}

func (c *Client) doRaw(ctx context.Context, method, fullURL string, form url.Values, bearer string) ([]byte, int, error) {
	var body io.Reader
	if method != http.MethodGet && form != nil {
		body = strings.NewReader(form.Encode())
	} else if method == http.MethodGet && len(form) > 0 {
		sep := "?"
		if strings.Contains(fullURL, "?") {
			sep = "&"
		}
		fullURL += sep + form.Encode()
	}
	req, err := http.NewRequestWithContext(ctx, method, fullURL, body)
	if err != nil {
		return nil, 0, err
	}
	req.Header.Set("User-Agent", clientUserAgent)
	if b := strings.TrimSpace(bearer); b != "" {
		req.Header.Set("Authorization", "Bearer "+b)
	}
	if method != http.MethodGet {
		req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	}
	resp, err := c.client().Do(req)
	if err != nil {
		return nil, 0, err
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 4*1024*1024))
	return raw, resp.StatusCode, err
}

func (c *Client) doForm(ctx context.Context, method, fullURL string, form url.Values, bearer string) (json.RawMessage, error) {
	raw, statusCode, err := c.doRaw(ctx, method, fullURL, form, bearer)
	if err != nil {
		return nil, err
	}
	var env apiEnvelope
	if err := json.Unmarshal(raw, &env); err != nil {
		if statusCode >= 400 {
			return nil, fmt.Errorf("windscribe: HTTP %d: %s", statusCode, strings.TrimSpace(string(raw)))
		}
		return nil, fmt.Errorf("windscribe: invalid JSON response: %w", err)
	}
	if env.ErrorCode != 0 || strings.TrimSpace(env.ErrorMessage) != "" {
		switch env.ErrorCode {
		case 1340, 1341:
			return nil, ErrTwoFactorRequired
		case 701, 702, 703, 704:
			return nil, fmt.Errorf("%w (%s)", ErrInvalidLogin, env.ErrorMessage)
		default:
			msg := env.ErrorMessage
			if env.ErrorDescription != "" && !strings.EqualFold(env.ErrorDescription, msg) {
				if msg != "" {
					msg += " — " + env.ErrorDescription
				} else {
					msg = env.ErrorDescription
				}
			}
			if msg == "" {
				msg = fmt.Sprintf("error code %d", env.ErrorCode)
			}
			return nil, fmt.Errorf("windscribe: %s", msg)
		}
	}
	if statusCode >= 400 {
		return nil, fmt.Errorf("windscribe: HTTP %d", statusCode)
	}
	return env.Data, nil
}

type authTokenData struct {
	Token   string `json:"token"`
	Captcha *struct {
		Background string `json:"background"`
		Slider     string `json:"slider"`
		Top        int    `json:"top"`
		Type       string `json:"type"`
		AsciiArt   string `json:"ascii_art"`
	} `json:"captcha"`
}

func (c *Client) requestLoginAuthToken(ctx context.Context, username string) (string, *CaptchaChallenge, error) {
	form := authParams(c.now().Unix())
	form.Set("username", strings.TrimSpace(username))
	raw, statusCode, err := c.doRaw(ctx, http.MethodPost, c.apiBase()+"/AuthToken/login", form, "")
	if err != nil {
		return "", nil, err
	}
	// Legacy/test mock servers that only mock /Session return 404 for /AuthToken/login.
	if statusCode == http.StatusNotFound {
		return "", nil, nil
	}
	var env apiEnvelope
	if err := json.Unmarshal(raw, &env); err != nil {
		if statusCode >= 400 {
			return "", nil, fmt.Errorf("windscribe: AuthToken HTTP %d", statusCode)
		}
		return "", nil, err
	}
	if env.ErrorCode != 0 {
		msg := env.ErrorMessage
		if env.ErrorDescription != "" && msg != env.ErrorDescription {
			msg += " — " + env.ErrorDescription
		}
		return "", nil, fmt.Errorf("windscribe: %s", fallbackStr(msg, fmt.Sprintf("error %d", env.ErrorCode)))
	}
	var atd authTokenData
	if err := json.Unmarshal(env.Data, &atd); err != nil {
		return "", nil, fmt.Errorf("windscribe: parse AuthToken: %w", err)
	}
	if atd.Captcha != nil {
		return "", &CaptchaChallenge{
			Token:      atd.Token,
			Background: atd.Captcha.Background,
			Slider:     atd.Captcha.Slider,
			Top:        atd.Captcha.Top,
			AsciiArt:   atd.Captcha.AsciiArt,
			Type:       atd.Captcha.Type,
		}, nil
	}
	return atd.Token, nil, nil
}

type sessionData struct {
	SessionAuthHash string   `json:"session_auth_hash"`
	Username        string   `json:"username"`
	IsPremium       flexBool `json:"is_premium"`
	Status          int      `json:"status"`
	TrafficUsed     int64    `json:"traffic_used"`
	TrafficMax      int64    `json:"traffic_max"`
	LastReset       string   `json:"last_reset"`
	LocHash         string   `json:"loc_hash"`
	OurIP           int      `json:"our_ip"`
}

// Login authenticates an existing Windscribe account, refreshes its WireGuard/OVPN/IKEv2
// credentials, and loads the live server catalog (filtering out locked Pro nodes on Free accounts).
func (c *Client) Login(ctx context.Context, username, password, twoFA, label string) (Account, error) {
	return c.LoginWithOptions(ctx, LoginInput{
		Username: username,
		Password: password,
		TwoFA:    twoFA,
		Label:    label,
	})
}

func sanitizeSessionHash(raw string) string {
	s := strings.TrimSpace(raw)
	s = strings.Trim(s, "\"'")
	for _, prefix := range []string{"ws_session_auth_hash=", "session_auth_hash="} {
		if len(s) >= len(prefix) && strings.EqualFold(s[:len(prefix)], prefix) {
			s = strings.TrimSpace(s[len(prefix):])
		}
	}
	if i := strings.IndexByte(s, ';'); i >= 0 {
		s = strings.TrimSpace(s[:i])
	}
	return strings.Trim(s, "\"'")
}

// LoginWithOptions authenticates a Windscribe account via username/password
// (+ optional human slider CAPTCHA solution from AuthToken/login) OR directly via
// an active Windscribe session_auth_hash.
func (c *Client) LoginWithOptions(ctx context.Context, in LoginInput) (Account, error) {
	if tok := sanitizeSessionHash(in.SessionAuthHash); tok != "" {
		acc := Account{
			ID:              "ws_" + randomID(),
			Username:        fallbackStr(in.Username, "Windscribe"),
			Label:           strings.TrimSpace(in.Label),
			SessionAuthHash: tok,
			Source:          "api",
			AddedAt:         c.now(),
			LastCheckedAt:   c.now(),
		}
		if err := c.RefreshAccount(ctx, &acc); err != nil {
			return Account{}, err
		}
		return acc, nil
	}

	u := strings.TrimSpace(in.Username)
	p := in.Password
	if u == "" || strings.TrimSpace(p) == "" {
		return Account{}, errors.New("windscribe: username and password are required")
	}

	secureToken := strings.TrimSpace(in.CaptchaToken)
	if secureToken == "" {
		tok, challenge, err := c.requestLoginAuthToken(ctx, u)
		if err != nil {
			return Account{}, err
		}
		if challenge != nil {
			return Account{}, &CaptchaError{
				Challenge: *challenge,
				Message:   "تایید امنیتی ویندسکرایب لازم است: قطعه پازل را روی تصویر به جای درست بکشید",
			}
		}
		secureToken = tok
	}

	form := authParams(c.now().Unix())
	form.Set("username", u)
	form.Set("password", p)
	form.Set("session_type_id", desktopSessionTypeID)
	if code := strings.TrimSpace(in.TwoFA); code != "" {
		form.Set("2fa_code", code)
	}
	if secureToken != "" {
		sig := sha256.Sum256([]byte(secureToken + captchaSignatureToken))
		form.Set("secure_token", secureToken)
		form.Set("secure_token_sig", hex.EncodeToString(sig[:]))
		if sol := strings.TrimSpace(in.CaptchaSolution); sol != "" {
			form.Set("captcha_solution", sol)
		}
		for i, x := range in.CaptchaTrailX {
			form.Set(fmt.Sprintf("captcha_trail[x][%d]", i), fmt.Sprintf("%.3f", x))
		}
		for i, y := range in.CaptchaTrailY {
			form.Set(fmt.Sprintf("captcha_trail[y][%d]", i), fmt.Sprintf("%.3f", y))
		}
	}

	raw, err := c.doForm(ctx, http.MethodPost, c.apiBase()+"/Session", form, "")
	if err != nil {
		return Account{}, err
	}
	var sd sessionData
	if err := json.Unmarshal(raw, &sd); err != nil {
		return Account{}, fmt.Errorf("windscribe: parse session: %w", err)
	}
	if strings.TrimSpace(sd.SessionAuthHash) == "" {
		return Account{}, errors.New("windscribe: empty session_auth_hash")
	}
	acc := Account{
		ID:              "ws_" + randomID(),
		Username:        fallbackStr(sd.Username, u),
		Label:           strings.TrimSpace(in.Label),
		SessionAuthHash: sd.SessionAuthHash,
		IsPremium:       bool(sd.IsPremium),
		Status:          sd.Status,
		TrafficUsed:     sd.TrafficUsed,
		TrafficMax:      sd.TrafficMax,
		ResetDate:       sd.LastReset,
		LocHash:         sd.LocHash,
		Source:          "api",
		AddedAt:         c.now(),
		LastCheckedAt:   c.now(),
	}
	if err := c.RefreshAccount(ctx, &acc); err != nil {
		return Account{}, err
	}
	return acc, nil
}

// RefreshAccount refreshes session usage/tier, fetches unlocked server locations
// for this account's tier, and provisions WireGuard, IKEv2, and OpenVPN credentials.
func (c *Client) RefreshAccount(ctx context.Context, acc *Account) error {
	if acc == nil {
		return errors.New("windscribe: nil account")
	}
	if strings.TrimSpace(acc.SessionAuthHash) == "" {
		return nil // legacy manual-config account has no remote session token
	}
	q := authParams(c.now().Unix())
	q.Set("session_auth_hash", acc.SessionAuthHash)
	raw, err := c.doForm(ctx, http.MethodGet, c.apiBase()+"/Session", q, acc.SessionAuthHash)
	if err != nil {
		acc.LastError = err.Error()
		acc.LastCheckedAt = c.now()
		return err
	}
	var sd sessionData
	if err := json.Unmarshal(raw, &sd); err != nil {
		parseErr := fmt.Errorf("windscribe: parse session: %w", err)
		acc.LastError = parseErr.Error()
		acc.LastCheckedAt = c.now()
		return parseErr
	}
	if strings.TrimSpace(sd.SessionAuthHash) != "" {
		acc.SessionAuthHash = strings.TrimSpace(sd.SessionAuthHash)
	}
	acc.Username = fallbackStr(sd.Username, acc.Username)
	acc.IsPremium = bool(sd.IsPremium)
	acc.Status = sd.Status
	acc.TrafficUsed = sd.TrafficUsed
	acc.TrafficMax = sd.TrafficMax
	if sd.LastReset != "" {
		acc.ResetDate = sd.LastReset
	}
	if sd.LocHash != "" {
		acc.LocHash = sd.LocHash
	}
	var firstSubErr string
	if nodes, locErr := c.FetchLocations(ctx, acc.LocHash, acc.IsPremium); locErr == nil && len(nodes) > 0 {
		acc.Nodes = nodes
	} else if locErr != nil && firstSubErr == "" {
		firstSubErr = locErr.Error()
	} else if locErr == nil && len(nodes) == 0 && len(acc.Nodes) == 0 && firstSubErr == "" {
		firstSubErr = "windscribe: server list returned no unlocked servers"
	}
	if !acc.IsPremium && len(acc.Nodes) > 0 {
		filtered := make([]ServerNode, 0, len(acc.Nodes))
		for _, n := range acc.Nodes {
			if !n.ProOnly {
				filtered = append(filtered, n)
			}
		}
		acc.Nodes = filtered
	}
	if wgErr := c.EnsureWireGuardConfig(ctx, acc); wgErr != nil && firstSubErr == "" {
		firstSubErr = wgErr.Error()
	}
	if err := c.EnsureProtocolCredentials(ctx, acc); err != nil && firstSubErr == "" {
		firstSubErr = err.Error()
	}
	hasWG := acc.WGPrivateKey != "" && len(acc.WGAllowedIPs) > 0
	hasIKEv2 := strings.TrimSpace(acc.IKEv2Username) != "" && strings.TrimSpace(acc.IKEv2Password) != ""
	hasOVPN := strings.TrimSpace(acc.OVPNCA) != "" && strings.TrimSpace(acc.OVPNPassword) != ""
	if len(acc.Nodes) > 0 && (firstSubErr == "" || hasWG || hasIKEv2 || hasOVPN) {
		acc.LastError = ""
	} else {
		acc.LastError = firstSubErr
	}
	acc.LastCheckedAt = c.now()
	if len(acc.Nodes) == 0 && firstSubErr != "" {
		return errors.New(firstSubErr)
	}
	if len(acc.Nodes) == 0 {
		err := errors.New("windscribe: server list returned no unlocked servers")
		acc.LastError = err.Error()
		return err
	}
	if !hasWG && !hasIKEv2 && !hasOVPN && firstSubErr != "" {
		return errors.New(firstSubErr)
	}
	return nil
}

// EnsureProtocolCredentials populates OpenVPN & IKEv2 credentials and base
// OpenVPN TLS material from Windscribe's official /ServerCredentials & /ServerConfigs APIs.
func (c *Client) EnsureProtocolCredentials(ctx context.Context, acc *Account) error {
	if acc == nil || strings.TrimSpace(acc.SessionAuthHash) == "" {
		return nil
	}
	var firstErr error
	if acc.OVPNUsername == "" || acc.OVPNPassword == "" {
		if u, p, err := c.fetchServerCreds(ctx, acc.SessionAuthHash, "openvpn"); err == nil {
			acc.OVPNUsername = u
			acc.OVPNPassword = p
		} else if firstErr == nil {
			firstErr = err
		}
	}
	if acc.IKEv2Username == "" || acc.IKEv2Password == "" {
		if u, p, err := c.fetchServerCreds(ctx, acc.SessionAuthHash, "ikev2"); err == nil {
			acc.IKEv2Username = u
			acc.IKEv2Password = p
		} else if firstErr == nil {
			firstErr = err
		}
	}
	if acc.OVPNCA == "" {
		if err := c.fetchOVPNTemplate(ctx, acc); err != nil && firstErr == nil {
			firstErr = err
		}
	}
	return firstErr
}

func (c *Client) fetchServerCreds(ctx context.Context, bearer, protoType string) (string, string, error) {
	q := authParams(c.now().Unix())
	q.Set("session_auth_hash", bearer)
	q.Set("type", protoType)
	raw, err := c.doForm(ctx, http.MethodGet, c.apiBase()+"/ServerCredentials", q, bearer)
	if err != nil {
		return "", "", err
	}
	var resp struct {
		Username string `json:"username"`
		Password string `json:"password"`
	}
	if err := json.Unmarshal(raw, &resp); err != nil {
		return "", "", err
	}
	decodeB64 := func(s string) string {
		s = strings.TrimSpace(s)
		if b, err := base64.StdEncoding.DecodeString(s); err == nil && len(b) > 0 {
			return string(b)
		}
		return s
	}
	return decodeB64(resp.Username), decodeB64(resp.Password), nil
}

// extractOVPNTemplateText unwraps Windscribe /ServerConfigs responses whether
// returned as raw .ovpn text, a template lacking `remote`/`dev`/`proto`,
// base64-encoded text, a ZIP archive, or a JSON envelope (`data.config`, etc.).
func extractOVPNTemplateText(raw []byte) (string, error) {
	trimmed := bytes.TrimSpace(bytes.TrimPrefix(raw, []byte("\xef\xbb\xbf")))
	if len(trimmed) == 0 {
		return "", errors.New("windscribe: /ServerConfigs returned empty body")
	}
	// 1. ZIP archive (PK\x03\x04) containing .ovpn file(s).
	if len(trimmed) >= 4 && bytes.Equal(trimmed[:4], []byte{'P', 'K', 0x03, 0x04}) {
		zr, err := zip.NewReader(bytes.NewReader(trimmed), int64(len(trimmed)))
		if err != nil {
			return "", fmt.Errorf("windscribe: invalid /ServerConfigs zip: %w", err)
		}
		for _, f := range zr.File {
			if f.FileInfo().IsDir() {
				continue
			}
			rc, err := f.Open()
			if err != nil {
				continue
			}
			data, rerr := io.ReadAll(io.LimitReader(rc, 2*1024*1024))
			_ = rc.Close()
			if rerr == nil && len(bytes.TrimSpace(data)) > 0 {
				if strings.HasSuffix(strings.ToLower(f.Name), ".ovpn") || bytes.Contains(bytes.ToLower(data), []byte("<ca>")) {
					return string(data), nil
				}
			}
		}
		return "", errors.New("windscribe: /ServerConfigs zip contained no OpenVPN template")
	}
	// 2. JSON envelope (`{"data": {"config": ...}}`, `{"data": "..."}`, or API error).
	if trimmed[0] == '{' {
		var env apiEnvelope
		if err := json.Unmarshal(trimmed, &env); err == nil {
			if env.ErrorCode != 0 || strings.TrimSpace(env.ErrorMessage) != "" {
				msg := fallbackStr(env.ErrorMessage, env.ErrorDescription)
				if msg == "" {
					msg = fmt.Sprintf("error %d", env.ErrorCode)
				}
				return "", fmt.Errorf("windscribe: /ServerConfigs: %s", msg)
			}
			var strData string
			if len(env.Data) > 0 && json.Unmarshal(env.Data, &strData) == nil && strings.TrimSpace(strData) != "" {
				return unwrapBase64IfNeeded(strings.TrimSpace(strData)), nil
			}
			var objData struct {
				Config string `json:"config"`
				OVPN   string `json:"ovpn"`
				Data   string `json:"data"`
			}
			if len(env.Data) > 0 && json.Unmarshal(env.Data, &objData) == nil {
				for _, cand := range []string{objData.Config, objData.OVPN, objData.Data} {
					if s := strings.TrimSpace(cand); s != "" {
						return unwrapBase64IfNeeded(s), nil
					}
				}
			}
		}
	}
	// 3. Plain or base64-encoded OpenVPN text.
	return unwrapBase64IfNeeded(string(trimmed)), nil
}

func unwrapBase64IfNeeded(s string) string {
	lower := strings.ToLower(s)
	if strings.Contains(lower, "<ca>") || strings.Contains(lower, "-----begin certificate-----") || strings.Contains(lower, "dev tun") || strings.Contains(lower, "remote ") {
		return s
	}
	compact := strings.Map(func(r rune) rune {
		if r == ' ' || r == '\n' || r == '\r' || r == '\t' {
			return -1
		}
		return r
	}, s)
	for _, enc := range []*base64.Encoding{base64.StdEncoding, base64.RawStdEncoding, base64.URLEncoding, base64.RawURLEncoding} {
		if b, err := enc.DecodeString(compact); err == nil && len(b) > 0 {
			dl := strings.ToLower(string(b))
			if strings.Contains(dl, "<ca>") || strings.Contains(dl, "-----begin certificate-----") || strings.Contains(dl, "dev tun") || strings.Contains(dl, "remote ") {
				return string(b)
			}
		}
	}
	return s
}

func (c *Client) fetchOVPNTemplate(ctx context.Context, acc *Account) error {
	q := authParams(c.now().Unix())
	q.Set("session_auth_hash", acc.SessionAuthHash)
	q.Set("ovpn_version", "2.5")
	raw, statusCode, err := c.doRaw(ctx, http.MethodGet, c.apiBase()+"/ServerConfigs", q, acc.SessionAuthHash)
	if err != nil {
		return err
	}
	if statusCode >= 400 {
		return fmt.Errorf("windscribe: /ServerConfigs returned HTTP %d", statusCode)
	}
	text, err := extractOVPNTemplateText(raw)
	if err != nil {
		return err
	}
	list, err := profiles.ParseInput(text)
	if err != nil {
		// /ServerConfigs omits `remote`, `dev`, or `proto` in template responses.
		list, err = profiles.ParseInput("client\ndev tun\nproto udp\nremote windscribe.invalid 443 udp\n" + text)
	}
	if err != nil {
		preview := strings.TrimSpace(text)
		if len(preview) > 80 {
			preview = preview[:80] + "..."
		}
		preview = strings.ReplaceAll(strings.ReplaceAll(preview, "\r", " "), "\n", " ")
		return fmt.Errorf("windscribe: unrecognized /ServerConfigs template (len=%d, start=%q)", len(raw), preview)
	}
	if len(list) == 0 || list[0].OpenVPN == nil {
		return errors.New("windscribe: /ServerConfigs did not contain an OpenVPN profile")
	}
	ov := list[0].OpenVPN
	acc.OVPNCA = ov.CA
	acc.OVPNTLSAuth = ov.TLSAuth
	acc.OVPNTLSAuthType = ov.TLSAuthType
	acc.OVPNKeyDir = ov.KeyDir
	acc.OVPNAuth = ov.Auth
	acc.OVPNCipher = ov.Cipher
	acc.OVPNDataCiphers = append([]string(nil), ov.DataCiphers...)
	acc.OVPNDataCiphersFallback = strings.TrimSpace(ov.DataCiphersFallback)
	return nil
}

// EnsureWireGuardConfig populates WireGuard interface credentials using
// /WgConfigs/init (with HashedCIDR bit-exact IP derivation matching Windscribe Desktop).
func (c *Client) EnsureWireGuardConfig(ctx context.Context, acc *Account) error {
	if acc == nil || acc.SessionAuthHash == "" {
		return nil
	}
	if acc.WGPrivateKey != "" && acc.WGPublicKey != "" && len(acc.WGAllowedIPs) > 0 && acc.WGPresharedKey != "" &&
		!acc.WGConfigUpdatedAt.IsZero() && c.now().Sub(acc.WGConfigUpdatedAt) < 24*time.Hour {
		return nil
	}
	if acc.WGPrivateKey == "" || acc.WGPublicKey == "" {
		priv, pub, err := generateWGKeypair()
		if err != nil {
			return err
		}
		acc.WGPrivateKey = priv
		acc.WGPublicKey = pub
	}
	form := authParams(c.now().Unix())
	form.Set("session_auth_hash", acc.SessionAuthHash)
	form.Set("wg_pubkey", acc.WGPublicKey)
	form.Set("force_init", "1")
	raw, err := c.doForm(ctx, http.MethodPost, c.apiBase()+"/WgConfigs/init", form, acc.SessionAuthHash)
	if err != nil {
		return err
	}
	var initResp struct {
		Config struct {
			PresharedKey string   `json:"PresharedKey"`
			AllowedIPs   string   `json:"AllowedIPs"`
			AllowedIPsV6 string   `json:"AllowedIPsV6"`
			Address      string   `json:"Address"`
			HashedCIDR   []string `json:"HashedCIDR"`
			HashedCIDRv6 []string `json:"HashedCIDRv6"`
		} `json:"config"`
	}
	if err := json.Unmarshal(raw, &initResp); err != nil {
		return fmt.Errorf("windscribe: parse WgConfigs/init: %w", err)
	}
	if initResp.Config.PresharedKey != "" {
		acc.WGPresharedKey = initResp.Config.PresharedKey
	}
	var addrs []string
	for _, cidr := range initResp.Config.HashedCIDR {
		if ip := deriveWGClientIPv4(cidr, acc.WGPublicKey); ip != "" {
			addrs = append(addrs, ip+"/32")
			break
		}
	}
	if len(addrs) == 0 {
		for _, field := range []string{initResp.Config.Address, initResp.Config.AllowedIPs} {
			for _, tok := range strings.Split(field, ",") {
				tok = strings.TrimSpace(tok)
				if tok != "" && tok != "0.0.0.0/0" && tok != "::/0" {
					if !strings.Contains(tok, "/") {
						if strings.Contains(tok, ":") {
							tok += "/128"
						} else {
							tok += "/32"
						}
					}
					addrs = append(addrs, tok)
				}
			}
		}
	}
	if len(addrs) > 0 {
		acc.WGAllowedIPs = addrs
		acc.WGConfigUpdatedAt = c.now()
	}
	return nil
}

// ConnectWireGuardNode registers acc.WGPublicKey on nodeHostname via POST /WgConfigs/connect
// before dialing a Windscribe WireGuard tunnel so the remote endpoint accepts packets.
func (c *Client) ConnectWireGuardNode(ctx context.Context, acc Account, nodeHostname, deviceID string) error {
	if strings.TrimSpace(acc.SessionAuthHash) == "" || strings.TrimSpace(acc.WGPublicKey) == "" || strings.TrimSpace(nodeHostname) == "" {
		return nil
	}
	form := authParams(c.now().Unix())
	form.Set("session_auth_hash", acc.SessionAuthHash)
	form.Set("wg_pubkey", acc.WGPublicKey)
	form.Set("hostname", strings.TrimSpace(nodeHostname))
	if deviceID != "" {
		form.Set("device_id", deviceID)
	}
	form.Set("wg_ttl", "3600")
	_, err := c.doForm(ctx, http.MethodPost, c.apiBase()+"/WgConfigs/connect", form, acc.SessionAuthHash)
	return err
}

// deriveWGClientIPv4 mirrors Windscribe Desktop GetWireGuardConfig::generateClientAddress
// (`networkAddress & networkMask | truncatedHash(wg_pubkey) & hostMask`).
func deriveWGClientIPv4(cidr, pubKeyB64 string) string {
	pref, err := netip.ParsePrefix(strings.TrimSpace(cidr))
	if err != nil || !pref.Addr().Is4() {
		return ""
	}
	keyBytes, err := base64.StdEncoding.DecodeString(strings.TrimSpace(pubKeyB64))
	if err != nil || len(keyBytes) == 0 {
		return ""
	}
	digest := sha256.Sum256(keyBytes)
	truncHash := binary.BigEndian.Uint32(digest[:4])
	addr4 := pref.Addr().As4()
	netInt := binary.BigEndian.Uint32(addr4[:])
	bits := pref.Bits()
	var hostMask uint32
	if bits < 32 {
		hostMask = (uint32(1) << uint(32-bits)) - 1
	}
	netMask := ^hostMask
	ipInt := (netInt & netMask) | (truncHash & hostMask)
	var out [4]byte
	binary.BigEndian.PutUint32(out[:], ipInt)
	return netip.AddrFrom4(out).String()
}

// FetchLocations fetches live Windscribe server clusters from lowercase
// /serverlist/mob-v2/{tier}/{hash} and filters to ONLY unlocked, healthy nodes for acc.
func (c *Client) FetchLocations(ctx context.Context, locHash string, isPremium bool) ([]ServerNode, error) {
	tier := "0"
	if isPremium {
		tier = "1"
	}
	hashPart := strings.TrimSpace(locHash)
	if hashPart == "" {
		hashPart = "default"
	}
	endpoint := fmt.Sprintf("%s/serverlist/mob-v2/%s/%s", c.assetsBase(), tier, url.PathEscape(hashPart))
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", clientUserAgent)
	resp, err := c.client().Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 4*1024*1024))
	if err != nil {
		return nil, err
	}
	if resp.StatusCode >= 400 {
		return nil, fmt.Errorf("windscribe: serverlist HTTP %d", resp.StatusCode)
	}
	var env struct {
		Data []struct {
			Name        string   `json:"name"`
			CountryCode string   `json:"country_code"`
			Status      *int     `json:"status"`
			PremiumOnly flexBool `json:"premium_only"`
			Pro         flexBool `json:"pro"`
			P2P         flexBool `json:"p2p"`
			DNSHostname string   `json:"dns_hostname"`
			Groups      []struct {
				City        string   `json:"city"`
				Nick        string   `json:"nick"`
				Status      *int     `json:"status"`
				Pro         flexBool `json:"pro"`
				PremiumOnly flexBool `json:"premium_only"`
				DNSHostname string   `json:"dns_hostname"`
				WGPubKey    string   `json:"wg_pubkey"`
				WGEndpoint  string   `json:"wg_endpoint"`
				OVPNX509    string   `json:"ovpn_x509"`
				Nodes       []struct {
					Hostname        string   `json:"hostname"`
					IP              string   `json:"ip"`
					IP2             string   `json:"ip2"`
					IP3             string   `json:"ip3"`
					Status          *int     `json:"status"`
					ForceDisconnect flexBool `json:"force_disconnect"`
					Pro             flexBool `json:"pro"`
					PremiumOnly     flexBool `json:"premium_only"`
				} `json:"nodes"`
			} `json:"groups"`
		} `json:"data"`
	}
	if err := json.Unmarshal(raw, &env); err != nil {
		return nil, fmt.Errorf("windscribe: parse serverlist: %w", err)
	}
	var out []ServerNode
	for _, loc := range env.Data {
		if loc.Status != nil && *loc.Status != 1 {
			continue
		}
		locPro := bool(loc.PremiumOnly) || bool(loc.Pro)
		for _, grp := range loc.Groups {
			if grp.Status != nil && *grp.Status != 1 {
				continue
			}
			grpPro := locPro || bool(grp.Pro) || bool(grp.PremiumOnly)
			if !isPremium && (grpPro || len(grp.Nodes) == 0) {
				continue
			}
			dnsHost := strings.TrimSpace(grp.DNSHostname)
			for _, node := range grp.Nodes {
				if node.Status != nil && *node.Status != 1 {
					continue
				}
				if bool(node.ForceDisconnect) {
					continue
				}
				nodePro := grpPro || bool(node.Pro) || bool(node.PremiumOnly)
				if !isPremium && nodePro {
					continue
				}
				if node.Hostname == "" && node.IP2 == "" && node.IP == "" && grp.WGEndpoint == "" {
					continue
				}
				out = append(out, ServerNode{
					Hostname:    fallbackStr(node.Hostname, dnsHost),
					DNSHostname: dnsHost,
					WGEndpoint:  grp.WGEndpoint,
					OVPNX509:    fallbackStr(grp.OVPNX509, node.Hostname),
					IP:          node.IP,
					IP2:         node.IP2,
					IP3:         node.IP3,
					City:        grp.City,
					Nick:        grp.Nick,
					Location:    loc.Name,
					Country:     strings.ToUpper(strings.TrimSpace(loc.CountryCode)),
					ProOnly:     nodePro,
					P2P:         bool(loc.P2P),
					WGPubKey:    grp.WGPubKey,
					WGPort:      443,
				})
				break // one primary healthy gateway per city group keeps server list clean and fast
			}
		}
	}
	return out, nil
}

// ImportManualAccount creates a saved Windscribe account strictly from a
// Windscribe WireGuard (.conf) or OpenVPN (.ovpn) config, rejecting V2Ray/external links.
func ImportManualAccount(label, username, rawConfig string, isPremium bool) (Account, error) {
	trimmed := strings.TrimSpace(rawConfig)
	if trimmed == "" {
		return Account{}, errors.New("windscribe: config text is required")
	}
	lower := strings.ToLower(trimmed)
	for _, bad := range []string{
		"vless://", "vmess://", "trojan://", "ss://", "ssr://",
		"hy2://", "hysteria2://", "hysteria://", "tuic://", "ssh://",
		"http://", "https://", `"outbounds"`,
	} {
		if strings.Contains(lower, bad) {
			return Account{}, errors.New("windscribe: V2Ray and external proxy links are not permitted in the Windscribe section")
		}
	}
	parsed, err := profiles.ParseInput(trimmed)
	if err != nil {
		return Account{}, err
	}
	p := parsed[0]
	id := "ws_" + randomID()
	acc := Account{
		ID:            id,
		Username:      fallbackStr(strings.TrimSpace(username), p.DisplayName()),
		Label:         strings.TrimSpace(label),
		IsPremium:     isPremium,
		Status:        1,
		TrafficMax:    defaultQuotaBytes(isPremium),
		Source:        "manual",
		AddedAt:       time.Now(),
		LastCheckedAt: time.Now(),
	}
	if p.WireGuard != nil {
		acc.WGPrivateKey = p.WireGuard.PrivateKey
		acc.WGPresharedKey = p.WireGuard.PreSharedKey
		acc.WGAllowedIPs = append([]string(nil), p.WireGuard.LocalAddresses...)
		p.Source = ProfileSourceTag
		p.CapabilityNote = accountNote(acc)
		p.Name = formatNodeName(acc, fallbackStr(p.Name, p.Server))
		p.ID = id + "_manual"
		acc.ManualProfile = &p
		acc.Nodes = []ServerNode{{
			Hostname: p.Server,
			IP2:      p.Server,
			City:     p.Server,
			Location: p.DisplayName(),
			Country:  p.CountryCode,
			WGPubKey: p.WireGuard.PeerPublicKey,
			WGPort:   p.Port,
			ProOnly:  isPremium,
		}}
	} else if p.OpenVPN != nil {
		acc.OVPNUsername = p.OpenVPN.Username
		acc.OVPNPassword = p.OpenVPN.Password
		p.Source = ProfileSourceTag
		p.CapabilityNote = accountNote(acc)
		p.Name = formatNodeName(acc, fallbackStr(p.Name, p.Server))
		p.ID = id + "_manual"
		acc.ManualProfile = &p
	} else {
		return Account{}, errors.New("windscribe: expected a Windscribe WireGuard (.conf) or OpenVPN (.ovpn) config")
	}
	return acc, nil
}

// BuildProfiles converts the active Windscribe account's nodes into WireGuard profiles.
func BuildProfiles(acc Account) []profiles.Profile {
	return BuildProfilesForProtocol(acc, ProtocolWireGuard, 443)
}

// BuildProfilesForProtocol converts the active Windscribe account's nodes into
// normalized profiles.Profile entries for the chosen Windscribe protocol
// (`ikev2` UDP 500, `wireguard` UDP 443/53/1194, `openvpn_udp`, or `openvpn_tcp`).
func BuildProfilesForProtocol(acc Account, rawProto string, rawPort int) []profiles.Profile {
	if acc.ManualProfile != nil {
		cp := *acc.ManualProfile
		cp.Source = ProfileSourceTag
		cp.CapabilityNote = accountNote(acc)
		return []profiles.Profile{cp}
	}
	proto := NormalizeProtocol(rawProto)
	port := NormalizePortForProtocol(proto, rawPort)
	var out []profiles.Profile
	for _, node := range acc.Nodes {
		if !acc.IsPremium && node.ProOnly {
			continue
		}
		city := strings.TrimSpace(node.City)
		nick := strings.TrimSpace(node.Nick)
		title := strings.TrimSpace(city + " " + nick)
		if title == "" {
			title = fallbackStr(node.Location, fallbackStr(node.Hostname, node.IP2))
		}
		nodeKey := sanitizeID(fallbackStr(node.Hostname, fallbackStr(node.IP2, node.IP)))

		switch proto {
		case ProtocolIKEv2:
			if strings.TrimSpace(acc.IKEv2Username) == "" || strings.TrimSpace(acc.IKEv2Password) == "" {
				continue
			}
			remoteHost := ikeRemoteHostname(node)
			remoteIP := fallbackStr(node.IP, fallbackStr(node.IP2, node.Hostname))
			if remoteHost == "" && remoteIP == "" {
				continue
			}
			if remoteHost == "" {
				remoteHost = remoteIP
			}
			p := profiles.Profile{
				ID:             "ws_" + acc.ID + "_" + nodeKey,
				Name:           formatNodeName(acc, title),
				Protocol:       profiles.ProtoIKEv2,
				Server:         remoteHost,
				Port:           port,
				CountryCode:    strings.ToUpper(strings.TrimSpace(node.Country)),
				CountryName:    strings.TrimSpace(node.Location),
				Source:         ProfileSourceTag,
				CapabilityNote: accountNote(acc) + " · IKEv2",
				IKEv2: &profiles.IKEv2Config{
					RemoteHost: remoteHost,
					RemoteIP:   remoteIP,
					Username:   acc.IKEv2Username,
					Password:   acc.IKEv2Password,
				},
			}
			out = append(out, p)

		case ProtocolOpenVPNUDP, ProtocolOpenVPNTCP, ProtocolStealth, ProtocolWStunnel:
			if strings.TrimSpace(acc.OVPNCA) == "" || strings.TrimSpace(acc.OVPNPassword) == "" {
				continue
			}
			netProto := "udp"
			transport := ""
			transportHost := ""
			transportPath := ""
			noteLabel := "OpenVPN UDP"
			var serverAddr string
			switch proto {
			case ProtocolOpenVPNUDP:
				serverAddr = fallbackStr(node.IP2, fallbackStr(node.IP, node.Hostname))
			case ProtocolOpenVPNTCP:
				netProto = "tcp"
				noteLabel = "OpenVPN TCP"
				serverAddr = fallbackStr(node.IP2, fallbackStr(node.IP, node.Hostname))
			case ProtocolStealth:
				netProto = "tcp"
				transport = "stunnel"
				noteLabel = "Stealth"
				serverAddr = fallbackStr(node.IP3, fallbackStr(node.IP2, fallbackStr(node.IP, node.Hostname)))
			case ProtocolWStunnel:
				netProto = "tcp"
				transport = "wstunnel"
				noteLabel = "WStunnel"
				serverAddr = fallbackStr(node.Hostname, fallbackStr(node.IP, node.IP3))
				transportHost = fallbackStr(node.Hostname, serverAddr)
				transportPath = "/tcp/127.0.0.1/1194"
			}
			if serverAddr == "" {
				continue
			}
			p := profiles.Profile{
				ID:             "ws_" + acc.ID + "_" + nodeKey,
				Name:           formatNodeName(acc, title),
				Protocol:       profiles.ProtoOpenVPN,
				Server:         serverAddr,
				Port:           port,
				CountryCode:    strings.ToUpper(strings.TrimSpace(node.Country)),
				CountryName:    strings.TrimSpace(node.Location),
				Source:         ProfileSourceTag,
				CapabilityNote: accountNote(acc) + " · " + noteLabel,
				OpenVPN: &profiles.OpenVPNConfig{
					Mode:                "tls",
					Network:             netProto,
					Servers:             []string{net.JoinHostPort(serverAddr, strconv.Itoa(port))},
					CA:                  acc.OVPNCA,
					TLSAuth:             acc.OVPNTLSAuth,
					TLSAuthType:         acc.OVPNTLSAuthType,
					KeyDir:              acc.OVPNKeyDir,
					Cipher:              acc.OVPNCipher,
					DataCiphers:         append([]string(nil), acc.OVPNDataCiphers...),
					DataCiphersFallback: acc.OVPNDataCiphersFallback,
					VerifyX509Name:      strings.TrimSpace(node.OVPNX509),
					Auth:                fallbackStr(acc.OVPNAuth, "SHA512"),
					Username:            fallbackStr(acc.OVPNUsername, acc.Username),
					Password:            acc.OVPNPassword,
					Transport:           transport,
					TransportHost:       transportHost,
					TransportPath:       transportPath,
				},
			}
			out = append(out, p)

		default: // WireGuard
			if acc.WGPrivateKey == "" || len(acc.WGAllowedIPs) == 0 || node.WGPubKey == "" {
				continue
			}
			serverHost := fallbackStr(node.IP3, fallbackStr(node.IP2, fallbackStr(node.WGEndpoint, fallbackStr(node.IP, node.Hostname))))
			if serverHost == "" {
				continue
			}
			p := profiles.Profile{
				ID:             "ws_" + acc.ID + "_" + nodeKey,
				Name:           formatNodeName(acc, title),
				Protocol:       profiles.ProtoWireGuard,
				Server:         serverHost,
				Port:           port,
				CountryCode:    strings.ToUpper(strings.TrimSpace(node.Country)),
				CountryName:    strings.TrimSpace(node.Location),
				Source:         ProfileSourceTag,
				MetadataHost:   node.Hostname,
				CapabilityNote: accountNote(acc) + " · WireGuard",
				WireGuard: &profiles.WireGuardConfig{
					PrivateKey:     acc.WGPrivateKey,
					PeerPublicKey:  node.WGPubKey,
					PreSharedKey:   acc.WGPresharedKey,
					LocalAddresses: append([]string(nil), acc.WGAllowedIPs...),
					MTU:            1360,
				},
			}
			out = append(out, p)
		}
	}
	return out
}

// MergeActiveAccountProfiles replaces all existing Windscribe-sourced profiles
// in list with the active account's generated profiles for protocol/port while
// keeping non-Windscribe profiles untouched.
func MergeActiveAccountProfiles(existing []profiles.Profile, active *Account) []profiles.Profile {
	return MergeActiveAccountProfilesWithProtocol(existing, active, ProtocolWireGuard, 443)
}

// MergeActiveAccountProfilesWithProtocol regenerates Windscribe profiles using
// the selected Windscribe protocol and port.
func MergeActiveAccountProfilesWithProtocol(existing []profiles.Profile, active *Account, protocol string, port int) []profiles.Profile {
	var out []profiles.Profile
	for _, p := range existing {
		if strings.EqualFold(p.Source, ProfileSourceTag) {
			continue
		}
		out = append(out, p)
	}
	if active != nil {
		out = append(out, BuildProfilesForProtocol(*active, protocol, port)...)
	}
	return out
}

func defaultQuotaBytes(isPremium bool) int64 {
	if isPremium {
		return -1
	}
	return 10 * 1024 * 1024 * 1024
}

func accountNote(acc Account) string {
	tier := "Free 10GB"
	if acc.IsPremium {
		tier = "Pro"
	}
	return fmt.Sprintf("Windscribe %s · %s", tier, acc.DisplayName())
}

func formatNodeName(_ Account, location string) string {
	return strings.TrimSpace(location)
}

func generateWGKeypair() (privB64, pubB64 string, err error) {
	var priv [32]byte
	if _, err = io.ReadFull(rand.Reader, priv[:]); err != nil {
		return "", "", err
	}
	priv[0] &= 248
	priv[31] &= 127
	priv[31] |= 64
	var pub [32]byte
	curve25519.ScalarBaseMult(&pub, &priv)
	return base64.StdEncoding.EncodeToString(priv[:]), base64.StdEncoding.EncodeToString(pub[:]), nil
}

func randomID() string {
	var b [6]byte
	_, _ = io.ReadFull(rand.Reader, b[:])
	return hex.EncodeToString(b[:])
}

func sanitizeID(s string) string {
	var b strings.Builder
	for _, r := range strings.ToLower(s) {
		if (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9') {
			b.WriteRune(r)
		} else if r == '.' || r == '-' || r == '_' {
			b.WriteByte('_')
		}
	}
	res := b.String()
	if res == "" {
		return "node"
	}
	return res
}

func fallbackStr(primary, secondary string) string {
	if strings.TrimSpace(primary) != "" {
		return strings.TrimSpace(primary)
	}
	return strings.TrimSpace(secondary)
}

// ProtocolProbeResult captures the reachability and latency of one official
// Windscribe (protocol, port) candidate on a target server node.
type ProtocolProbeResult struct {
	Protocol  string `json:"protocol"`
	Port      int    `json:"port"`
	OK        bool   `json:"ok"`
	LatencyMs int    `json:"latency_ms"`
}

// ProtocolProbeReport summarizes a live Windscribe protocol/port scan.
type ProtocolProbeReport struct {
	NodeName     string                `json:"node_name"`
	NodeHostname string                `json:"node_hostname"`
	BestProtocol string                `json:"best_protocol,omitempty"`
	BestPort     int                   `json:"best_port,omitempty"`
	BestMs       int                   `json:"best_ms,omitempty"`
	Results      []ProtocolProbeResult `json:"results"`
}

// SelectProbeNode picks the first unlocked node (or the node matching profileID/hostname)
// for probing Windscribe protocols and ports.
func SelectProbeNode(acc Account, targetHint string) (ServerNode, bool) {
	hint := strings.TrimSpace(targetHint)
	var fallback *ServerNode
	for i := range acc.Nodes {
		n := &acc.Nodes[i]
		if !acc.IsPremium && n.ProOnly {
			continue
		}
		if fallback == nil {
			fallback = n
		}
		if hint != "" {
			key := sanitizeID(fallbackStr(n.Hostname, fallbackStr(n.IP2, n.IP)))
			if strings.EqualFold(n.Hostname, hint) ||
				strings.EqualFold(n.DNSHostname, hint) ||
				strings.Contains(strings.ToLower(hint), key) {
				return *n, true
			}
		}
	}
	if fallback != nil {
		return *fallback, true
	}
	return ServerNode{}, false
}

// ProbeProtocols tests Windscribe's official (protocol, port) combinations
// against the selected unlocked node using probeFn (bounded concurrency) and
// returns ranked results with the fastest working combination first.
func ProbeProtocols(
	ctx context.Context,
	acc Account,
	node ServerNode,
	probeFn func(context.Context, profiles.Profile) int,
) ProtocolProbeReport {
	title := strings.TrimSpace(strings.TrimSpace(node.Location) + " · " + strings.TrimSpace(node.City))
	title = strings.Trim(title, " ·")
	if title == "" {
		title = fallbackStr(node.Hostname, node.IP2)
	}
	report := ProtocolProbeReport{
		NodeName:     title,
		NodeHostname: fallbackStr(node.Hostname, node.DNSHostname),
	}
	if probeFn == nil {
		return report
	}

	singleAcc := acc
	singleAcc.Nodes = []ServerNode{node}

	type candidate struct {
		proto string
		port  int
		prof  profiles.Profile
	}
	var cands []candidate
	for _, proto := range []string{ProtocolIKEv2, ProtocolWireGuard, ProtocolStealth, ProtocolWStunnel, ProtocolOpenVPNTCP, ProtocolOpenVPNUDP} {
		for _, port := range ValidPortsForProtocol(proto) {
			built := BuildProfilesForProtocol(singleAcc, proto, port)
			if len(built) == 0 {
				continue
			}
			cands = append(cands, candidate{
				proto: proto,
				port:  port,
				prof:  built[0],
			})
		}
	}
	if len(cands) == 0 {
		return report
	}

	results := make([]ProtocolProbeResult, len(cands))
	workers := 12
	if len(cands) < workers {
		workers = len(cands)
	}
	sem := make(chan struct{}, workers)
	var wg sync.WaitGroup
	for i, c := range cands {
		wg.Add(1)
		go func(idx int, cand candidate) {
			defer wg.Done()
			select {
			case sem <- struct{}{}:
				defer func() { <-sem }()
			case <-ctx.Done():
				results[idx] = ProtocolProbeResult{Protocol: cand.proto, Port: cand.port, OK: false, LatencyMs: -1}
				return
			}
			perTimeout := 4500 * time.Millisecond
			switch cand.proto {
			case ProtocolWireGuard, ProtocolOpenVPNUDP, ProtocolOpenVPNTCP, ProtocolStealth, ProtocolWStunnel:
				perTimeout = 8 * time.Second
			}
			pctx, cancel := context.WithTimeout(ctx, perTimeout)
			rtt := probeFn(pctx, cand.prof)
			cancel()
			results[idx] = ProtocolProbeResult{
				Protocol:  cand.proto,
				Port:      cand.port,
				OK:        rtt > 0,
				LatencyMs: rtt,
			}
		}(i, c)
	}
	wg.Wait()

	sort.SliceStable(results, func(i, j int) bool {
		if results[i].OK != results[j].OK {
			return results[i].OK
		}
		if results[i].OK && results[j].OK && results[i].LatencyMs != results[j].LatencyMs {
			return results[i].LatencyMs < results[j].LatencyMs
		}
		return false
	})
	report.Results = results
	if len(results) > 0 && results[0].OK {
		report.BestProtocol = results[0].Protocol
		report.BestPort = results[0].Port
		report.BestMs = results[0].LatencyMs
	}
	return report
}
