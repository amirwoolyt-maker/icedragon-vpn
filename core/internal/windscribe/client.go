// Package windscribe implements unlimited multi-account management, server list
// discovery, and WireGuard/OpenVPN credential synchronization for Windscribe VPN
// accounts (both Free and Pro tiers) without altering or spoofing device identity.
package windscribe

import (
	"context"
	"crypto/md5"
	"crypto/rand"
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

	"golang.org/x/crypto/curve25519"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/egress"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/profiles"
)

const (
	DefaultAPIBase    = "https://api.windscribe.com"
	DefaultAssetsBase = "https://assets.windscribe.com"
	clientAuthSecret  = "952b4412f002315aa50751032fcaab03"
	ProfileSourceTag  = "windscribe"
)

var (
	ErrTwoFactorRequired = errors.New("windscribe: two-factor authentication code required")
	ErrInvalidLogin      = errors.New("windscribe: invalid username, password, or session")
)

// ServerNode describes a Windscribe datacenter host returned by /ServerList.
type ServerNode struct {
	Hostname  string `json:"hostname"`
	IP        string `json:"ip,omitempty"`
	IP2       string `json:"ip2,omitempty"`
	IP3       string `json:"ip3,omitempty"`
	Group     string `json:"group,omitempty"`
	City      string `json:"city,omitempty"`
	Country   string `json:"country_code"`
	Location  string `json:"location"`
	ProOnly   bool   `json:"pro_only,omitempty"`
	P2P       bool   `json:"p2p,omitempty"`
	WGPubKey  string `json:"wg_pubkey,omitempty"`
	WGPort    int    `json:"wg_port,omitempty"`
}

// Account holds a user's saved Windscribe account (API-authenticated or
// manually imported via official WireGuard/OpenVPN credentials).
type Account struct {
	ID              string       `json:"id"`
	Username        string       `json:"username"`
	Label           string       `json:"label,omitempty"`
	SessionAuthHash string       `json:"session_auth_hash,omitempty"`
	IsPremium       bool         `json:"is_premium,omitempty"`
	Status          int          `json:"status,omitempty"` // 1=OK, 2=OutOfData, 3=Disabled
	TrafficUsed     int64        `json:"traffic_used,omitempty"`
	TrafficMax      int64        `json:"traffic_max,omitempty"` // -1 for unlimited Pro
	ResetDate       string       `json:"reset_date,omitempty"`
	LocHash         string       `json:"loc_hash,omitempty"`
	WGPrivateKey    string       `json:"wg_private_key,omitempty"`
	WGPublicKey     string       `json:"wg_public_key,omitempty"`
	WGPresharedKey  string       `json:"wg_preshared_key,omitempty"`
	WGAllowedIPs    []string     `json:"wg_allowed_ips,omitempty"`
	OVPNUsername    string       `json:"ovpn_username,omitempty"`
	OVPNPassword    string       `json:"ovpn_password,omitempty"`
	ManualProfile   *profiles.Profile `json:"manual_profile,omitempty"`
	Nodes           []ServerNode `json:"nodes,omitempty"`
	Source          string       `json:"source,omitempty"` // "api" | "manual"
	AddedAt         time.Time    `json:"added_at,omitzero"`
	LastCheckedAt   time.Time    `json:"last_checked_at,omitzero"`
	LastError       string       `json:"last_error,omitempty"`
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

// Client interacts with the Windscribe REST API using documented client parameters.
type Client struct {
	APIBase    string
	AssetsBase string
	HTTP       *http.Client
	Now        func() time.Time
}

// NewClient constructs a Windscribe API client backed by the IceDragon dialer.
func NewClient() *Client {
	d := egress.ClientDialer(15 * time.Second)
	return &Client{
		APIBase:    DefaultAPIBase,
		AssetsBase: DefaultAssetsBase,
		HTTP: &http.Client{
			Timeout: 20 * time.Second,
			Transport: &http.Transport{
				DialContext: d.DialContext,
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
	if c.HTTP != nil {
		return c.HTTP
	}
	return NewClient().HTTP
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
	v.Set("platform", "windows")
	v.Set("app_version", "2.9.9")
	return v
}

type apiEnvelope struct {
	Data         json.RawMessage `json:"data"`
	ErrorCode    int             `json:"errorCode"`
	ErrorMessage string          `json:"errorMessage"`
}

func (c *Client) doForm(ctx context.Context, method, fullURL string, form url.Values) (json.RawMessage, error) {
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
		return nil, err
	}
	req.Header.Set("User-Agent", "IceDragonVPN/2.0 WindscribeClient")
	if method != http.MethodGet {
		req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	}
	resp, err := c.client().Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 4*1024*1024))
	if err != nil {
		return nil, err
	}
	var env apiEnvelope
	if err := json.Unmarshal(raw, &env); err != nil {
		if resp.StatusCode >= 400 {
			return nil, fmt.Errorf("windscribe: HTTP %d: %s", resp.StatusCode, strings.TrimSpace(string(raw)))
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
			if msg == "" {
				msg = fmt.Sprintf("error code %d", env.ErrorCode)
			}
			return nil, fmt.Errorf("windscribe: %s", msg)
		}
	}
	if resp.StatusCode >= 400 {
		return nil, fmt.Errorf("windscribe: HTTP %d", resp.StatusCode)
	}
	return env.Data, nil
}

type sessionData struct {
	SessionAuthHash string `json:"session_auth_hash"`
	Username        string `json:"username"`
	IsPremium       int    `json:"is_premium"`
	Status          int    `json:"status"`
	TrafficUsed     int64  `json:"traffic_used"`
	TrafficMax      int64  `json:"traffic_max"`
	LastReset       string `json:"last_reset"`
	LocHash         string `json:"loc_hash"`
	OurIP           int    `json:"our_ip"`
}

// Login authenticates an existing Windscribe account, refreshes its WireGuard
// keypair via /WgConfigs/init if needed, and loads the live server catalog.
func (c *Client) Login(ctx context.Context, username, password, twoFA, label string) (Account, error) {
	u := strings.TrimSpace(username)
	p := strings.TrimSpace(password)
	if u == "" || p == "" {
		return Account{}, errors.New("windscribe: username and password are required")
	}
	form := authParams(c.now().Unix())
	form.Set("username", u)
	form.Set("password", p)
	if code := strings.TrimSpace(twoFA); code != "" {
		form.Set("2fa_code", code)
	}
	raw, err := c.doForm(ctx, http.MethodPost, c.apiBase()+"/Session", form)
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
	id := "ws_" + randomID()
	acc := Account{
		ID:              id,
		Username:        fallbackStr(sd.Username, u),
		Label:           strings.TrimSpace(label),
		SessionAuthHash: sd.SessionAuthHash,
		IsPremium:       sd.IsPremium == 1,
		Status:          sd.Status,
		TrafficUsed:     sd.TrafficUsed,
		TrafficMax:      sd.TrafficMax,
		ResetDate:       sd.LastReset,
		LocHash:         sd.LocHash,
		Source:          "api",
		AddedAt:         c.now(),
		LastCheckedAt:   c.now(),
	}
	_ = c.RefreshAccount(ctx, &acc)
	return acc, nil
}

// RefreshAccount refreshes session usage/tier, ensures WireGuard keys exist, and
// updates the server node catalog for acc.
func (c *Client) RefreshAccount(ctx context.Context, acc *Account) error {
	if acc == nil {
		return errors.New("windscribe: nil account")
	}
	if strings.TrimSpace(acc.SessionAuthHash) == "" {
		return nil // manual-config account has no remote session token to refresh
	}
	q := authParams(c.now().Unix())
	q.Set("session_auth_hash", acc.SessionAuthHash)
	raw, err := c.doForm(ctx, http.MethodGet, c.apiBase()+"/Session", q)
	if err != nil {
		acc.LastError = err.Error()
		acc.LastCheckedAt = c.now()
		return err
	}
	var sd sessionData
	if err := json.Unmarshal(raw, &sd); err == nil {
		acc.Username = fallbackStr(sd.Username, acc.Username)
		acc.IsPremium = sd.IsPremium == 1
		acc.Status = sd.Status
		acc.TrafficUsed = sd.TrafficUsed
		acc.TrafficMax = sd.TrafficMax
		if sd.LastReset != "" {
			acc.ResetDate = sd.LastReset
		}
		if sd.LocHash != "" {
			acc.LocHash = sd.LocHash
		}
	}
	if nodes, err := c.FetchLocations(ctx, acc.LocHash, acc.IsPremium); err == nil && len(nodes) > 0 {
		acc.Nodes = nodes
	}
	if err := c.EnsureWireGuardConfig(ctx, acc); err != nil {
		acc.LastError = err.Error()
	} else {
		acc.LastError = ""
	}
	acc.LastCheckedAt = c.now()
	return nil
}

// EnsureWireGuardConfig populates WireGuard interface credentials using
// /WgConfigs/init if an API account lacks them yet.
func (c *Client) EnsureWireGuardConfig(ctx context.Context, acc *Account) error {
	if acc == nil || acc.SessionAuthHash == "" {
		return nil
	}
	if acc.WGPrivateKey != "" && len(acc.WGAllowedIPs) > 0 && acc.WGPresharedKey != "" {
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
	raw, err := c.doForm(ctx, http.MethodPost, c.apiBase()+"/WgConfigs/init", form)
	if err != nil {
		return err
	}
	var initResp struct {
		Config struct {
			PresharedKey string   `json:"PresharedKey"`
			AllowedIPs   string   `json:"AllowedIPs"`
			Address      string   `json:"Address"`
		} `json:"config"`
	}
	if err := json.Unmarshal(raw, &initResp); err != nil {
		return fmt.Errorf("windscribe: parse WgConfigs/init: %w", err)
	}
	if initResp.Config.PresharedKey != "" {
		acc.WGPresharedKey = initResp.Config.PresharedKey
	}
	var addrs []string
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
	if len(addrs) > 0 {
		acc.WGAllowedIPs = addrs
	}
	return nil
}

// FetchLocations fetches live Windscribe server clusters.
func (c *Client) FetchLocations(ctx context.Context, locHash string, isPremium bool) ([]ServerNode, error) {
	tier := "0"
	if isPremium {
		tier = "1"
	}
	hashPart := strings.TrimSpace(locHash)
	if hashPart == "" {
		hashPart = "default"
	}
	endpoint := fmt.Sprintf("%s/ServerList/mob-v2/%s/%s", c.assetsBase(), tier, url.PathEscape(hashPart))
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", "IceDragonVPN/2.0 WindscribeClient")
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
			Name        string `json:"name"`
			CountryCode string `json:"country_code"`
			PremiumOnly int    `json:"premium_only"`
			P2P         int    `json:"p2p"`
			Groups      []struct {
				City     string `json:"city"`
				Pro      int    `json:"pro"`
				WGPubKey string `json:"wg_pubkey"`
				Nodes    []struct {
					Hostname string `json:"hostname"`
					IP       string `json:"ip"`
					IP2      string `json:"ip2"`
					IP3      string `json:"ip3"`
				} `json:"nodes"`
			} `json:"groups"`
		} `json:"data"`
	}
	if err := json.Unmarshal(raw, &env); err != nil {
		return nil, fmt.Errorf("windscribe: parse serverlist: %w", err)
	}
	var out []ServerNode
	for _, loc := range env.Data {
		for _, grp := range loc.Groups {
			proOnly := loc.PremiumOnly == 1 || grp.Pro == 1
			if !isPremium && proOnly {
				continue
			}
			for _, node := range grp.Nodes {
				if node.Hostname == "" && node.IP2 == "" && node.IP == "" {
					continue
				}
				out = append(out, ServerNode{
					Hostname: node.Hostname,
					IP:       node.IP,
					IP2:      node.IP2,
					IP3:      node.IP3,
					City:     grp.City,
					Location: loc.Name,
					Country:  strings.ToUpper(strings.TrimSpace(loc.CountryCode)),
					ProOnly:  proOnly,
					P2P:      loc.P2P == 1,
					WGPubKey: grp.WGPubKey,
					WGPort:   443,
				})
				break // one primary healthy gateway per city group keeps server list clean and fast
			}
		}
	}
	return out, nil
}

// ImportManualAccount creates a saved Windscribe account backed by an official
// Windscribe WireGuard `.conf` or OpenVPN `.ovpn` exported by the user.
func ImportManualAccount(label, username, rawConfig string, isPremium bool) (Account, error) {
	trimmed := strings.TrimSpace(rawConfig)
	if trimmed == "" {
		return Account{}, errors.New("windscribe: config text is required")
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

// BuildProfiles converts the active Windscribe account's nodes or imported
// manual config into normalized profiles.Profile entries for unified pinging and connecting.
func BuildProfiles(acc Account) []profiles.Profile {
	if acc.ManualProfile != nil {
		cp := *acc.ManualProfile
		cp.Source = ProfileSourceTag
		cp.CapabilityNote = accountNote(acc)
		return []profiles.Profile{cp}
	}
	if acc.WGPrivateKey == "" {
		return nil
	}
	localAddrs := acc.WGAllowedIPs
	if len(localAddrs) == 0 {
		localAddrs = []string{"100.64.0.2/32"}
	}
	var out []profiles.Profile
	for _, node := range acc.Nodes {
		serverHost := fallbackStr(node.IP2, fallbackStr(node.IP, node.Hostname))
		if serverHost == "" || node.WGPubKey == "" {
			continue
		}
		port := node.WGPort
		if port <= 0 {
			port = 443
		}
		title := strings.TrimSpace(strings.TrimSpace(node.Location) + " · " + strings.TrimSpace(node.City))
		title = strings.Trim(title, " ·")
		if title == "" {
			title = serverHost
		}
		p := profiles.Profile{
			ID:             "ws_" + acc.ID + "_" + sanitizeID(fallbackStr(node.Hostname, serverHost)),
			Name:           formatNodeName(acc, title),
			Protocol:       profiles.ProtoWireGuard,
			Server:         serverHost,
			Port:           port,
			CountryCode:    strings.ToUpper(strings.TrimSpace(node.Country)),
			CountryName:    strings.TrimSpace(node.Location),
			Source:         ProfileSourceTag,
			CapabilityNote: accountNote(acc),
			WireGuard: &profiles.WireGuardConfig{
				PrivateKey:     acc.WGPrivateKey,
				PeerPublicKey:  node.WGPubKey,
				PreSharedKey:   acc.WGPresharedKey,
				LocalAddresses: append([]string(nil), localAddrs...),
				MTU:            1360,
			},
		}
		out = append(out, p)
	}
	return out
}

// MergeActiveAccountProfiles replaces all existing Windscribe-sourced profiles
// in list with the active account's generated profiles while keeping non-Windscribe profiles untouched.
func MergeActiveAccountProfiles(existing []profiles.Profile, active *Account) []profiles.Profile {
	var out []profiles.Profile
	for _, p := range existing {
		if strings.EqualFold(p.Source, ProfileSourceTag) {
			continue
		}
		out = append(out, p)
	}
	if active != nil {
		out = append(out, BuildProfiles(*active)...)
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

func formatNodeName(acc Account, location string) string {
	return fmt.Sprintf("Windscribe · %s (%s)", location, acc.DisplayName())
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
		return net.JoinHostPort("node", "443")
	}
	return res
}

func fallbackStr(primary, secondary string) string {
	if strings.TrimSpace(primary) != "" {
		return strings.TrimSpace(primary)
	}
	return strings.TrimSpace(secondary)
}
