package profiles

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"strings"
)

// Protocol identifies a supported proxy/VPN protocol.
type Protocol string

const (
	ProtoVLESS       Protocol = "vless"
	ProtoVMess       Protocol = "vmess"
	ProtoTrojan      Protocol = "trojan"
	ProtoShadowsocks Protocol = "ss"
	ProtoHysteria2   Protocol = "hysteria2"
	ProtoTUIC        Protocol = "tuic"
	ProtoSSH         Protocol = "ssh"
	ProtoWireGuard   Protocol = "wireguard"
	ProtoWARP        Protocol = "warp"
	ProtoMASQUE      Protocol = "masque"
	ProtoOpenVPN     Protocol = "openvpn"
	ProtoIKEv2       Protocol = "ikev2"
	ProtoSingBoxJSON Protocol = "singbox"
)

// MASQUEConfig holds Cloudflare WARP MASQUE (HTTP/3 QUIC CONNECT-IP) enrollment material.
type MASQUEConfig struct {
	DeviceID        string   `json:"device_id,omitempty"`
	AccessToken     string   `json:"access_token,omitempty"`
	PrivateKeyPKCS8 string   `json:"private_key_pkcs8,omitempty"`
	EndpointPinSPKI string   `json:"endpoint_pin_spki,omitempty"`
	LocalAddresses  []string `json:"local_addresses,omitempty"`
	SNI             string   `json:"sni,omitempty"`
	MTU             uint32   `json:"mtu,omitempty"`
}

// IKEv2Config holds OS-native IKEv2 IPsec EAP-MSCHAPv2 connection details.
type IKEv2Config struct {
	RemoteHost string `json:"remote_host,omitempty"`
	RemoteIP   string `json:"remote_ip,omitempty"`
	Username   string `json:"username,omitempty"`
	Password   string `json:"password,omitempty"`
}

// OpenVPNConfig stores parsed inline `.ovpn` options for sing-box's OpenVPN endpoint.
type OpenVPNConfig struct {
	Mode                string   `json:"mode,omitempty"`
	Network             string   `json:"network,omitempty"`
	Servers             []string `json:"servers,omitempty"`
	ServerNetworks      []string `json:"server_networks,omitempty"`
	CA                  string   `json:"ca,omitempty"`
	Cert                string   `json:"cert,omitempty"`
	Key                 string   `json:"key,omitempty"`
	TLSAuth             string   `json:"tls_auth,omitempty"`
	TLSAuthType         string   `json:"tls_auth_type,omitempty"`
	KeyDir              string   `json:"key_direction,omitempty"`
	Cipher              string   `json:"cipher,omitempty"`
	DataCiphers         []string `json:"data_ciphers,omitempty"`
	DataCiphersFallback string   `json:"data_ciphers_fallback,omitempty"`
	VerifyX509Name      string   `json:"verify_x509_name,omitempty"`
	VerifyX509NameType  string   `json:"verify_x509_name_type,omitempty"`
	Compression         string   `json:"compression,omitempty"`
	CompressionLZO      string   `json:"compression_lzo,omitempty"`
	Auth                string   `json:"auth,omitempty"`
	Username            string   `json:"username,omitempty"`
	Password            string   `json:"password,omitempty"`
	Transport           string   `json:"transport,omitempty"`      // "", "stunnel", "wstunnel"
	TransportHost       string   `json:"transport_host,omitempty"` // SNI / HTTP Host for outer stunnel/wstunnel
	TransportPath       string   `json:"transport_path,omitempty"` // WebSocket path (e.g. "/tcp/127.0.0.1/1194")
}

// AmneziaWGParams holds AmneziaWG junk-packet obfuscation parameters when imported
// from a `.conf`/`.ini` profile.
type AmneziaWGParams struct {
	Jc   int    `json:"jc,omitempty"`
	Jmin int    `json:"jmin,omitempty"`
	Jmax int    `json:"jmax,omitempty"`
	S1   int    `json:"s1,omitempty"`
	S2   int    `json:"s2,omitempty"`
	H1   uint32 `json:"h1,omitempty"`
	H2   uint32 `json:"h2,omitempty"`
	H3   uint32 `json:"h3,omitempty"`
	H4   uint32 `json:"h4,omitempty"`
}

// HasCustomObfuscation reports whether non-standard WireGuard headers/padding are requested.
func (a *AmneziaWGParams) HasCustomObfuscation() bool {
	if a == nil {
		return false
	}
	return a.Jc > 0 || a.S1 > 0 || a.S2 > 0 || (a.H1 > 4) || (a.H2 > 4) || (a.H3 > 4) || (a.H4 > 4)
}

// WireGuardConfig holds WireGuard / Cloudflare WARP endpoint configuration.
type WireGuardConfig struct {
	PrivateKey     string          `json:"private_key,omitempty"`
	PeerPublicKey  string          `json:"peer_public_key,omitempty"`
	PreSharedKey   string          `json:"pre_shared_key,omitempty"`
	LocalAddresses []string        `json:"local_addresses,omitempty"`
	Reserved       []uint8         `json:"reserved,omitempty"`
	MTU            uint32          `json:"mtu,omitempty"`
	Keepalive      uint16          `json:"keepalive,omitempty"`
	AWG            *AmneziaWGParams `json:"awg,omitempty"`
}

// Profile represents a normalized VPN/proxy server entry.
type Profile struct {
	ID             string           `json:"id"`
	Name           string           `json:"name"`
	Protocol       Protocol         `json:"protocol"`
	Server         string           `json:"server"`
	Port           int              `json:"port"`
	CountryCode    string           `json:"country_code,omitempty"`
	CountryName    string           `json:"country_name,omitempty"`
	LatencyMs      int              `json:"latency_ms"`
	LastTestedAt   int64            `json:"last_tested_at,omitempty"`
	Source         string           `json:"source,omitempty"`
	RawURI         string           `json:"raw_uri,omitempty"`
	CapabilityNote string           `json:"capability_note,omitempty"`

	// VLESS / VMess / Trojan / Shadowsocks / Hysteria2 / TUIC / SSH
	UUID        string   `json:"uuid,omitempty"`
	Flow        string   `json:"flow,omitempty"`
	Security    string   `json:"security,omitempty"`
	Password    string   `json:"password,omitempty"`
	Method      string   `json:"method,omitempty"`
	AlterID     int      `json:"alter_id,omitempty"`
	Username    string   `json:"username,omitempty"`
	PrivateKey  string   `json:"private_key,omitempty"`
	Passphrase  string   `json:"passphrase,omitempty"`
	Transport   string   `json:"transport,omitempty"`
	Path        string   `json:"path,omitempty"`
	Host        string   `json:"host,omitempty"`
	ServiceName string   `json:"service_name,omitempty"`
	TLS         bool     `json:"tls,omitempty"`
	SNI         string   `json:"sni,omitempty"`
	ALPN        []string `json:"alpn,omitempty"`
	Insecure    bool     `json:"insecure,omitempty"`
	Fingerprint string   `json:"fingerprint,omitempty"`
	TLSFragment bool     `json:"tls_fragment,omitempty"`
	Reality     bool     `json:"reality,omitempty"`
	PublicKey   string   `json:"public_key,omitempty"`
	ShortID     string   `json:"short_id,omitempty"`
	ObfsType    string   `json:"obfs_type,omitempty"`
	ObfsPass    string   `json:"obfs_password,omitempty"`
	UpMbps      int      `json:"up_mbps,omitempty"`
	DownMbps    int      `json:"down_mbps,omitempty"`
	Congestion  string   `json:"congestion,omitempty"`
	UDPRelay    string   `json:"udp_relay,omitempty"`
	ZeroRTT     bool     `json:"zero_rtt,omitempty"`

	WireGuard    *WireGuardConfig `json:"wireguard,omitempty"`
	MASQUE       *MASQUEConfig    `json:"masque,omitempty"`
	OpenVPN      *OpenVPNConfig   `json:"openvpn,omitempty"`
	IKEv2        *IKEv2Config     `json:"ikev2,omitempty"`
	MetadataHost string           `json:"metadata_host,omitempty"`
	RawOutbound  json.RawMessage  `json:"raw_outbound,omitempty"`
}

// ComputeID populates a stable deterministic ID if ID is empty, and ensures
// country metadata from Name is populated offline when available.
func (p *Profile) ComputeID() {
	if p.CountryCode == "" {
		if code, cname := InferCountryFromName(p.Name); code != "" {
			p.CountryCode = code
			if p.CountryName == "" {
				p.CountryName = cname
			}
		}
	}
	if p.ID != "" {
		return
	}
	h := sha256.Sum256([]byte(fmt.Sprintf("%s|%s|%s|%d|%s|%s", p.Protocol, p.Server, p.UUID+p.Password, p.Port, p.Name, p.Transport)))
	p.ID = hex.EncodeToString(h[:8])
}

// DisplayName returns Name or falls back to Server:Port.
func (p Profile) DisplayName() string {
	if strings.TrimSpace(p.Name) != "" {
		return p.Name
	}
	return fmt.Sprintf("%s:%d", p.Server, p.Port)
}

// Subscription describes a remote profile subscription feed.
type Subscription struct {
	ID           string `json:"id"`
	Name         string `json:"name"`
	URL          string `json:"url"`
	UpdatedAt    int64  `json:"updated_at,omitempty"`
	ProfileCount int    `json:"profile_count"`
	AutoUpdate   bool   `json:"auto_update"`
	UserInfo     string `json:"user_info,omitempty"`
}
