package service

import (
	"context"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/config"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/logx"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/profiles"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/windscribe"
)

type windscribeAccountView struct {
	ID            string  `json:"id"`
	Username      string  `json:"username"`
	Label         string  `json:"label,omitempty"`
	DisplayName   string  `json:"display_name"`
	IsPremium     bool    `json:"is_premium"`
	Status        int     `json:"status"`
	TrafficUsed   int64   `json:"traffic_used"`
	TrafficMax    int64   `json:"traffic_max"`
	UsedPercent   float64 `json:"used_percent"`
	ResetDate     string  `json:"reset_date,omitempty"`
	NodeCount     int     `json:"node_count"`
	Source        string  `json:"source"`
	Active        bool    `json:"active"`
	HasSession    bool    `json:"has_session"`
	IKEv2Username string  `json:"ikev2_username,omitempty"`
	IKEv2Password string  `json:"ikev2_password,omitempty"`
	LastError     string  `json:"last_error,omitempty"`
	AddedAt       string  `json:"added_at,omitempty"`
	LastCheckedAt string  `json:"last_checked_at,omitempty"`
}

func makeWindscribeView(acc windscribe.Account, activeID string) windscribeAccountView {
	pct := 0.0
	if !acc.IsPremium && acc.TrafficMax > 0 && acc.TrafficUsed > 0 {
		pct = float64(acc.TrafficUsed) * 100 / float64(acc.TrafficMax)
		if pct > 100 {
			pct = 100
		}
	}
	nodeCount := len(acc.Nodes)
	if nodeCount == 0 && acc.ManualProfile != nil {
		nodeCount = 1
	}
	src := acc.Source
	if src == "" {
		src = "api"
	}
	lastErr := acc.LastError
	if nodeCount > 0 && strings.Contains(lastErr, "no recognized proxy/VPN configuration found") &&
		(acc.WGPrivateKey != "" || strings.TrimSpace(acc.IKEv2Username) != "") {
		lastErr = ""
	}
	v := windscribeAccountView{
		ID:            acc.ID,
		Username:      acc.Username,
		Label:         acc.Label,
		DisplayName:   acc.DisplayName(),
		IsPremium:     acc.IsPremium,
		Status:        acc.Status,
		TrafficUsed:   acc.TrafficUsed,
		TrafficMax:    acc.TrafficMax,
		UsedPercent:   pct,
		ResetDate:     acc.ResetDate,
		NodeCount:     nodeCount,
		Source:        src,
		Active:        acc.ID == activeID,
		HasSession:    strings.TrimSpace(acc.SessionAuthHash) != "",
		IKEv2Username: acc.IKEv2Username,
		IKEv2Password: acc.IKEv2Password,
		LastError:     lastErr,
	}
	if !acc.AddedAt.IsZero() {
		v.AddedAt = acc.AddedAt.Format("2006-01-02T15:04:05Z07:00")
	}
	if !acc.LastCheckedAt.IsZero() {
		v.LastCheckedAt = acc.LastCheckedAt.Format("2006-01-02T15:04:05Z07:00")
	}
	return v
}

func findWindscribeAccount(list []windscribe.Account, id string) *windscribe.Account {
	for i := range list {
		if list[i].ID == id {
			return &list[i]
		}
	}
	return nil
}

func (d *Daemon) windscribeClient() *windscribe.Client {
	if d != nil && d.proxyReady() {
		if addr, user, pass := d.ProxyEndpoint(); addr != "" {
			return windscribe.NewClientWithProxyAuth(loopbackAddr(addr), user, pass)
		}
	}
	return newWindscribeClient()
}

func (d *Daemon) proxyReady() bool {
	d.mu.Lock()
	ready := d.state.Phase == PhaseRunning && d.connectAttempt == nil && !d.off && d.engine != nil
	d.mu.Unlock()
	return ready
}

func (s *dashboardServer) windscribeClient() *windscribe.Client {
	return s.d.windscribeClient()
}

var newWindscribeClient = func() *windscribe.Client {
	return windscribe.NewClient()
}

func (s *dashboardServer) writeWindscribeState(w http.ResponseWriter, cfg config.Config, addedNodes int) {
	views := make([]windscribeAccountView, 0, len(cfg.WindscribeAccounts))
	for _, acc := range cfg.WindscribeAccounts {
		views = append(views, makeWindscribeView(acc, cfg.ActiveWindscribeID))
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"accounts":    views,
		"active_id":   cfg.ActiveWindscribeID,
		"protocol":    cfg.EffectiveWindscribeProtocol(),
		"port":        cfg.EffectiveWindscribePort(),
		"profiles":    cfg.Profiles,
		"added_nodes": addedNodes,
	})
}

func syncWindscribeProfiles(cfg *config.Config) int {
	return syncWindscribeProfilesWithActivate(cfg, false)
}

// healCachedWindscribeIKEv2Profiles updates existing cached ws_ IKEv2 profiles
// on startup if they still hold a stale region hostname (e.g. us-east.windscribe.com)
// instead of the per-node identity (e.g. us-east-188.whiskergalaxy.com).
func healCachedWindscribeIKEv2Profiles(cfg *config.Config) bool {
	if cfg == nil || len(cfg.WindscribeAccounts) == 0 || len(cfg.Profiles) == 0 {
		return false
	}
	active := findWindscribeAccount(cfg.WindscribeAccounts, cfg.ActiveWindscribeID)
	if active == nil {
		active = &cfg.WindscribeAccounts[0]
	}
	rebuilt := windscribe.BuildProfilesForProtocol(*active, windscribe.ProtocolIKEv2, cfg.EffectiveWindscribePort())
	if len(rebuilt) == 0 {
		return false
	}
	byID := make(map[string]profiles.Profile, len(rebuilt))
	for _, rp := range rebuilt {
		byID[rp.ID] = rp
	}
	changed := false
	for i := range cfg.Profiles {
		p := &cfg.Profiles[i]
		if !strings.EqualFold(p.Source, windscribe.ProfileSourceTag) || p.Protocol != profiles.ProtoIKEv2 || p.IKEv2 == nil {
			continue
		}
		rp, ok := byID[p.ID]
		if !ok || rp.IKEv2 == nil {
			continue
		}
		if p.Server != rp.Server && rp.Server != "" {
			p.Server = rp.Server
			changed = true
		}
		if p.IKEv2.RemoteHost != rp.IKEv2.RemoteHost && rp.IKEv2.RemoteHost != "" {
			p.IKEv2.RemoteHost = rp.IKEv2.RemoteHost
			changed = true
		}
	}
	return changed
}

func syncWindscribeProfilesWithActivate(cfg *config.Config, activateProfile bool) int {
	var active *windscribe.Account
	if cfg.ActiveWindscribeID != "" {
		active = findWindscribeAccount(cfg.WindscribeAccounts, cfg.ActiveWindscribeID)
	}
	if active == nil && len(cfg.WindscribeAccounts) > 0 {
		cfg.ActiveWindscribeID = cfg.WindscribeAccounts[0].ID
		active = &cfg.WindscribeAccounts[0]
	}
	wasWindscribeProfile := strings.HasPrefix(cfg.ActiveProfileID, "ws_")
	cfg.Profiles = windscribe.MergeActiveAccountProfilesWithProtocol(
		cfg.Profiles,
		active,
		cfg.EffectiveWindscribeProtocol(),
		cfg.EffectiveWindscribePort(),
	)
	wsProfiles := 0
	var firstWS string
	stillExists := false
	for _, p := range cfg.Profiles {
		if p.ID == cfg.ActiveProfileID {
			stillExists = true
		}
		if strings.EqualFold(p.Source, windscribe.ProfileSourceTag) {
			wsProfiles++
			if firstWS == "" {
				firstWS = p.ID
			}
		}
	}
	if activateProfile && firstWS != "" && (!stillExists || !wasWindscribeProfile) {
		cfg.ActiveProfileID = firstWS
	} else if !stillExists && (wasWindscribeProfile || cfg.ActiveProfileID == "") && firstWS != "" {
		cfg.ActiveProfileID = firstWS
	} else if !stillExists && cfg.ActiveProfileID != "" {
		cfg.ActiveProfileID = ""
		if len(cfg.Profiles) > 0 {
			cfg.ActiveProfileID = cfg.Profiles[0].ID
		}
	}
	return wsProfiles
}

func (s *dashboardServer) handleWindscribeList(w http.ResponseWriter, r *http.Request) {
	s.writeWindscribeState(w, s.d.config(), 0)
}

func (s *dashboardServer) handleWindscribeLogin(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Username        string    `json:"username"`
		Password        string    `json:"password"`
		TwoFA           string    `json:"two_fa"`
		Label           string    `json:"label"`
		SessionAuthHash string    `json:"session_auth_hash"`
		CaptchaToken    string    `json:"captcha_token"`
		CaptchaSolution string    `json:"captcha_solution"`
		CaptchaTrailX   []float64 `json:"captcha_trail_x"`
		CaptchaTrailY   []float64 `json:"captcha_trail_y"`
		Activate        *bool     `json:"activate"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	cl := s.windscribeClient()
	acc, err := cl.LoginWithOptions(r.Context(), windscribe.LoginInput{
		Username:        in.Username,
		Password:        in.Password,
		TwoFA:           in.TwoFA,
		Label:           in.Label,
		SessionAuthHash: in.SessionAuthHash,
		CaptchaToken:    in.CaptchaToken,
		CaptchaSolution: in.CaptchaSolution,
		CaptchaTrailX:   in.CaptchaTrailX,
		CaptchaTrailY:   in.CaptchaTrailY,
	})
	if err != nil {
		var capErr *windscribe.CaptchaError
		if errors.As(err, &capErr) {
			writeJSON(w, http.StatusPreconditionRequired, map[string]any{
				"error":   capErr.Error(),
				"code":    "captcha_required",
				"captcha": capErr.Challenge,
			})
			return
		}
		code := http.StatusBadRequest
		if errors.Is(err, windscribe.ErrTwoFactorRequired) {
			code = http.StatusPreconditionRequired
		} else if errors.Is(err, windscribe.ErrInvalidLogin) {
			code = http.StatusUnauthorized
		}
		writeError(w, code, err.Error())
		return
	}
	cfg := s.d.config()
	cfg.WindscribeAccounts = append(cfg.WindscribeAccounts, acc)
	activate := in.Activate == nil || *in.Activate || cfg.ActiveWindscribeID == ""
	if activate {
		cfg.ActiveWindscribeID = acc.ID
	}
	added := syncWindscribeProfilesWithActivate(&cfg, activate)
	if _, err := s.d.updateSettings(cfg, nil); err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	s.writeWindscribeState(w, cfg, added)
}

func (s *dashboardServer) handleWindscribeImport(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Label      string `json:"label"`
		Username   string `json:"username"`
		ConfigText string `json:"config_text"`
		IsPremium  bool   `json:"is_premium"`
		Activate   *bool  `json:"activate"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	acc, err := windscribe.ImportManualAccount(in.Label, in.Username, in.ConfigText, in.IsPremium)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	cfg := s.d.config()
	cfg.WindscribeAccounts = append(cfg.WindscribeAccounts, acc)
	activate := in.Activate == nil || *in.Activate || cfg.ActiveWindscribeID == ""
	if activate {
		cfg.ActiveWindscribeID = acc.ID
	}
	added := syncWindscribeProfilesWithActivate(&cfg, activate)
	if _, err := s.d.updateSettings(cfg, nil); err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	s.writeWindscribeState(w, cfg, added)
}

func (s *dashboardServer) handleWindscribeProtocol(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Protocol string `json:"protocol"`
		Port     int    `json:"port"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	proto := windscribe.NormalizeProtocol(in.Protocol)
	port := windscribe.NormalizePortForProtocol(proto, in.Port)
	cfg := s.d.config()
	cfg.WindscribeProtocol = proto
	cfg.WindscribePort = port
	added := syncWindscribeProfiles(&cfg)
	if _, err := s.d.updateSettings(cfg, nil); err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	s.writeWindscribeState(w, cfg, added)
}

func (s *dashboardServer) handleWindscribeActivate(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	cfg := s.d.config()
	acc := findWindscribeAccount(cfg.WindscribeAccounts, id)
	if acc == nil {
		writeError(w, http.StatusNotFound, "unknown windscribe account id")
		return
	}
	cfg.ActiveWindscribeID = id
	added := syncWindscribeProfilesWithActivate(&cfg, true)
	if _, err := s.d.updateSettings(cfg, nil); err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	s.writeWindscribeState(w, cfg, added)
}

func (s *dashboardServer) handleWindscribeRefresh(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	cfg := s.d.config()
	orig := findWindscribeAccount(cfg.WindscribeAccounts, id)
	if orig == nil {
		writeError(w, http.StatusNotFound, "unknown windscribe account id")
		return
	}
	accCopy := *orig
	cl := s.windscribeClient()
	refreshErr := cl.RefreshAccount(r.Context(), &accCopy)
	// Re-read the latest config after slow network I/O so concurrent account edits aren't lost.
	latest := s.d.config()
	dst := findWindscribeAccount(latest.WindscribeAccounts, id)
	if dst == nil {
		writeError(w, http.StatusNotFound, "unknown windscribe account id")
		return
	}
	*dst = accCopy
	if refreshErr != nil {
		_, _ = s.d.updateSettings(latest, nil)
		writeError(w, http.StatusBadGateway, refreshErr.Error())
		return
	}
	added := 0
	if latest.ActiveWindscribeID == id {
		added = syncWindscribeProfiles(&latest)
	}
	if _, err := s.d.updateSettings(latest, nil); err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	s.writeWindscribeState(w, latest, added)
}

func (s *dashboardServer) handleWindscribeDelete(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	cfg := s.d.config()
	next := make([]windscribe.Account, 0, len(cfg.WindscribeAccounts))
	found := false
	for _, acc := range cfg.WindscribeAccounts {
		if acc.ID == id {
			found = true
			continue
		}
		next = append(next, acc)
	}
	if !found {
		writeError(w, http.StatusNotFound, "unknown windscribe account id")
		return
	}
	cfg.WindscribeAccounts = next
	if cfg.ActiveWindscribeID == id {
		cfg.ActiveWindscribeID = ""
		if len(next) > 0 {
			cfg.ActiveWindscribeID = next[0].ID
		}
	}
	added := syncWindscribeProfiles(&cfg)
	if _, err := s.d.updateSettings(cfg, nil); err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	s.writeWindscribeState(w, cfg, added)
}

var windscribeProtocolProbeFn = func(ctx context.Context, prof profiles.Profile) int {
	return profiles.PingProfile(ctx, prof, "")
}

func (s *dashboardServer) handleWindscribeProbeProtocols(w http.ResponseWriter, r *http.Request) {
	var in struct {
		ProfileID string `json:"profile_id"`
		Hostname  string `json:"hostname"`
	}
	if r.Body != nil && r.ContentLength != 0 {
		if !readJSON(w, r, &in) {
			return
		}
	}
	cfg := s.d.config()
	var active *windscribe.Account
	if cfg.ActiveWindscribeID != "" {
		active = findWindscribeAccount(cfg.WindscribeAccounts, cfg.ActiveWindscribeID)
	}
	if active == nil && len(cfg.WindscribeAccounts) > 0 {
		active = &cfg.WindscribeAccounts[0]
	}
	if active == nil {
		writeError(w, http.StatusBadRequest, "no active windscribe account")
		return
	}
	hint := strings.TrimSpace(in.Hostname)
	if hint == "" {
		hint = strings.TrimSpace(in.ProfileID)
	}
	node, ok := windscribe.SelectProbeNode(*active, hint)
	if !ok {
		writeError(w, http.StatusBadRequest, "no unlocked windscribe servers available")
		return
	}
	// Register WG public key once on the target node before probing WG ports.
	probeAcc := *active
	if active.SessionAuthHash != "" && active.WGPublicKey != "" && node.Hostname != "" {
		wgCtx, wgCancel := context.WithTimeout(r.Context(), 5*time.Second)
		if wgErr := s.windscribeClient().ConnectWireGuardNode(wgCtx, *active, node.Hostname, active.ID); wgErr != nil {
			logx.Warn("windscribe probe WgConfigs/connect failed host=%s err=%s", node.Hostname, logx.Err(wgErr))
			// Skip WG candidates when key registration failed so we don't report bogus unregistered timeouts.
			probeAcc.WGPrivateKey = ""
		}
		wgCancel()
	}
	probeCtx, cancel := context.WithTimeout(r.Context(), 35*time.Second)
	defer cancel()
	report := windscribe.ProbeProtocols(probeCtx, probeAcc, node, windscribeProtocolProbeFn)
	writeJSON(w, http.StatusOK, report)
}
