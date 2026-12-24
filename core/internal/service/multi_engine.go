package service

import (
	"context"
	"encoding/base64"
	"errors"
	"net"
	"net/http"
	"strconv"
	"strings"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/config"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/hellosplit"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/logx"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/profiles"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/proxy"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/qr"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/tgproxy"
)

var errNoActiveProfile = errors.New("no active VPN/V2Ray profile configured")

// profileUpstream adapts a sing-box *profiles.Engine to IceDragon's
// proxy.RoutedOpener TCP + UDP tunnel contracts.
type profileUpstream struct {
	eng *profiles.Engine
}

func (u *profileUpstream) OpenTunnel(authority string) (net.Conn, error) {
	return u.eng.OpenTunnel(authority)
}

func (u *profileUpstream) OpenUDP(authority, clientKey string) (proxy.UDPTunnel, error) {
	pt, err := u.eng.OpenUDP(authority, clientKey)
	if err != nil {
		return nil, err
	}
	return pt, nil
}

func (d *Daemon) persistProfileMASQUE(profileID string, m *profiles.MASQUEConfig) {
	if profileID == "" || m == nil {
		return
	}
	d.cfgMu.Lock()
	defer d.cfgMu.Unlock()
	d.mu.Lock()
	changed := false
	for i := range d.cfg.Profiles {
		if d.cfg.Profiles[i].ID == profileID && d.cfg.Profiles[i].MASQUE == nil {
			cp := *m
			d.cfg.Profiles[i].MASQUE = &cp
			changed = true
			break
		}
	}
	nextCfg := d.cfg
	d.mu.Unlock()
	if changed {
		if err := config.Save(d.paths.Config, nextCfg); err != nil {
			logx.Warn("saving upgraded WARP MASQUE credentials failed err=%v", err)
		} else {
			logx.Info("persisted enrolled MASQUE credentials for WARP profile id=%s", profileID)
		}
	}
}

type tgProxyEntryView struct {
	ID        string `json:"id"`
	Label     string `json:"label"`
	Kind      string `json:"kind"` // "faketls" | "padded" | "socks5"
	Secret    string `json:"secret,omitempty"`
	TLSDomain string `json:"tls_domain,omitempty"`
	Port      int    `json:"port,omitempty"`
	TGLink    string `json:"tg_link"`
	TMeLink   string `json:"tme_link,omitempty"`
	Primary   bool   `json:"primary"`
}

func buildTGProxyEntries(mtListen, socksListen, primarySecret string, extras []string) []tgProxyEntryView {
	return buildTGProxyEntriesWithPorts(mtListen, socksListen, primarySecret, extras, nil)
}

func buildTGProxyEntriesWithPorts(mtListen, socksListen, primarySecret string, extras []string, liveSrv *tgproxy.Server) []tgProxyEntryView {
	mtHost, mtPort := "127.0.0.1", 1443
	if h, pStr, err := net.SplitHostPort(strings.TrimSpace(mtListen)); err == nil {
		if p, err := strconv.Atoi(pStr); err == nil && p > 0 {
			mtPort = p
			if ip := net.ParseIP(h); h != "" && (ip == nil || !ip.IsUnspecified()) {
				mtHost = h
			}
		}
	}
	var out []tgProxyEntryView
	seen := make(map[string]struct{})
	mtIdx := 0
	addSecret := func(sec string, isPrimary bool) {
		sec = strings.TrimSpace(sec)
		if sec == "" || tgproxy.IsPlaceholderSecret(sec) {
			return
		}
		parsed, err := tgproxy.ParseSecret(sec)
		if err != nil {
			return
		}
		key := strings.ToLower(parsed.Hex)
		if _, ok := seen[key]; ok {
			return
		}
		seen[key] = struct{}{}
		kind := "padded"
		label := "MTProto (dd)"
		if parsed.Type == tgproxy.SecretFakeTLS {
			kind = "faketls"
			dom := parsed.TLSDomain
			if dom == "" {
				dom = "google.com"
			}
			label = "FakeTLS · " + dom
		} else if parsed.Type == tgproxy.SecretPlain {
			kind = "plain"
			label = "MTProto"
		}
		entryPort := mtPort + mtIdx
		if liveSrv != nil {
			if p := liveSrv.PortForSecret(parsed.Hex); p > 0 {
				entryPort = p
			}
		}
		mtIdx++
		out = append(out, tgProxyEntryView{
			ID:        key[:min(12, len(key))],
			Label:     label,
			Kind:      kind,
			Secret:    parsed.Hex,
			TLSDomain: parsed.TLSDomain,
			Port:      entryPort,
			TGLink:    tgproxy.BuildTGProxyLink(mtHost, entryPort, parsed.Hex),
			TMeLink:   tgproxy.BuildTMeProxyLink(mtHost, entryPort, parsed.Hex),
			Primary:   isPrimary,
		})
	}

	addSecret(primarySecret, true)
	for _, ex := range extras {
		addSecret(ex, false)
	}

	if h, pStr, err := net.SplitHostPort(strings.TrimSpace(socksListen)); err == nil {
		if p, err := strconv.Atoi(pStr); err == nil && p > 0 {
			sxHost := "127.0.0.1"
			if ip := net.ParseIP(h); h != "" && (ip == nil || !ip.IsUnspecified()) {
				sxHost = h
			}
			out = append(out, tgProxyEntryView{
				ID:      "socks5",
				Label:   "SOCKS5 Relay",
				Kind:    "socks5",
				TGLink:  tgproxy.BuildTGSocksLink(sxHost, p, "", ""),
				Primary: false,
			})
		}
	}
	return out
}

func startTGProxyServer(cfg config.Config) (*tgproxy.Server, error) {
	tgCfg := cfg.TelegramProxy
	listen := strings.TrimSpace(tgCfg.Listen)
	if listen == "" {
		listen = config.DefaultTGProxyListen
	}
	socksListen := strings.TrimSpace(tgCfg.SocksListen)
	if socksListen == "" {
		socksListen = config.DefaultTGSocksListen
	}
	secret := strings.TrimSpace(tgCfg.Secret)
	if realSec, _, err := tgproxy.EnsureRealSecret(secret); err == nil {
		secret = realSec
	}
	splitMode := cfg.Network.HelloSplit
	useSplit := tgCfg.UseTLSSplit || (splitMode != "" && splitMode != hellosplit.Off)
	if splitMode == "" || splitMode == hellosplit.Off {
		splitMode = hellosplit.Record
	}
	return tgproxy.Start(context.Background(), tgproxy.Config{
		ListenAddr:          listen,
		SocksListenAddr:     socksListen,
		Secret:              secret,
		ExtraSecrets:        tgCfg.ExtraSecrets,
		MediaRescue:         tgCfg.MediaRescue,
		AllowPort80Fallback: tgCfg.AllowPort80Fallback,
		UseTLSSplit:         useSplit,
		TLSSplitMode:        splitMode,
		CFWorkerURL:         tgCfg.CFWorkerURL,
		CFWorkerToken:       tgCfg.CFWorkerToken,
		CustomGatewayHosts:  tgCfg.CustomGatewayHosts,
		WarmupOnStart:       true,
	})
}

func checkPortConflicts(cfg config.Config, eng *proxyEngine) []tgproxy.PortConflict {
	var out []tgproxy.PortConflict
	checkOne := func(label, addr string, heldByUs bool) {
		addr = strings.TrimSpace(addr)
		if addr == "" || heldByUs {
			return
		}
		h, pStr, err := net.SplitHostPort(addr)
		if err != nil {
			return
		}
		p, err := strconv.Atoi(pStr)
		if err != nil || p <= 0 {
			return
		}
		out = append(out, tgproxy.CheckPortAvailable(label, h, p))
	}

	proxyHeld := eng != nil && eng.listener != nil
	tgHeld := eng != nil && eng.tgSrv != nil
	checkOne("VPN SOCKS5 Proxy", cfg.Proxy.Listen, proxyHeld)
	checkOne("Telegram MTProto Proxy", cfg.TelegramProxy.Listen, tgHeld)
	checkOne("Telegram SOCKS5 Relay", cfg.TelegramProxy.SocksListen, tgHeld)
	return out
}

// EngineModeValue returns the normalized active engine mode.
func (d *Daemon) EngineModeValue() string {
	return config.EffectiveEngineMode(d.config().EngineMode)
}

// TGProxyEndpoint returns the bound MTProto proxy address while active, or "".
func (d *Daemon) TGProxyEndpoint() string {
	engine := d.currentEngine()
	if engine == nil || engine.tgSrv == nil {
		return ""
	}
	addr := engine.tgSrv.MTProtoAddr()
	if h, p, err := net.SplitHostPort(addr); err == nil {
		if ip := net.ParseIP(h); h == "" || (ip != nil && ip.IsUnspecified()) {
			return net.JoinHostPort("127.0.0.1", p)
		}
	}
	return addr
}

func (s *dashboardServer) handleTGProxyStatus(w http.ResponseWriter, r *http.Request) {
	cfg := s.d.config()
	eng := s.d.currentEngine()
	var stats tgproxy.Stats
	if eng != nil && eng.tgSrv != nil {
		stats = eng.tgSrv.Stats()
		if liveHex := eng.tgSrv.CurrentSecret().Hex; liveHex != "" {
			cfg.TelegramProxy.Secret = liveHex
		}
	} else {
		listen := cfg.TelegramProxy.Listen
		if listen == "" {
			listen = config.DefaultTGProxyListen
		}
		socksListen := cfg.TelegramProxy.SocksListen
		if socksListen == "" {
			socksListen = config.DefaultTGSocksListen
		}
		sec := cfg.TelegramProxy.Secret
		if realSec, replaced, err := tgproxy.EnsureRealSecret(sec); err == nil {
			sec = realSec
			if replaced {
				cfg.TelegramProxy.Secret = sec
				_, _ = s.d.updateSettings(cfg, nil)
			}
		}
		parsed, parseErr := tgproxy.ParseSecret(sec)
		stats = tgproxy.Stats{
			Running:         false,
			ListenAddr:      listen,
			SocksListenAddr: socksListen,
			MediaRescue:     cfg.TelegramProxy.MediaRescue,
			FakeTLSActive:   parseErr == nil && parsed.Type == tgproxy.SecretFakeTLS,
		}
		if h, pStr, err := net.SplitHostPort(listen); err == nil {
			if p, err := strconv.Atoi(pStr); err == nil {
				if ip := net.ParseIP(h); h == "" || (ip != nil && ip.IsUnspecified()) {
					h = "127.0.0.1"
				}
				stats.MTProtoLink = tgproxy.BuildTGProxyLink(h, p, sec)
				stats.TMeLink = tgproxy.BuildTMeProxyLink(h, p, sec)
			}
		}
		if h, pStr, err := net.SplitHostPort(socksListen); err == nil {
			if p, err := strconv.Atoi(pStr); err == nil {
				if ip := net.ParseIP(h); h == "" || (ip != nil && ip.IsUnspecified()) {
					h = "127.0.0.1"
				}
				stats.SocksLink = tgproxy.BuildTGSocksLink(h, p, "", "")
			}
		}
	}
	var liveSrv *tgproxy.Server
	if eng != nil && eng.tgSrv != nil {
		liveSrv = eng.tgSrv
	}
	proxies := buildTGProxyEntriesWithPorts(
		stats.ListenAddr,
		stats.SocksListenAddr,
		cfg.TelegramProxy.Secret,
		cfg.TelegramProxy.ExtraSecrets,
		liveSrv,
	)
	writeJSON(w, http.StatusOK, map[string]any{
		"config":         cfg.TelegramProxy,
		"stats":          stats,
		"proxies":        proxies,
		"port_conflicts": checkPortConflicts(cfg, eng),
	})
}

func (s *dashboardServer) handleTGProxySecret(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Type      string `json:"type"`
		TLSDomain string `json:"tls_domain"`
		Append    bool   `json:"append"`
		DeleteHex string `json:"delete_secret"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	cfg := s.d.config()

	if del := strings.TrimSpace(in.DeleteHex); del != "" {
		var kept []string
		for _, ex := range cfg.TelegramProxy.ExtraSecrets {
			if !strings.EqualFold(strings.TrimSpace(ex), del) {
				kept = append(kept, ex)
			}
		}
		cfg.TelegramProxy.ExtraSecrets = kept
		if _, err := s.d.updateSettings(cfg, nil); err != nil {
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		listen := cfg.TelegramProxy.Listen
		if listen == "" {
			listen = config.DefaultTGProxyListen
		}
		socks := cfg.TelegramProxy.SocksListen
		if socks == "" {
			socks = config.DefaultTGSocksListen
		}
		if eng := s.d.currentEngine(); eng != nil && eng.tgSrv != nil {
			st := eng.tgSrv.Stats()
			listen, socks = st.ListenAddr, st.SocksListenAddr
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"secret":  cfg.TelegramProxy.Secret,
			"proxies": buildTGProxyEntries(listen, socks, cfg.TelegramProxy.Secret, cfg.TelegramProxy.ExtraSecrets),
		})
		return
	}

	secType := tgproxy.SecretPadded
	if strings.EqualFold(in.Type, "ee") || strings.EqualFold(in.Type, "faketls") {
		secType = tgproxy.SecretFakeTLS
	} else if strings.EqualFold(in.Type, "plain") {
		secType = tgproxy.SecretPlain
	}
	tlsDom := strings.TrimSpace(in.TLSDomain)
	if secType == tgproxy.SecretFakeTLS && tlsDom == "" {
		// Cycle across clean widely-allowed SNI domains avoiding collisions with existing secrets.
		sniPool := []string{
			"google.com",
			"cloudflare.com",
			"microsoft.com",
			"apple.com",
			"wikipedia.org",
			"github.com",
			"fastly.com",
			"mozilla.org",
			"jsdelivr.net",
			"bing.com",
		}
		usedSNI := map[string]bool{}
		if p, perr := tgproxy.ParseSecret(cfg.TelegramProxy.Secret); perr == nil && p.TLSDomain != "" {
			usedSNI[strings.ToLower(p.TLSDomain)] = true
		}
		for _, ex := range cfg.TelegramProxy.ExtraSecrets {
			if p, perr := tgproxy.ParseSecret(ex); perr == nil && p.TLSDomain != "" {
				usedSNI[strings.ToLower(p.TLSDomain)] = true
			}
		}
		for _, candidate := range sniPool {
			if !usedSNI[candidate] {
				tlsDom = candidate
				break
			}
		}
		if tlsDom == "" {
			tlsDom = sniPool[len(cfg.TelegramProxy.ExtraSecrets)%len(sniPool)]
		}
	}
	secret, err := tgproxy.GenerateSecret(secType, tlsDom)
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	prevSecret := strings.TrimSpace(cfg.TelegramProxy.Secret)
	cfg.TelegramProxy.Secret = secret
	if prevSecret != "" && !tgproxy.IsPlaceholderSecret(prevSecret) && !strings.EqualFold(prevSecret, secret) {
		var extras []string
		extras = append(extras, prevSecret)
		for _, ex := range cfg.TelegramProxy.ExtraSecrets {
			if !strings.EqualFold(ex, prevSecret) && !strings.EqualFold(ex, secret) {
				extras = append(extras, ex)
			}
		}
		if len(extras) > 8 {
			extras = extras[:8]
		}
		cfg.TelegramProxy.ExtraSecrets = extras
	}
	if _, err := s.d.updateSettings(cfg, nil); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	listen := strings.TrimSpace(cfg.TelegramProxy.Listen)
	if listen == "" {
		listen = config.DefaultTGProxyListen
	}
	socksListen := strings.TrimSpace(cfg.TelegramProxy.SocksListen)
	if socksListen == "" {
		socksListen = config.DefaultTGSocksListen
	}
	var liveSrv *tgproxy.Server
	var mtLink, tmeLink, socksLink string
	if eng := s.d.currentEngine(); eng != nil && eng.tgSrv != nil {
		st := eng.tgSrv.Stats()
		listen, socksListen = st.ListenAddr, st.SocksListenAddr
		mtLink, tmeLink, socksLink = st.MTProtoLink, st.TMeLink, st.SocksLink
		liveSrv = eng.tgSrv
	} else {
		if h, pStr, err := net.SplitHostPort(listen); err == nil {
			if p, err := strconv.Atoi(pStr); err == nil {
				mtLink = tgproxy.BuildTGProxyLink(h, p, secret)
				tmeLink = tgproxy.BuildTMeProxyLink(h, p, secret)
			}
		}
		if h, pStr, err := net.SplitHostPort(socksListen); err == nil {
			if p, err := strconv.Atoi(pStr); err == nil {
				socksLink = tgproxy.BuildTGSocksLink(h, p, "", "")
			}
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"secret":       secret,
		"type":         secType,
		"mtproto_link": mtLink,
		"tme_link":     tmeLink,
		"socks_link":   socksLink,
		"proxies":      buildTGProxyEntriesWithPorts(listen, socksListen, cfg.TelegramProxy.Secret, cfg.TelegramProxy.ExtraSecrets, liveSrv),
	})
}

func (s *dashboardServer) handleProfilesList(w http.ResponseWriter, r *http.Request) {
	cfg := s.d.config()
	writeJSON(w, http.StatusOK, map[string]any{
		"engine_mode":       config.EffectiveEngineMode(cfg.EngineMode),
		"active_profile_id": cfg.ActiveProfileID,
		"profiles":          cfg.Profiles,
		"subscriptions":     cfg.Subscriptions,
	})
}

func applySubscriptionProfiles(cfg *config.Config, sub profiles.Subscription, list []profiles.Profile, activate bool) {
	var kept []profiles.Profile
	for _, existing := range cfg.Profiles {
		if existing.Source != sub.ID {
			kept = append(kept, existing)
		}
	}
	cfg.Profiles = append(kept, list...)
	var subs []profiles.Subscription
	replacedSub := false
	for _, existing := range cfg.Subscriptions {
		if existing.ID == sub.ID {
			subs = append(subs, sub)
			replacedSub = true
		} else {
			subs = append(subs, existing)
		}
	}
	if !replacedSub {
		subs = append(subs, sub)
	}
	cfg.Subscriptions = subs
	if (activate || cfg.ActiveProfileID == "") && len(list) > 0 {
		cfg.ActiveProfileID = list[0].ID
		if activate {
			cfg.EngineMode = config.EngineModeProfiles
		}
	}
}

func (s *dashboardServer) handleProfilesImport(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Raw      string `json:"raw"`
		Activate bool   `json:"activate"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	trimmedRaw := strings.TrimSpace(in.Raw)
	if !strings.ContainsAny(trimmedRaw, "\r\n") &&
		(strings.HasPrefix(strings.ToLower(trimmedRaw), "http://") ||
			strings.HasPrefix(strings.ToLower(trimmedRaw), "https://")) {
		list, sub, err := profiles.FetchSubscription(r.Context(), nil, trimmedRaw)
		if err != nil {
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		list = profiles.EnrichProfilesGeoIP(r.Context(), list, nil)
		cfg := s.d.config()
		applySubscriptionProfiles(&cfg, sub, list, in.Activate)
		if _, err := s.d.updateSettings(cfg, nil); err != nil {
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"subscription":      sub,
			"added":             len(list),
			"profiles":          list,
			"active_profile_id": cfg.ActiveProfileID,
		})
		return
	}
	imported, err := profiles.ParseInput(in.Raw)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	imported = profiles.EnrichProfilesGeoIP(r.Context(), imported, nil)
	cfg := s.d.config()
	cfg.Profiles = mergeProfiles(cfg.Profiles, imported)
	if in.Activate || cfg.ActiveProfileID == "" {
		cfg.ActiveProfileID = imported[0].ID
		if in.Activate {
			cfg.EngineMode = config.EngineModeProfiles
		}
	}
	if _, err := s.d.updateSettings(cfg, nil); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"added":             len(imported),
		"profiles":          imported,
		"active_profile_id": cfg.ActiveProfileID,
	})
}

func (s *dashboardServer) handleSubscriptionFetch(w http.ResponseWriter, r *http.Request) {
	var in struct {
		URL      string `json:"url"`
		Activate bool   `json:"activate"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	list, sub, err := profiles.FetchSubscription(r.Context(), nil, in.URL)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	list = profiles.EnrichProfilesGeoIP(r.Context(), list, nil)
	cfg := s.d.config()
	applySubscriptionProfiles(&cfg, sub, list, in.Activate)
	if _, err := s.d.updateSettings(cfg, nil); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"subscription": sub,
		"added":        len(list),
		"profiles":     list,
	})
}

func (s *dashboardServer) handleWARPRegister(w http.ResponseWriter, r *http.Request) {
	var in struct {
		LicenseKey string `json:"license_key"`
		Activate   bool   `json:"activate"`
		Mode       string `json:"mode"`
	}
	if r.ContentLength > 0 {
		if !readJSON(w, r, &in) {
			return
		}
	}
	var (
		prof profiles.Profile
		err  error
	)
	if strings.EqualFold(strings.TrimSpace(in.Mode), "masque") {
		prof, err = profiles.RegisterMASQUE(r.Context(), nil, "", in.LicenseKey)
	} else {
		prof, err = profiles.RegisterWARP(r.Context(), nil, "", in.LicenseKey)
	}
	if err != nil {
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	if enriched := profiles.EnrichProfilesGeoIP(r.Context(), []profiles.Profile{prof}, nil); len(enriched) == 1 {
		prof = enriched[0]
	}
	cfg := s.d.config()
	cfg.Profiles = mergeProfiles(cfg.Profiles, []profiles.Profile{prof})
	if in.Activate || cfg.ActiveProfileID == "" {
		cfg.ActiveProfileID = prof.ID
		if in.Activate {
			cfg.EngineMode = config.EngineModeProfiles
		}
	}
	if _, err := s.d.updateSettings(cfg, nil); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"profile": prof})
}

func (s *dashboardServer) handleProfilesPing(w http.ResponseWriter, r *http.Request) {
	var in struct {
		ProbeURL   string   `json:"probe_url"`
		AutoSelect bool     `json:"auto_select"`
		IDs        []string `json:"ids"`
	}
	if r.ContentLength > 0 {
		if !readJSON(w, r, &in) {
			return
		}
	}
	cfg := s.d.config()
	if len(cfg.Profiles) == 0 {
		writeJSON(w, http.StatusOK, map[string]any{"profiles": []profiles.Profile{}})
		return
	}
	tested := profiles.BatchPingSubset(r.Context(), cfg.Profiles, in.IDs, in.ProbeURL, 6)
	// Merge only latency metadata back into the latest config so concurrent
	// profile/account/setting edits during BatchPing are never overwritten.
	testedByID := make(map[string]profiles.Profile, len(tested))
	for _, p := range tested {
		testedByID[p.ID] = p
	}
	latest := s.d.config()
	for i := range latest.Profiles {
		if t, ok := testedByID[latest.Profiles[i].ID]; ok {
			latest.Profiles[i].LatencyMs = t.LatencyMs
			latest.Profiles[i].LastTestedAt = t.LastTestedAt
			if t.Port > 0 {
				latest.Profiles[i].Port = t.Port
			}
			if t.Server != "" {
				latest.Profiles[i].Server = t.Server
			}
			if t.MASQUE != nil {
				cp := *t.MASQUE
				latest.Profiles[i].MASQUE = &cp
			}
		}
	}
	var fastestID string
	var candidates []profiles.Profile
	if len(in.IDs) > 0 {
		want := make(map[string]struct{}, len(in.IDs))
		for _, id := range in.IDs {
			want[id] = struct{}{}
		}
		for _, p := range latest.Profiles {
			if _, ok := want[p.ID]; ok {
				candidates = append(candidates, p)
			}
		}
	} else {
		candidates = latest.Profiles
	}
	if best, ok := profiles.SelectFastest(candidates); ok {
		fastestID = best.ID
		if in.AutoSelect {
			latest.ActiveProfileID = fastestID
		}
	}
	if _, err := s.d.updateSettings(latest, nil); err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"profiles":   latest.Profiles,
		"fastest_id": fastestID,
	})
}

func (s *dashboardServer) handleProfileActivate(w http.ResponseWriter, r *http.Request) {
	var in struct {
		ID         string `json:"id"`
		EngineMode string `json:"engine_mode"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	cfg := s.d.config()
	if in.ID != "" {
		found := false
		for _, p := range cfg.Profiles {
			if p.ID == in.ID {
				found = true
				break
			}
		}
		if !found {
			writeError(w, http.StatusNotFound, "unknown profile id")
			return
		}
		cfg.ActiveProfileID = in.ID
	}
	if in.EngineMode != "" {
		cfg.EngineMode = in.EngineMode
	} else {
		cfg.EngineMode = config.EngineModeProfiles
	}
	wasTGProxy := cfg.EngineMode == config.EngineModeTGProxy
	if wasTGProxy {
		cfg.TelegramProxy.Enabled = true
		if tgproxy.IsPlaceholderSecret(cfg.TelegramProxy.Secret) {
			if sec, err := tgproxy.GenerateSecret(tgproxy.SecretPadded, ""); err == nil {
				cfg.TelegramProxy.Secret = sec
			}
		}
	}
	if _, err := s.d.updateSettings(cfg, nil); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	if wasTGProxy {
		s.d.SetBrowserProxyArmed(false)
	}
	s.d.notifyStatusChanged()
	writeJSON(w, http.StatusOK, map[string]any{
		"engine_mode":       config.EffectiveEngineMode(cfg.EngineMode),
		"active_profile_id": cfg.ActiveProfileID,
	})
}

func (s *dashboardServer) handleProfileDelete(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	cfg := s.d.config()
	var next []profiles.Profile
	removed := false
	for _, p := range cfg.Profiles {
		if p.ID == id {
			removed = true
			continue
		}
		next = append(next, p)
	}
	if !removed {
		writeError(w, http.StatusNotFound, "unknown profile id")
		return
	}
	cfg.Profiles = next
	if cfg.ActiveProfileID == id {
		cfg.ActiveProfileID = ""
		if len(next) > 0 {
			cfg.ActiveProfileID = next[0].ID
		}
	}
	if _, err := s.d.updateSettings(cfg, nil); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"deleted":           id,
		"active_profile_id": cfg.ActiveProfileID,
	})
}

func (s *dashboardServer) handleQRDecode(w http.ResponseWriter, r *http.Request) {
	var in struct {
		ImageBase64 string `json:"image_base64"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	b64 := strings.TrimSpace(in.ImageBase64)
	if idx := strings.Index(b64, ","); idx > 0 && strings.HasPrefix(b64, "data:") {
		b64 = b64[idx+1:]
	}
	raw, err := base64.StdEncoding.DecodeString(b64)
	if err != nil {
		if rawAlt, errAlt := base64.RawStdEncoding.DecodeString(b64); errAlt == nil {
			raw = rawAlt
		} else {
			writeError(w, http.StatusBadRequest, "invalid base64 image")
			return
		}
	}
	text, err := qr.DecodeImage(raw)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"text": text})
}

func (s *dashboardServer) handleSubscriptionDelete(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	cfg := s.d.config()
	var subs []profiles.Subscription
	removedSub := false
	for _, sub := range cfg.Subscriptions {
		if sub.ID == id {
			removedSub = true
			continue
		}
		subs = append(subs, sub)
	}
	if !removedSub {
		writeError(w, http.StatusNotFound, "unknown subscription id")
		return
	}
	var kept []profiles.Profile
	activeKept := cfg.ActiveProfileID == ""
	for _, p := range cfg.Profiles {
		if p.Source == id {
			continue
		}
		if p.ID == cfg.ActiveProfileID {
			activeKept = true
		}
		kept = append(kept, p)
	}
	cfg.Subscriptions = subs
	cfg.Profiles = kept
	if !activeKept {
		cfg.ActiveProfileID = ""
		if len(kept) > 0 {
			cfg.ActiveProfileID = kept[0].ID
		}
	}
	if _, err := s.d.updateSettings(cfg, nil); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"deleted":           id,
		"active_profile_id": cfg.ActiveProfileID,
	})
}

func (s *dashboardServer) handleAutoPilot(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Apply bool `json:"apply"`
	}
	if r.ContentLength > 0 {
		if !readJSON(w, r, &in) {
			return
		}
	}
	report := profiles.RunAutoPilot(r.Context(), "default", profiles.AutoPilotHooks{})
	if in.Apply {
		cfg := s.d.config()
		cfg.Network.HelloSplit = report.RecommendedHelloSplit
		cfg.TelegramProxy.UseTLSSplit = report.RecommendedHelloSplit != hellosplit.Off
		cfg.TelegramProxy.AllowPort80Fallback = report.Port80Fallback
		if _, err := s.d.updateSettings(cfg, nil); err != nil {
			logx.Warn("applying autopilot settings failed: %v", err)
		}
	}
	writeJSON(w, http.StatusOK, report)
}

func (s *dashboardServer) handleSmartDNSGet(w http.ResponseWriter, r *http.Request) {
	cfg := s.d.config()
	writeJSON(w, http.StatusOK, map[string]any{
		"active_preset": cfg.SmartDNSPreset,
		"dns_servers":   cfg.DNS.Servers,
		"presets":       profiles.BuiltinSmartDNSPresets(),
	})
}

func (s *dashboardServer) handleSmartDNSApply(w http.ResponseWriter, r *http.Request) {
	var in struct {
		PresetID      string   `json:"preset_id"`
		CustomServers []string `json:"custom_servers"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	cfg := s.d.config()
	if in.PresetID == "custom" {
		cfg.SmartDNSPreset = "custom"
		cfg.DNS.Servers = in.CustomServers
	} else {
		var matched *profiles.SmartDNSPreset
		for _, p := range profiles.BuiltinSmartDNSPresets() {
			if p.ID == in.PresetID {
				cp := p
				matched = &cp
				break
			}
		}
		if matched == nil {
			writeError(w, http.StatusBadRequest, "unknown smart dns preset")
			return
		}
		cfg.SmartDNSPreset = matched.ID
		cfg.DNS.Servers = presetResolverSpecs(*matched)
	}
	if _, err := s.d.updateSettings(cfg, nil); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"active_preset": cfg.SmartDNSPreset,
		"dns_servers":   cfg.DNS.Servers,
	})
}

func mergeProfiles(existing, incoming []profiles.Profile) []profiles.Profile {
	byID := make(map[string]int, len(existing))
	out := append([]profiles.Profile(nil), existing...)
	for i, p := range out {
		byID[p.ID] = i
	}
	for _, p := range incoming {
		if idx, ok := byID[p.ID]; ok {
			out[idx] = p
		} else {
			byID[p.ID] = len(out)
			out = append(out, p)
		}
	}
	return out
}

func runProfileConnectionTest(eng *profiles.Engine) proxy.ConnectionTestResult {
	return proxy.RunConnectionTest(&profileUpstream{eng: eng}, proxy.ConnectionTestURL, exitCheckTimeout, proxy.ConnectionTestTimeout)
}
