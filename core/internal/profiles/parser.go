package profiles

import (
	"bufio"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/url"
	"strconv"
	"strings"
)

// ErrNPVTUnsupported explains why proprietary `.npvt` binary configs cannot be imported.
var ErrNPVTUnsupported = errors.New("profiles: encrypted NPV Tunnel (.npvt) files use closed-source proprietary encryption and cannot be decrypted; export standard vless/vmess/trojan/ss/hy2/tuic/ssh/wg/ovpn configs instead")

// ParseInput parses single proxy URIs, multi-line subscription lists, base64-encoded
// subscription blobs, WireGuard/AmneziaWG INI configs, OpenVPN `.ovpn` files,
// Cloudflare WARP JSON, and sing-box JSON outbounds.
func ParseInput(raw string) ([]Profile, error) {
	trimmed := strings.TrimSpace(strings.TrimPrefix(raw, "\ufeff"))
	if trimmed == "" {
		return nil, errors.New("profiles: empty input")
	}

	// Reject binary / proprietary .npvt markers clearly.
	if looksLikeNPVT(trimmed) {
		return nil, ErrNPVTUnsupported
	}

	// 1. OpenVPN config (.ovpn)
	if looksLikeOpenVPN(trimmed) {
		p, err := parseOpenVPN(trimmed)
		if err != nil {
			return nil, err
		}
		return []Profile{p}, nil
	}

	// 2. WireGuard / AmneziaWG INI (.conf / .ini)
	if looksLikeWireGuardINI(trimmed) {
		p, err := parseWireGuardINI(trimmed)
		if err != nil {
			return nil, err
		}
		return []Profile{p}, nil
	}

	// 3. JSON (sing-box outbounds, WGCF/Cloudflare WARP profile, or single outbound)
	if strings.HasPrefix(trimmed, "{") || strings.HasPrefix(trimmed, "[") {
		if list, err := parseJSONInput(trimmed); err == nil && len(list) > 0 {
			return list, nil
		}
	}

	// 4. Plain multi-line URIs
	lines := splitNonEmptyLines(trimmed)
	var out []Profile
	for _, line := range lines {
		if strings.HasPrefix(line, "#") || strings.HasPrefix(line, "//") {
			continue
		}
		if p, err := parseSingleURI(line); err == nil {
			out = append(out, p)
		}
	}
	if len(out) > 0 {
		return out, nil
	}

	// 5. Base64-encoded subscription payload
	if decoded, ok := decodeBase64Flexible(trimmed); ok && decoded != trimmed {
		return ParseInput(decoded)
	}

	if len(lines) == 1 {
		if _, err := parseSingleURI(lines[0]); err != nil {
			return nil, err
		}
	}
	return nil, errors.New("profiles: no recognized proxy/VPN configuration found")
}

func looksLikeNPVT(s string) bool {
	if looksLikeOpenVPN(s) || looksLikeWireGuardINI(s) {
		return false
	}
	trimmed := strings.TrimSpace(s)
	if strings.HasPrefix(trimmed, "{") || strings.HasPrefix(trimmed, "[") {
		return false
	}
	lower := strings.ToLower(trimmed)
	if (strings.HasPrefix(lower, "npvt") || strings.Contains(lower, "npvtunnel")) && !strings.Contains(trimmed, "://") {
		return true
	}
	// Heuristic for non-printable binary .npvt dump pasted or uploaded
	nonPrintable := 0
	checkLen := len(s)
	if checkLen > 128 {
		checkLen = 128
	}
	for i := 0; i < checkLen; i++ {
		b := s[i]
		if b < 0x09 || (b > 0x0d && b < 0x20) {
			nonPrintable++
		}
	}
	return nonPrintable > 6
}

func looksLikeOpenVPN(s string) bool {
	lower := strings.ToLower(strings.TrimPrefix(s, "\ufeff"))
	hasRemote := false
	hasOVPNMarker := strings.Contains(lower, "<ca>") ||
		strings.Contains(lower, "<tls-crypt>") ||
		strings.Contains(lower, "<tls-crypt-v2>") ||
		strings.Contains(lower, "<tls-auth>") ||
		strings.Contains(lower, "-----begin certificate-----")
	for _, line := range splitNonEmptyLines(lower) {
		if strings.HasPrefix(line, "#") || strings.HasPrefix(line, ";") {
			continue
		}
		fields := strings.Fields(line)
		if len(fields) == 0 {
			continue
		}
		switch fields[0] {
		case "remote":
			if len(fields) >= 2 {
				hasRemote = true
			}
		case "dev", "proto", "nobind", "persist-tun", "remote-cert-tls", "data-ciphers", "cipher", "auth-user-pass":
			hasOVPNMarker = true
		}
	}
	return hasRemote && hasOVPNMarker
}

func normalizeOVPNProto(raw string) string {
	pr := strings.ToLower(strings.TrimSpace(raw))
	switch {
	case strings.HasPrefix(pr, "tcp"):
		return "tcp"
	case strings.HasPrefix(pr, "udp"):
		return "udp"
	default:
		return "udp"
	}
}

func looksLikeWireGuardINI(s string) bool {
	lower := strings.ToLower(s)
	return strings.Contains(lower, "[interface]") && (strings.Contains(lower, "[peer]") || strings.Contains(lower, "privatekey"))
}

func splitNonEmptyLines(s string) []string {
	var res []string
	sc := bufio.NewScanner(strings.NewReader(s))
	sc.Buffer(make([]byte, 64*1024), 4*1024*1024)
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if line != "" {
			res = append(res, line)
		}
	}
	return res
}

func parseSingleURI(raw string) (Profile, error) {
	raw = strings.TrimSpace(raw)
	switch {
	case strings.HasPrefix(raw, "vless://"):
		return parseVLESS(raw)
	case strings.HasPrefix(raw, "vmess://"):
		return parseVMess(raw)
	case strings.HasPrefix(raw, "trojan://"):
		return parseTrojan(raw)
	case strings.HasPrefix(raw, "ss://"):
		return parseShadowsocks(raw)
	case strings.HasPrefix(raw, "hysteria2://"), strings.HasPrefix(raw, "hy2://"):
		return parseHysteria2(raw)
	case strings.HasPrefix(raw, "tuic://"):
		return parseTUIC(raw)
	case strings.HasPrefix(raw, "ssh://"):
		return parseSSH(raw)
	case strings.HasPrefix(raw, "wg://"), strings.HasPrefix(raw, "wireguard://"):
		return parseWireGuardURI(raw)
	case strings.HasPrefix(raw, "warp-masque://"), strings.HasPrefix(raw, "masque://"):
		return parseMASQUEURI(raw)
	default:
		return Profile{}, fmt.Errorf("profiles: unsupported scheme in %q", raw)
	}
}

func unescapeName(fragment string) string {
	if fragment == "" {
		return ""
	}
	if decoded, err := url.QueryUnescape(fragment); err == nil {
		return strings.TrimSpace(decoded)
	}
	return strings.TrimSpace(fragment)
}

func parsePort(portStr string, fallback int) int {
	p, err := strconv.Atoi(strings.TrimSpace(portStr))
	if err != nil || p <= 0 || p > 65535 {
		return fallback
	}
	return p
}

func applyCommonTLSAndTransport(p *Profile, q url.Values) {
	p.Transport = strings.ToLower(q.Get("type"))
	if p.Transport == "" {
		p.Transport = "tcp"
	}
	p.Path = q.Get("path")
	p.Host = q.Get("host")
	p.ServiceName = q.Get("serviceName")
	if p.ServiceName == "" {
		p.ServiceName = q.Get("service_name")
	}

	sec := strings.ToLower(q.Get("security"))
	if sec == "tls" || sec == "xtls" {
		p.TLS = true
	} else if sec == "reality" {
		p.TLS = true
		p.Reality = true
	}
	if sni := q.Get("sni"); sni != "" {
		p.SNI = sni
	} else if peer := q.Get("peer"); peer != "" {
		p.SNI = peer
	}
	if alpn := q.Get("alpn"); alpn != "" {
		for _, a := range strings.Split(alpn, ",") {
			if t := strings.TrimSpace(a); t != "" {
				p.ALPN = append(p.ALPN, t)
			}
		}
	}
	p.Fingerprint = q.Get("fp")
	p.PublicKey = q.Get("pbk")
	p.ShortID = q.Get("sid")
	p.Flow = q.Get("flow")
	p.Insecure = q.Get("allowInsecure") == "1" || q.Get("insecure") == "1" || strings.EqualFold(q.Get("allowInsecure"), "true")
	p.TLSFragment = q.Get("fragment") == "1" || strings.EqualFold(q.Get("fragment"), "true")
}

func parseVLESS(raw string) (Profile, error) {
	u, err := url.Parse(raw)
	if err != nil {
		return Profile{}, err
	}
	uuid := ""
	if u.User != nil {
		uuid = u.User.Username()
	}
	if uuid == "" || u.Hostname() == "" {
		return Profile{}, errors.New("profiles: invalid vless URI (missing uuid or host)")
	}
	p := Profile{
		Name:     unescapeName(u.Fragment),
		Protocol: ProtoVLESS,
		Server:   u.Hostname(),
		Port:     parsePort(u.Port(), 443),
		UUID:     uuid,
		RawURI:   raw,
	}
	applyCommonTLSAndTransport(&p, u.Query())
	if p.Name == "" {
		p.Name = fmt.Sprintf("VLESS · %s", p.Server)
	}
	p.ComputeID()
	return p, nil
}

func parseVMess(raw string) (Profile, error) {
	payload := strings.TrimPrefix(raw, "vmess://")
	if decoded, ok := decodeBase64Flexible(payload); ok && strings.HasPrefix(strings.TrimSpace(decoded), "{") {
		var v struct {
			PS   string      `json:"ps"`
			Add  string      `json:"add"`
			Port json.Number `json:"port"`
			ID   string      `json:"id"`
			Aid  json.Number `json:"aid"`
			Scy  string      `json:"scy"`
			Net  string      `json:"net"`
			Type string      `json:"type"`
			Host string      `json:"host"`
			Path string      `json:"path"`
			TLS  string      `json:"tls"`
			SNI  string      `json:"sni"`
			ALPN string      `json:"alpn"`
			FP   string      `json:"fp"`
		}
		if err := json.Unmarshal([]byte(decoded), &v); err != nil {
			return Profile{}, fmt.Errorf("profiles: invalid vmess json: %w", err)
		}
		if v.Add == "" || v.ID == "" {
			return Profile{}, errors.New("profiles: invalid vmess entry (missing add or id)")
		}
		port, _ := v.Port.Int64()
		if port < 0 || port > 65535 {
			return Profile{}, fmt.Errorf("profiles: invalid vmess port %d", port)
		}
		if port == 0 {
			port = 443
		}
		aid, _ := v.Aid.Int64()
		transport := strings.ToLower(v.Net)
		if transport == "" {
			transport = "tcp"
		}
		p := Profile{
			Name:        strings.TrimSpace(v.PS),
			Protocol:    ProtoVMess,
			Server:      v.Add,
			Port:        int(port),
			UUID:        v.ID,
			AlterID:     int(aid),
			Method:      v.Scy,
			Transport:   transport,
			Host:        v.Host,
			Path:        v.Path,
			TLS:         strings.EqualFold(v.TLS, "tls"),
			SNI:         v.SNI,
			Fingerprint: v.FP,
			RawURI:      raw,
		}
		if v.ALPN != "" {
			p.ALPN = strings.Split(v.ALPN, ",")
		}
		if p.Name == "" {
			p.Name = fmt.Sprintf("VMess · %s", p.Server)
		}
		p.ComputeID()
		return p, nil
	}

	// URI style vmess://uuid@host:port?type=ws...
	u, err := url.Parse(raw)
	if err != nil || u.User == nil || u.Hostname() == "" {
		return Profile{}, errors.New("profiles: invalid vmess URI")
	}
	p := Profile{
		Name:     unescapeName(u.Fragment),
		Protocol: ProtoVMess,
		Server:   u.Hostname(),
		Port:     parsePort(u.Port(), 443),
		UUID:     u.User.Username(),
		RawURI:   raw,
	}
	applyCommonTLSAndTransport(&p, u.Query())
	if p.Name == "" {
		p.Name = fmt.Sprintf("VMess · %s", p.Server)
	}
	p.ComputeID()
	return p, nil
}

func parseTrojan(raw string) (Profile, error) {
	u, err := url.Parse(raw)
	if err != nil || u.User == nil || u.Hostname() == "" {
		return Profile{}, errors.New("profiles: invalid trojan URI")
	}
	p := Profile{
		Name:     unescapeName(u.Fragment),
		Protocol: ProtoTrojan,
		Server:   u.Hostname(),
		Port:     parsePort(u.Port(), 443),
		Password: u.User.Username(),
		TLS:      true,
		RawURI:   raw,
	}
	applyCommonTLSAndTransport(&p, u.Query())
	if strings.EqualFold(u.Query().Get("security"), "none") {
		p.TLS = false
	}
	if p.Name == "" {
		p.Name = fmt.Sprintf("Trojan · %s", p.Server)
	}
	p.ComputeID()
	return p, nil
}

func parseShadowsocks(raw string) (Profile, error) {
	body := strings.TrimPrefix(raw, "ss://")
	name := ""
	if idx := strings.IndexByte(body, '#'); idx >= 0 {
		name = unescapeName(body[idx+1:])
		body = body[:idx]
	}
	if idx := strings.IndexByte(body, '?'); idx >= 0 {
		body = body[:idx]
	}

	var method, password, server string
	var port int

	if at := strings.LastIndexByte(body, '@'); at >= 0 {
		userPart := body[:at]
		hostPort := strings.TrimRight(body[at+1:], "/")
		if dec, ok := decodeBase64Flexible(userPart); ok {
			userPart = dec
		}
		colon := strings.IndexByte(userPart, ':')
		if colon < 0 {
			return Profile{}, errors.New("profiles: invalid shadowsocks credentials")
		}
		method = userPart[:colon]
		password = userPart[colon+1:]
		h, pStr, err := net.SplitHostPort(hostPort)
		if err != nil {
			return Profile{}, err
		}
		server = h
		port = parsePort(pStr, 8388)
	} else {
		dec, ok := decodeBase64Flexible(body)
		if !ok {
			return Profile{}, errors.New("profiles: invalid base64 shadowsocks URI")
		}
		at := strings.LastIndexByte(dec, '@')
		if at < 0 {
			return Profile{}, errors.New("profiles: invalid shadowsocks payload")
		}
		colon := strings.IndexByte(dec[:at], ':')
		if colon < 0 {
			return Profile{}, errors.New("profiles: invalid shadowsocks credentials")
		}
		method = dec[:colon]
		password = dec[colon+1 : at]
		h, pStr, err := net.SplitHostPort(strings.TrimRight(dec[at+1:], "/"))
		if err != nil {
			return Profile{}, err
		}
		server = h
		port = parsePort(pStr, 8388)
	}

	if name == "" {
		name = fmt.Sprintf("SS · %s", server)
	}
	p := Profile{
		Name:     name,
		Protocol: ProtoShadowsocks,
		Server:   server,
		Port:     port,
		Method:   method,
		Password: password,
		RawURI:   raw,
	}
	p.ComputeID()
	return p, nil
}

func parseHysteria2(raw string) (Profile, error) {
	normalized := raw
	if strings.HasPrefix(normalized, "hy2://") {
		normalized = "hysteria2://" + strings.TrimPrefix(normalized, "hy2://")
	}
	u, err := url.Parse(normalized)
	if err != nil || u.Hostname() == "" {
		return Profile{}, errors.New("profiles: invalid hysteria2 URI")
	}
	pass := ""
	if u.User != nil {
		if pw, ok := u.User.Password(); ok && u.User.Username() != "" {
			pass = u.User.Username() + ":" + pw
		} else if u.User.Username() != "" {
			pass = u.User.Username()
		} else {
			pass = u.User.String()
		}
	}
	q := u.Query()
	up, _ := strconv.Atoi(q.Get("upmbps"))
	down, _ := strconv.Atoi(q.Get("downmbps"))
	p := Profile{
		Name:        unescapeName(u.Fragment),
		Protocol:    ProtoHysteria2,
		Server:      u.Hostname(),
		Port:        parsePort(u.Port(), 443),
		Password:    pass,
		TLS:         true,
		SNI:         q.Get("sni"),
		Insecure:    q.Get("insecure") == "1" || q.Get("allowInsecure") == "1",
		ObfsType:    q.Get("obfs"),
		ObfsPass:    q.Get("obfs-password"),
		UpMbps:      up,
		DownMbps:    down,
		RawURI:      raw,
	}
	if p.Name == "" {
		p.Name = fmt.Sprintf("Hysteria2 · %s", p.Server)
	}
	p.ComputeID()
	return p, nil
}

func parseTUIC(raw string) (Profile, error) {
	u, err := url.Parse(raw)
	if err != nil || u.User == nil || u.Hostname() == "" {
		return Profile{}, errors.New("profiles: invalid tuic URI")
	}
	pw, _ := u.User.Password()
	q := u.Query()
	var alpn []string
	if a := q.Get("alpn"); a != "" {
		alpn = strings.Split(a, ",")
	}
	cc := q.Get("congestion_control")
	if cc == "" {
		cc = "bbr"
	}
	udpMode := q.Get("udp_relay_mode")
	if udpMode == "" {
		udpMode = "native"
	}
	p := Profile{
		Name:       unescapeName(u.Fragment),
		Protocol:   ProtoTUIC,
		Server:     u.Hostname(),
		Port:       parsePort(u.Port(), 443),
		UUID:       u.User.Username(),
		Password:   pw,
		TLS:        true,
		SNI:        q.Get("sni"),
		ALPN:       alpn,
		Insecure:   q.Get("allow_insecure") == "1" || q.Get("insecure") == "1",
		Congestion: cc,
		UDPRelay:   udpMode,
		RawURI:     raw,
	}
	if p.Name == "" {
		p.Name = fmt.Sprintf("TUIC · %s", p.Server)
	}
	p.ComputeID()
	return p, nil
}

func parseSSH(raw string) (Profile, error) {
	u, err := url.Parse(raw)
	if err != nil || u.Hostname() == "" {
		return Profile{}, errors.New("profiles: invalid ssh URI")
	}
	user := "root"
	pass := ""
	if u.User != nil {
		if u.User.Username() != "" {
			user = u.User.Username()
		}
		if pw, ok := u.User.Password(); ok {
			pass = pw
		}
	}
	q := u.Query()
	p := Profile{
		Name:       unescapeName(u.Fragment),
		Protocol:   ProtoSSH,
		Server:     u.Hostname(),
		Port:       parsePort(u.Port(), 22),
		Username:   user,
		Password:   pass,
		PrivateKey: q.Get("private_key"),
		Passphrase: q.Get("passphrase"),
		RawURI:     raw,
	}
	if p.Name == "" {
		p.Name = fmt.Sprintf("SSH · %s", p.Server)
	}
	p.ComputeID()
	return p, nil
}

func parseWireGuardURI(raw string) (Profile, error) {
	norm := strings.Replace(raw, "wireguard://", "wg://", 1)
	u, err := url.Parse(norm)
	if err != nil || u.Hostname() == "" {
		return Profile{}, errors.New("profiles: invalid wg URI")
	}
	priv := ""
	if u.User != nil {
		// u.User.Username() is already unescaped by net/url.Parse for RFC 3986
		// userinfo; do not call url.QueryUnescape or raw '+' turns into ' '.
		priv = u.User.Username()
	}
	q := u.Query()
	pub := q.Get("publickey")
	if pub == "" {
		pub = q.Get("public_key")
	}
	addrs := []string{"172.16.0.2/32"}
	if a := q.Get("address"); a != "" {
		addrs = strings.Split(a, ",")
	}
	mtu, _ := strconv.Atoi(q.Get("mtu"))
	var reserved []uint8
	if r := q.Get("reserved"); r != "" {
		for _, part := range strings.Split(r, ",") {
			if n, err := strconv.Atoi(strings.TrimSpace(part)); err == nil && n >= 0 && n <= 255 {
				reserved = append(reserved, uint8(n))
			}
		}
	}
	var awg *AmneziaWGParams
	jc, _ := strconv.Atoi(q.Get("jc"))
	jmin, _ := strconv.Atoi(q.Get("jmin"))
	jmax, _ := strconv.Atoi(q.Get("jmax"))
	s1, _ := strconv.Atoi(q.Get("s1"))
	s2, _ := strconv.Atoi(q.Get("s2"))
	h1, _ := strconv.ParseUint(q.Get("h1"), 10, 32)
	h2, _ := strconv.ParseUint(q.Get("h2"), 10, 32)
	h3, _ := strconv.ParseUint(q.Get("h3"), 10, 32)
	h4, _ := strconv.ParseUint(q.Get("h4"), 10, 32)
	candAWG := &AmneziaWGParams{
		Jc: jc, Jmin: jmin, Jmax: jmax, S1: s1, S2: s2,
		H1: uint32(h1), H2: uint32(h2), H3: uint32(h3), H4: uint32(h4),
	}
	var note string
	if candAWG.HasCustomObfuscation() {
		awg = candAWG
		note = "AmneziaWG obfuscation active (Jc/S1/S2/H1..H4)"
	}
	p := Profile{
		Name:           unescapeName(u.Fragment),
		Protocol:       ProtoWireGuard,
		Server:         u.Hostname(),
		Port:           parsePort(u.Port(), 51820),
		RawURI:         raw,
		CapabilityNote: note,
		WireGuard: &WireGuardConfig{
			PrivateKey:     priv,
			PeerPublicKey:  pub,
			PreSharedKey:   q.Get("presharedkey"),
			LocalAddresses: addrs,
			Reserved:       reserved,
			MTU:            uint32(mtu),
			Keepalive:      25,
			AWG:            awg,
		},
	}
	if p.Name == "" {
		p.Name = fmt.Sprintf("WireGuard · %s", p.Server)
	}
	p.ComputeID()
	return p, nil
}

func parseWireGuardINI(raw string) (Profile, error) {
	wg := &WireGuardConfig{Keepalive: 25}
	awg := &AmneziaWGParams{}
	var section, endpoint string

	sc := bufio.NewScanner(strings.NewReader(raw))
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if line == "" || strings.HasPrefix(line, "#") || strings.HasPrefix(line, ";") {
			continue
		}
		if strings.HasPrefix(line, "[") && strings.HasSuffix(line, "]") {
			section = strings.ToLower(strings.Trim(line, "[] "))
			continue
		}
		eq := strings.IndexByte(line, '=')
		if eq < 0 {
			continue
		}
		key := strings.ToLower(strings.TrimSpace(line[:eq]))
		val := strings.TrimSpace(line[eq+1:])
		if section == "interface" {
			switch key {
			case "privatekey":
				wg.PrivateKey = val
			case "address":
				for _, a := range strings.Split(val, ",") {
					if t := strings.TrimSpace(a); t != "" {
						wg.LocalAddresses = append(wg.LocalAddresses, t)
					}
				}
			case "mtu":
				if m, err := strconv.Atoi(val); err == nil && m > 0 {
					wg.MTU = uint32(m)
				}
			case "jc":
				awg.Jc, _ = strconv.Atoi(val)
			case "jmin":
				awg.Jmin, _ = strconv.Atoi(val)
			case "jmax":
				awg.Jmax, _ = strconv.Atoi(val)
			case "s1":
				awg.S1, _ = strconv.Atoi(val)
			case "s2":
				awg.S2, _ = strconv.Atoi(val)
			case "h1":
				if v, err := strconv.ParseUint(val, 10, 32); err == nil {
					awg.H1 = uint32(v)
				}
			case "h2":
				if v, err := strconv.ParseUint(val, 10, 32); err == nil {
					awg.H2 = uint32(v)
				}
			case "h3":
				if v, err := strconv.ParseUint(val, 10, 32); err == nil {
					awg.H3 = uint32(v)
				}
			case "h4":
				if v, err := strconv.ParseUint(val, 10, 32); err == nil {
					awg.H4 = uint32(v)
				}
			}
		} else if section == "peer" {
			switch key {
			case "publickey":
				wg.PeerPublicKey = val
			case "presharedkey":
				wg.PreSharedKey = val
			case "endpoint":
				endpoint = val
			case "persistentkeepalive":
				if k, err := strconv.Atoi(val); err == nil && k > 0 {
					wg.Keepalive = uint16(k)
				}
			}
		}
	}

	if wg.PrivateKey == "" || wg.PeerPublicKey == "" || endpoint == "" {
		return Profile{}, errors.New("profiles: WireGuard config missing PrivateKey, PublicKey, or Endpoint")
	}
	host, portStr, err := net.SplitHostPort(endpoint)
	if err != nil {
		return Profile{}, fmt.Errorf("profiles: invalid WireGuard endpoint %q: %w", endpoint, err)
	}
	wg.AWG = awg
	note := ""
	if awg.HasCustomObfuscation() {
		note = "AmneziaWG obfuscation active (Jc/S1/S2/H1..H4)"
	}
	p := Profile{
		Name:           fmt.Sprintf("WireGuard · %s", host),
		Protocol:       ProtoWireGuard,
		Server:         host,
		Port:           parsePort(portStr, 51820),
		WireGuard:      wg,
		CapabilityNote: note,
	}
	p.RawURI = BuildWireGuardShareURI(p)
	p.ComputeID()
	return p, nil
}

func parseOpenVPN(raw string) (Profile, error) {
	ov := &OpenVPNConfig{
		Mode:    "tls",
		Network: "udp",
	}
	var curBlock string
	var blockBuf strings.Builder

	type ovpnRemote struct {
		host         string
		port         string
		explicitPort bool
		net          string
	}
	var rawRemotes []ovpnRemote
	globalPort := ""

	sc := bufio.NewScanner(strings.NewReader(raw))
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if curBlock != "" {
			if strings.EqualFold(line, "</"+curBlock+">") {
				content := strings.TrimSpace(blockBuf.String())
				switch curBlock {
				case "ca":
					ov.CA = content
				case "cert":
					ov.Cert = content
				case "key":
					ov.Key = content
				case "tls-auth":
					ov.TLSAuth = content
					ov.TLSAuthType = "tls_auth"
				case "tls-crypt":
					ov.TLSAuth = content
					ov.TLSAuthType = "tls_crypt"
				case "tls-crypt-v2":
					ov.TLSAuth = content
					ov.TLSAuthType = "tls_crypt_v2"
				case "auth-user-pass":
					creds := splitNonEmptyLines(content)
					if len(creds) >= 1 && ov.Username == "" {
						ov.Username = creds[0]
					}
					if len(creds) >= 2 && ov.Password == "" {
						ov.Password = creds[1]
					}
				}
				curBlock = ""
				blockBuf.Reset()
				continue
			}
			blockBuf.WriteString(sc.Text())
			blockBuf.WriteByte('\n')
			continue
		}

		if line == "" || strings.HasPrefix(line, "#") || strings.HasPrefix(line, ";") {
			continue
		}
		if strings.HasPrefix(line, "<") && strings.HasSuffix(line, ">") && !strings.HasPrefix(line, "</") {
			curBlock = strings.ToLower(strings.Trim(line, "<> "))
			blockBuf.Reset()
			continue
		}

		// Strip inline trailing comments only outside XML blocks.
		if idx := strings.IndexAny(line, "#;"); idx > 0 && (line[idx-1] == ' ' || line[idx-1] == '\t') {
			line = strings.TrimSpace(line[:idx])
		}
		fields := strings.Fields(line)
		if len(fields) == 0 {
			continue
		}
		switch strings.ToLower(fields[0]) {
		case "remote":
			if len(fields) >= 2 {
				r := ovpnRemote{host: fields[1]}
				if len(fields) >= 3 && parsePort(fields[2], 0) > 0 {
					r.port = fields[2]
					r.explicitPort = true
				}
				if len(fields) >= 4 {
					r.net = normalizeOVPNProto(fields[3])
				}
				rawRemotes = append(rawRemotes, r)
			}
		case "port":
			if len(fields) >= 2 && parsePort(fields[1], 0) > 0 {
				globalPort = fields[1]
			}
		case "proto":
			if len(fields) >= 2 {
				ov.Network = normalizeOVPNProto(fields[1])
			}
		case "cipher":
			if len(fields) >= 2 {
				ov.Cipher = fields[1]
			}
		case "data-ciphers":
			if len(fields) >= 2 {
				ov.DataCiphers = strings.Split(fields[1], ":")
			}
		case "data-ciphers-fallback":
			if len(fields) >= 2 {
				ov.DataCiphersFallback = fields[1]
			}
		case "verify-x509-name":
			if len(fields) >= 2 {
				ov.VerifyX509Name = strings.Trim(fields[1], "\"'")
				if len(fields) >= 3 {
					t := strings.ToLower(strings.Trim(fields[2], "\"'"))
					if t == "name" || t == "name-prefix" || t == "subject" {
						ov.VerifyX509NameType = t
					}
				}
			}
		case "compress":
			if len(fields) >= 2 {
				ov.Compression = fields[1]
			} else {
				ov.Compression = "stub"
			}
		case "comp-lzo":
			if len(fields) >= 2 {
				ov.CompressionLZO = fields[1]
			} else {
				ov.CompressionLZO = "yes"
			}
		case "auth":
			if len(fields) >= 2 {
				ov.Auth = fields[1]
			}
		case "key-direction":
			if len(fields) >= 2 {
				if fields[1] == "0" {
					ov.KeyDir = "server"
				} else {
					ov.KeyDir = "client"
				}
			}
		}
	}

	if len(rawRemotes) == 0 {
		return Profile{}, errors.New("profiles: OpenVPN config missing remote directive")
	}
	fallbackPort := "1194"
	if globalPort != "" {
		fallbackPort = globalPort
	}
	ov.Servers = make([]string, 0, len(rawRemotes))
	ov.ServerNetworks = make([]string, 0, len(rawRemotes))
	for _, r := range rawRemotes {
		rp := r.port
		if !r.explicitPort {
			rp = fallbackPort
		}
		ov.Servers = append(ov.Servers, net.JoinHostPort(r.host, rp))
		ov.ServerNetworks = append(ov.ServerNetworks, r.net)
	}
	// Keep ov.Network aligned with the first remote entry that specifies a
	// protocol if present (never overwritten by later fallback remote lines).
	hasExplicitRemoteProto := false
	for _, rn := range ov.ServerNetworks {
		if rn != "" {
			hasExplicitRemoteProto = true
			break
		}
	}
	if !hasExplicitRemoteProto {
		ov.ServerNetworks = nil
	} else if len(ov.ServerNetworks) > 0 && ov.ServerNetworks[0] != "" {
		ov.Network = ov.ServerNetworks[0]
	}
	host, portStr, err := net.SplitHostPort(ov.Servers[0])
	if err != nil {
		host = ov.Servers[0]
	}
	p := Profile{
		Name:     fmt.Sprintf("OpenVPN · %s", host),
		Protocol: ProtoOpenVPN,
		Server:   host,
		Port:     parsePort(portStr, 1194),
		OpenVPN:  ov,
	}
	p.ComputeID()
	return p, nil
}

func parseJSONInput(raw string) ([]Profile, error) {
	// Support full sing-box JSON (`{"outbounds": [...]}`), outbound array, or single outbound JSON.
	var doc struct {
		Outbounds []json.RawMessage `json:"outbounds"`
	}
	if err := json.Unmarshal([]byte(raw), &doc); err == nil && len(doc.Outbounds) > 0 {
		return parseSingBoxOutbounds(doc.Outbounds)
	}
	var arr []json.RawMessage
	if err := json.Unmarshal([]byte(raw), &arr); err == nil && len(arr) > 0 {
		return parseSingBoxOutbounds(arr)
	}
	return parseSingBoxOutbounds([]json.RawMessage{json.RawMessage(raw)})
}

func parseSingBoxOutbounds(items []json.RawMessage) ([]Profile, error) {
	var out []Profile
	for _, rawItem := range items {
		var hdr struct {
			Type       string `json:"type"`
			Tag        string `json:"tag"`
			Server     string `json:"server"`
			ServerPort int    `json:"server_port"`
		}
		if err := json.Unmarshal(rawItem, &hdr); err != nil {
			continue
		}
		switch hdr.Type {
		case "", "direct", "block", "dns", "selector", "urltest":
			continue
		}
		name := hdr.Tag
		if name == "" {
			name = fmt.Sprintf("%s · %s", strings.ToUpper(hdr.Type), hdr.Server)
		}
		if hdr.ServerPort < 0 || hdr.ServerPort > 65535 {
			continue
		}
		p := Profile{
			Name:        name,
			Protocol:    ProtoSingBoxJSON,
			Server:      hdr.Server,
			Port:        hdr.ServerPort,
			RawOutbound: append(json.RawMessage(nil), rawItem...),
		}
		if hdr.Type == "vless" || hdr.Type == "vmess" || hdr.Type == "trojan" || hdr.Type == "hysteria2" || hdr.Type == "tuic" || hdr.Type == "ssh" {
			p.Protocol = Protocol(hdr.Type)
		} else if hdr.Type == "shadowsocks" {
			p.Protocol = ProtoShadowsocks
		}
		p.ComputeID()
		out = append(out, p)
	}
	if len(out) == 0 {
		return nil, errors.New("profiles: no usable proxy outbounds found in JSON")
	}
	return out, nil
}

func decodeBase64Flexible(s string) (string, bool) {
	clean := strings.TrimSpace(strings.ReplaceAll(strings.ReplaceAll(s, "\r", ""), "\n", ""))
	if clean == "" {
		return "", false
	}
	// Strip URL-safe padding ambiguity
	for _, enc := range []*base64.Encoding{
		base64.StdEncoding,
		base64.RawStdEncoding,
		base64.URLEncoding,
		base64.RawURLEncoding,
	} {
		if b, err := enc.DecodeString(clean); err == nil && len(b) > 0 {
			return string(b), true
		}
	}
	return "", false
}
