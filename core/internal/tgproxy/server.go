package tgproxy

import (
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/egress"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/hellosplit"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/logx"
)

// Config controls the standalone Telegram MTProto FakeTLS & SOCKS5 proxy.
type Config struct {
	ListenAddr          string
	SocksListenAddr     string
	Secret              string
	ExtraSecrets        []string
	MediaRescue         bool
	AllowPort80Fallback bool
	UseTLSSplit         bool
	TLSSplitMode        string
	CFWorkerURL         string
	CFWorkerToken       string
	CustomGatewayHosts  []string
	PoolSize            int
	WarmupOnStart       bool

	// Optional test hooks (nil in production).
	BaseDial      func(ctx context.Context, network, addr string) (net.Conn, error)
	TestWSBaseURL string // e.g. "ws://127.0.0.1:9999" or "wss://127.0.0.1:9999" for offline tests
	InsecureTLS   bool
}

// Stats reports live Telegram proxy telemetry and deep links.
type Stats struct {
	Running         bool   `json:"running"`
	ListenAddr      string `json:"listen_addr"`
	SocksListenAddr string `json:"socks_listen_addr,omitempty"`
	ActiveConns     int64  `json:"active_conns"`
	TotalConns      int64  `json:"total_conns"`
	BytesUp         int64  `json:"bytes_up"`
	BytesDown       int64  `json:"bytes_down"`
	PoolHits        int64  `json:"pool_hits"`
	PoolMisses      int64  `json:"pool_misses"`
	MediaRescueHits int64  `json:"media_rescue_hits"`
	BadConns        int64  `json:"bad_conns"`
	MediaRescue     bool   `json:"media_rescue"`
	FakeTLSActive   bool   `json:"faketls_active"`
	MTProtoLink     string `json:"mtproto_link,omitempty"`
	TMeLink         string `json:"tme_link,omitempty"`
	SocksLink       string `json:"socks_link,omitempty"`
	LastError       string `json:"last_error,omitempty"`
}

// Server serves local Telegram MTProto (FakeTLS/dd) and optional SOCKS5 relay.
type Server struct {
	cfg        Config
	secretMu   sync.RWMutex
	secret     ParsedSecret
	extraSecs  []ParsedSecret
	pool       *WsPool
	mtListener net.Listener
	sxListener net.Listener

	extraMu        sync.Mutex
	extraListeners map[string]net.Listener
	extraPorts     map[string]int

	ctx    context.Context
	cancel context.CancelFunc
	wg     sync.WaitGroup

	activeConns     atomic.Int64
	totalConns      atomic.Int64
	bytesUp         atomic.Int64
	bytesDown       atomic.Int64
	mediaRescueHits atomic.Int64
	badConns        atomic.Int64
	ipRotateIdx     atomic.Uint64
	lastSuccessAt   atomic.Int64

	lastErrMu sync.RWMutex
	lastErr   string
	lastErrAt time.Time

	cleanIPMu    sync.RWMutex
	cleanIPCache map[string]cachedCleanIPs
}

type cachedCleanIPs struct {
	ips       []string
	expiresAt time.Time
}

// Start launches the MTProto listener (and optional SOCKS5 listener) and returns
// the bound Server. Call Stop() to terminate all listeners and active bridges.
func Start(parent context.Context, cfg Config) (*Server, error) {
	if cfg.ListenAddr == "" {
		cfg.ListenAddr = "127.0.0.1:1443"
	}
	realSecret, _, err := EnsureRealSecret(cfg.Secret)
	if err != nil {
		return nil, err
	}
	cfg.Secret = realSecret
	parsedSecret, err := ParseSecret(cfg.Secret)
	if err != nil {
		return nil, err
	}
	if cfg.PoolSize <= 0 {
		if cfg.MediaRescue {
			cfg.PoolSize = 4
		} else {
			cfg.PoolSize = 2
		}
	}
	if cfg.TLSSplitMode == "" {
		cfg.TLSSplitMode = hellosplit.Record
	}

	mtLn, err := net.Listen("tcp", cfg.ListenAddr)
	if err != nil {
		return nil, fmt.Errorf("tgproxy: listen %s: %w", cfg.ListenAddr, err)
	}

	var sxLn net.Listener
	if strings.TrimSpace(cfg.SocksListenAddr) != "" {
		sxLn, err = net.Listen("tcp", cfg.SocksListenAddr)
		if err != nil {
			_ = mtLn.Close()
			return nil, fmt.Errorf("tgproxy: listen socks5 %s: %w", cfg.SocksListenAddr, err)
		}
	}

	var parsedExtras []ParsedSecret
	for _, rawEx := range cfg.ExtraSecrets {
		if !IsPlaceholderSecret(rawEx) {
			if pe, perr := ParseSecret(rawEx); perr == nil && !strings.EqualFold(pe.Hex, parsedSecret.Hex) {
				parsedExtras = append(parsedExtras, pe)
			}
		}
	}

	ctx, cancel := context.WithCancel(parent)
	s := &Server{
		cfg:            cfg,
		secret:         parsedSecret,
		extraSecs:      parsedExtras,
		mtListener:     mtLn,
		sxListener:     sxLn,
		extraListeners: make(map[string]net.Listener),
		extraPorts:     make(map[string]int),
		ctx:            ctx,
		cancel:         cancel,
	}
	s.pool = NewWsPool(ctx, cfg.PoolSize, s.dialGatewayWS)
	if cfg.WarmupOnStart {
		s.pool.Warmup(cfg.MediaRescue)
	}

	s.wg.Add(1)
	go s.acceptLoop(mtLn, s.handleMTProtoConn)

	if sxLn != nil {
		s.wg.Add(1)
		go s.acceptLoop(sxLn, s.handleSocksConn)
	}
	s.syncExtraListeners(parsedExtras)

	logx.Info("tgproxy started mtproto=%s socks=%s media_rescue=%v port80=%v",
		mtLn.Addr().String(), s.SocksAddr(), cfg.MediaRescue, cfg.AllowPort80Fallback)
	return s, nil
}

// MTProtoAddr returns the actual bound MTProto address (useful for ":0" tests).
func (s *Server) MTProtoAddr() string {
	if s == nil || s.mtListener == nil {
		return ""
	}
	return s.mtListener.Addr().String()
}

// SocksAddr returns the bound SOCKS5 address, or "" when disabled.
func (s *Server) SocksAddr() string {
	if s == nil || s.sxListener == nil {
		return ""
	}
	return s.sxListener.Addr().String()
}

// Stop closes listeners, pre-warmed sockets, and active connections cleanly.
func (s *Server) Stop() {
	if s == nil {
		return
	}
	s.cancel()
	if s.mtListener != nil {
		_ = s.mtListener.Close()
	}
	if s.sxListener != nil {
		_ = s.sxListener.Close()
	}
	s.extraMu.Lock()
	for k, ln := range s.extraListeners {
		_ = ln.Close()
		delete(s.extraListeners, k)
		delete(s.extraPorts, k)
	}
	s.extraMu.Unlock()
	if s.pool != nil {
		s.pool.Close()
	}
	s.wg.Wait()
}

// PortForSecret returns the dedicated bound TCP port for a given MTProto secret hex,
// or 0 if not bound. Primary secret uses the primary mtListener port; each extra
// secret gets its own dedicated listener & port so multiple proxies never collide.
func (s *Server) PortForSecret(secretHex string) int {
	if s == nil {
		return 0
	}
	sec := s.CurrentSecret()
	if strings.EqualFold(strings.TrimSpace(secretHex), sec.Hex) && s.mtListener != nil {
		if _, pStr, err := net.SplitHostPort(s.mtListener.Addr().String()); err == nil {
			if p, err := strconv.Atoi(pStr); err == nil {
				return p
			}
		}
	}
	s.extraMu.Lock()
	defer s.extraMu.Unlock()
	return s.extraPorts[strings.ToLower(strings.TrimSpace(secretHex))]
}

func (s *Server) syncExtraListeners(extras []ParsedSecret) {
	if s == nil || s.mtListener == nil || s.ctx.Err() != nil {
		return
	}
	host, basePortStr, err := net.SplitHostPort(s.mtListener.Addr().String())
	if err != nil {
		return
	}
	basePort, _ := strconv.Atoi(basePortStr)
	ephemeralTest := strings.HasSuffix(strings.TrimSpace(s.cfg.ListenAddr), ":0")

	primaryHex := strings.ToLower(s.CurrentSecret().Hex)
	desired := make(map[string]int, len(extras))
	var ordered []string
	for _, ex := range extras {
		k := strings.ToLower(ex.Hex)
		if k == "" || k == primaryHex {
			continue
		}
		if _, seen := desired[k]; !seen {
			desired[k] = len(ordered) + 1
			ordered = append(ordered, k)
		}
	}

	s.extraMu.Lock()
	defer s.extraMu.Unlock()
	if s.extraListeners == nil {
		s.extraListeners = make(map[string]net.Listener)
	}
	if s.extraPorts == nil {
		s.extraPorts = make(map[string]int)
	}
	for k, ln := range s.extraListeners {
		if _, keep := desired[k]; !keep {
			_ = ln.Close()
			delete(s.extraListeners, k)
			delete(s.extraPorts, k)
		}
	}
	for _, k := range ordered {
		if _, exists := s.extraListeners[k]; exists {
			continue
		}
		offset := desired[k]
		var ln net.Listener
		if !ephemeralTest && basePort > 0 {
			ln, _ = net.Listen("tcp", net.JoinHostPort(host, strconv.Itoa(basePort+offset)))
		}
		if ln == nil {
			var lerr error
			ln, lerr = net.Listen("tcp", net.JoinHostPort(host, "0"))
			if lerr != nil {
				continue
			}
		}
		port := 0
		if _, pStr, err := net.SplitHostPort(ln.Addr().String()); err == nil {
			port, _ = strconv.Atoi(pStr)
		}
		s.extraListeners[k] = ln
		s.extraPorts[k] = port
		s.wg.Add(1)
		go s.acceptLoop(ln, s.handleMTProtoConn)
	}
}

// ResetPool clears standby WebSocket connections after a network/TUN transition.
func (s *Server) ResetPool() {
	if s == nil || s.pool == nil {
		return
	}
	s.pool.Reset()
	if s.cfg.WarmupOnStart {
		s.pool.Warmup(s.cfg.MediaRescue)
	}
}

// CurrentSecret returns the active primary MTProto secret in a thread-safe manner.
func (s *Server) CurrentSecret() ParsedSecret {
	if s == nil {
		return ParsedSecret{}
	}
	s.secretMu.RLock()
	defer s.secretMu.RUnlock()
	return s.secret
}

// AllSecrets returns the primary secret followed by any extra generated proxy secrets
// so multiple local Telegram proxies stay simultaneously usable on the same listener.
func (s *Server) AllSecrets() []ParsedSecret {
	if s == nil {
		return nil
	}
	s.secretMu.RLock()
	defer s.secretMu.RUnlock()
	out := make([]ParsedSecret, 0, 1+len(s.extraSecs))
	if len(s.secret.Raw) > 0 {
		out = append(out, s.secret)
	}
	out = append(out, s.extraSecs...)
	return out
}

// SetSecret atomically updates the primary MTProto secret while retaining the
// previous secret in the keyring so existing proxies added in Telegram keep working.
func (s *Server) SetSecret(parsed ParsedSecret) {
	if s == nil {
		return
	}
	s.secretMu.Lock()
	prev := s.secret
	s.secret = parsed
	if len(prev.Raw) > 0 && !strings.EqualFold(prev.Hex, parsed.Hex) {
		dup := false
		for _, ex := range s.extraSecs {
			if strings.EqualFold(ex.Hex, prev.Hex) {
				dup = true
				break
			}
		}
		if !dup {
			s.extraSecs = append([]ParsedSecret{prev}, s.extraSecs...)
			if len(s.extraSecs) > 12 {
				s.extraSecs = s.extraSecs[:12]
			}
		}
	}
	extrasCopy := append([]ParsedSecret(nil), s.extraSecs...)
	s.secretMu.Unlock()
	s.syncExtraListeners(extrasCopy)
}

// SetKeyring updates both the primary secret and the extra secret list atomically.
func (s *Server) SetKeyring(primary ParsedSecret, extras []ParsedSecret) {
	if s == nil {
		return
	}
	s.secretMu.Lock()
	s.secret = primary
	s.extraSecs = append([]ParsedSecret(nil), extras...)
	s.secretMu.Unlock()
	s.syncExtraListeners(extras)
}

// Stats returns a snapshot of current counters and one-tap connect deep links.
func (s *Server) Stats() Stats {
	if s == nil {
		return Stats{}
	}
	sec := s.CurrentSecret()
	st := Stats{
		Running:         s.ctx.Err() == nil,
		ListenAddr:      s.MTProtoAddr(),
		SocksListenAddr: s.SocksAddr(),
		ActiveConns:     s.activeConns.Load(),
		TotalConns:      s.totalConns.Load(),
		BytesUp:         s.bytesUp.Load(),
		BytesDown:       s.bytesDown.Load(),
		PoolHits:        s.pool.hits.Load(),
		PoolMisses:      s.pool.misses.Load(),
		MediaRescueHits: s.mediaRescueHits.Load(),
		BadConns:        s.badConns.Load(),
		MediaRescue:     s.cfg.MediaRescue,
		FakeTLSActive:   sec.Type == SecretFakeTLS,
		LastError:       s.lastError(),
	}
	if h, pStr, err := net.SplitHostPort(st.ListenAddr); err == nil {
		if p, err := strconv.Atoi(pStr); err == nil {
			st.MTProtoLink = BuildTGProxyLink(h, p, sec.Hex)
			st.TMeLink = BuildTMeProxyLink(h, p, sec.Hex)
		}
	}
	if st.SocksListenAddr != "" {
		if h, pStr, err := net.SplitHostPort(st.SocksListenAddr); err == nil {
			if p, err := strconv.Atoi(pStr); err == nil {
				st.SocksLink = BuildTGSocksLink(h, p, "", "")
			}
		}
	}
	return st
}

func (s *Server) setLastError(err error) {
	if err == nil {
		return
	}
	s.lastErrMu.Lock()
	s.lastErr = err.Error()
	s.lastErrAt = time.Now()
	s.lastErrMu.Unlock()
}

func (s *Server) clearLastError() {
	s.lastErrMu.Lock()
	s.lastErr = ""
	s.lastErrAt = time.Time{}
	s.lastErrMu.Unlock()
}

func (s *Server) markSuccess() {
	s.lastSuccessAt.Store(time.Now().UnixNano())
	s.clearLastError()
}

func (s *Server) lastError() string {
	s.lastErrMu.RLock()
	msg := s.lastErr
	at := s.lastErrAt
	s.lastErrMu.RUnlock()
	if msg == "" {
		return ""
	}
	// If another session succeeded after this error or data is actively flowing,
	// suppress transient per-socket retry errors so UI stays calm & accurate.
	if ls := s.lastSuccessAt.Load(); ls > 0 && time.Unix(0, ls).After(at) {
		return ""
	}
	if !at.IsZero() && time.Since(at) > 8*time.Second && s.activeConns.Load() > 0 && s.bytesDown.Load() > 0 {
		return ""
	}
	return msg
}

// resolveCleanIP resolves host over encrypted DoH, skipping recently aborted IPs
// and rotating across healthy non-188.114.* Cloudflare CDN edges.
func (s *Server) resolveCleanIP(ctx context.Context, host string) string {
	now := time.Now()
	s.cleanIPMu.RLock()
	var ips []string
	if entry, ok := s.cleanIPCache[host]; ok && now.Before(entry.expiresAt) && len(entry.ips) > 0 {
		ips = append([]string(nil), entry.ips...)
	}
	s.cleanIPMu.RUnlock()

	if len(ips) == 0 {
		var err error
		ips, err = hellosplit.LookupA(ctx, host)
		if err != nil || len(ips) == 0 {
			return ""
		}
		s.cleanIPMu.Lock()
		if s.cleanIPCache == nil {
			s.cleanIPCache = make(map[string]cachedCleanIPs)
		}
		s.cleanIPCache[host] = cachedCleanIPs{
			ips:       append([]string(nil), ips...),
			expiresAt: now.Add(3 * time.Minute),
		}
		s.cleanIPMu.Unlock()
	}
	var preferred []string
	var secondary []string
	for _, ip := range ips {
		ip = strings.TrimSpace(ip)
		if ip == "" || (s.pool != nil && s.pool.IsBadIP(ip)) {
			continue
		}
		if strings.HasPrefix(ip, "188.114.") {
			secondary = append(secondary, ip)
		} else {
			preferred = append(preferred, ip)
		}
	}
	idx := s.ipRotateIdx.Add(1) - 1
	if len(preferred) > 0 {
		return net.JoinHostPort(preferred[int(idx)%len(preferred)], "443")
	}
	if len(secondary) > 0 {
		return net.JoinHostPort(secondary[int(idx)%len(secondary)], "443")
	}
	return ""
}

func (s *Server) acceptLoop(ln net.Listener, handler func(net.Conn)) {
	defer s.wg.Done()
	for {
		c, err := ln.Accept()
		if err != nil {
			return
		}
		if tc, ok := c.(*net.TCPConn); ok {
			_ = tc.SetNoDelay(true)
			_ = tc.SetKeepAlive(true)
			_ = tc.SetKeepAlivePeriod(30 * time.Second)
			_ = tc.SetReadBuffer(256 * 1024)
			_ = tc.SetWriteBuffer(256 * 1024)
		}
		s.wg.Add(1)
		go func(conn net.Conn) {
			defer s.wg.Done()
			defer conn.Close()
			s.totalConns.Add(1)
			s.activeConns.Add(1)
			defer s.activeConns.Add(-1)
			handler(conn)
		}(c)
	}
}

func (s *Server) dialGatewayWS(ctx context.Context, dc int, isMedia bool) (*WSConn, string, error) {
	if s.cfg.TestWSBaseURL != "" {
		base := strings.TrimRight(s.cfg.TestWSBaseURL, "/")
		rawURL := fmt.Sprintf("%s/apiws?dc=%d&media=%t", base, dc, isMedia)
		ws, err := DialWS(ctx, WSDialOptions{
			RawURL:       rawURL,
			Subprotocols: []string{"binary"},
			InsecureTLS:  s.cfg.InsecureTLS,
			BaseDial:     s.cfg.BaseDial,
			Timeout:      8 * time.Second,
		})
		return ws, rawURL, err
	}

	if workerURL := strings.TrimSpace(s.cfg.CFWorkerURL); workerURL != "" {
		directIP := DefaultDirectDCIP(dc, isMedia)
		if ws, err := s.dialWorkerRelay(workerURL, directIP, 443); err == nil {
			if isMedia && s.cfg.MediaRescue {
				s.mediaRescueHits.Add(1)
			}
			return ws, workerURL, nil
		}
	}

	domains := s.candidateHosts(dc, isMedia)
	schemes := []struct {
		scheme string
		port   string
	}{
		{scheme: "wss", port: "443"},
	}
	if s.cfg.AllowPort80Fallback {
		schemes = append(schemes, struct {
			scheme string
			port   string
		}{scheme: "ws", port: "80"})
	}

	targetIP := DefaultDCTargetIP(dc, isMedia)
	var lastErr error

	// Fast-path Happy Eyeballs (Mirrly architecture): race Cloudflare-fronted Flowseal
	// CDN WebSocket edges (which bypass AS62041/AS44907 Telegram IP blocks on mobile &
	// strict ISPs) alongside Telegram's direct Anycast WebSocket IP simultaneously.
	if s.cfg.BaseDial == nil {
		type raceAttempt struct {
			host        string
			connectAddr string
			useSplit    bool
			viaDoH      bool
		}
		var attempts []raceAttempt
		flowseal := DefaultFlowsealDomains(dc)
		if len(flowseal) > 0 {
			attempts = append(attempts, raceAttempt{host: flowseal[0], useSplit: true, viaDoH: true})
		}
		if len(flowseal) > 1 {
			attempts = append(attempts, raceAttempt{host: flowseal[1], useSplit: true, viaDoH: true})
		}
		if len(flowseal) > 2 {
			attempts = append(attempts, raceAttempt{host: flowseal[2], useSplit: false, viaDoH: true})
		}
		if targetIP != "" && len(domains) > 0 && (s.pool == nil || !s.pool.IsBadIP(targetIP)) {
			attempts = append(attempts,
				raceAttempt{host: domains[0], connectAddr: net.JoinHostPort(targetIP, "443"), useSplit: true},
			)
		}
		if len(flowseal) > 3 {
			attempts = append(attempts, raceAttempt{host: flowseal[3], useSplit: true, viaDoH: true})
		}

		if len(attempts) > 0 {
			type raceRes struct {
				ws   *WSConn
				host string
				err  error
			}
			raceCtx, cancelRace := context.WithTimeout(ctx, 6*time.Second)
			ch := make(chan raceRes, len(attempts))
			for idx, att := range attempts {
				if s.pool != nil && s.pool.IsInCooldown(att.host) {
					ch <- raceRes{err: errors.New("cooldown")}
					continue
				}
				go func(delay time.Duration, a raceAttempt) {
					if delay > 0 {
						t := time.NewTimer(delay)
						select {
						case <-raceCtx.Done():
							t.Stop()
							ch <- raceRes{err: raceCtx.Err()}
							return
						case <-t.C:
						}
					}
					cAddr := a.connectAddr
					if a.viaDoH && cAddr == "" {
						cAddr = s.resolveCleanIP(raceCtx, a.host)
					}
					ws, err := DialWS(raceCtx, WSDialOptions{
						RawURL:       fmt.Sprintf("wss://%s/apiws", a.host),
						ConnectAddr:  cAddr,
						Subprotocols: []string{"binary"},
						UseTLSSplit:  a.useSplit,
						TLSSplitMode: s.cfg.TLSSplitMode,
						Timeout:      5 * time.Second,
						InsecureTLS:  s.cfg.InsecureTLS,
					})
					ch <- raceRes{ws: ws, host: a.host, err: err}
				}(time.Duration(idx)*30*time.Millisecond, att)
			}
			var winner *WSConn
			var winnerHost string
			for range attempts {
				res := <-ch
				if res.err == nil && res.ws != nil {
					if winner == nil {
						winner = res.ws
						winnerHost = res.host
						cancelRace()
					} else {
						_ = res.ws.Close()
					}
				} else if res.err != nil && !errors.Is(res.err, context.Canceled) {
					lastErr = res.err
					if IsCooldownError(res.err) && s.pool != nil && res.host != "" {
						s.pool.MarkCooldown(res.host, 45*time.Second)
					}
				}
			}
			cancelRace()
			if winner != nil {
				PromoteFlowsealHost(winnerHost)
				if isMedia && s.cfg.MediaRescue {
					s.mediaRescueHits.Add(1)
				}
				return winner, winnerHost, nil
			}
		}
	}

	for _, host := range domains {
		if s.pool != nil && s.pool.IsInCooldown(host) {
			continue
		}
		for _, sc := range schemes {
			rawURL := fmt.Sprintf("%s://%s/apiws", sc.scheme, host)
			opts := WSDialOptions{
				RawURL:       rawURL,
				Subprotocols: []string{"binary"},
				UseTLSSplit:  sc.scheme == "wss" && s.cfg.UseTLSSplit,
				TLSSplitMode: s.cfg.TLSSplitMode,
				Timeout:      5 * time.Second,
				InsecureTLS:  s.cfg.InsecureTLS,
				BaseDial:     s.cfg.BaseDial,
			}
			// Fallback 1: resolve host via DoH + HelloSplit if BaseDial isn't overridden in tests.
			if s.cfg.BaseDial == nil && sc.scheme == "wss" {
				if ips, derr := hellosplit.LookupA(ctx, host); derr == nil {
					for _, ip := range ips {
						if ip == targetIP || (s.pool != nil && s.pool.IsBadIP(ip)) {
							continue
						}
						dohOpts := opts
						dohOpts.ConnectAddr = net.JoinHostPort(ip, sc.port)
						dohOpts.UseTLSSplit = true
						if ws3, err3 := DialWS(ctx, dohOpts); err3 == nil {
							if isMedia && s.cfg.MediaRescue {
								s.mediaRescueHits.Add(1)
							}
							return ws3, host, nil
						} else {
							lastErr = err3
						}
					}
				}
			}
			ws, err := DialWS(ctx, opts)
			if err == nil {
				if isMedia && s.cfg.MediaRescue {
					s.mediaRescueHits.Add(1)
				}
				return ws, host, nil
			}
			lastErr = err
			if IsCooldownError(err) && s.pool != nil {
				s.pool.MarkCooldown(host, 45*time.Second)
			}
		}
	}
	if lastErr == nil {
		lastErr = errors.New("tgproxy: no healthy gateway endpoints")
	}
	return nil, "", lastErr
}

func (s *Server) candidateHosts(dc int, isMedia bool) []string {
	var out []string
	seen := make(map[string]struct{})
	add := func(h string) {
		h = strings.TrimSpace(h)
		if h == "" {
			return
		}
		if _, ok := seen[h]; ok {
			return
		}
		seen[h] = struct{}{}
		out = append(out, h)
	}
	if isMedia && s.cfg.MediaRescue {
		// Standard Anycast domains first when Media Rescue prioritizes -1 shards.
		for _, d := range DefaultDCDomains(dc, true) {
			add(d)
		}
	}
	for _, base := range s.cfg.CustomGatewayHosts {
		base = strings.TrimPrefix(strings.TrimSpace(base), "https://")
		base = strings.TrimPrefix(base, "http://")
		base = strings.TrimSuffix(base, "/")
		if base == "" {
			continue
		}
		if strings.HasPrefix(base, "kws") {
			add(base)
		} else {
			add(fmt.Sprintf("kws%d.%s", dc, base))
		}
	}
	for _, d := range DefaultDCDomains(dc, false) {
		add(d)
	}
	for _, fd := range DefaultFlowsealDomains(dc) {
		add(fd)
	}
	return out
}

func (s *Server) handleMTProtoConn(conn net.Conn) {
	_ = conn.SetReadDeadline(time.Now().Add(10 * time.Second))
	var initial5 [5]byte
	if _, err := io.ReadFull(conn, initial5[:]); err != nil {
		return
	}

	var handshake [64]byte
	var extraInitial []byte
	isFakeTLS := false

	keyring := s.AllSecrets()
	if len(keyring) == 0 {
		keyring = []ParsedSecret{s.CurrentSecret()}
	}

	if IsTLSHandshake(initial5[:]) {
		isFakeTLS = true
		err := HandleFakeTLSHandshakeMatch(conn, initial5[:], func(sni string, matchHMAC func([]byte) bool) []byte {
			if matchHMAC != nil {
				for _, cand := range keyring {
					if cand.Type == SecretFakeTLS && matchHMAC(cand.Raw) {
						return cand.Raw
					}
				}
			}
			if sni != "" {
				for _, cand := range keyring {
					if cand.Type == SecretFakeTLS && strings.EqualFold(cand.TLSDomain, sni) {
						return cand.Raw
					}
				}
			}
			return nil
		})
		if err != nil {
			s.badConns.Add(1)
			// Only record genuine handshake/cipher errors; client closing an idle pre-probe
			// socket cleanly during TLS ClientHello is normal under Telegram multi-socket dialing.
			if !IsDeadNetworkError(err) {
				s.setLastError(err)
			}
			return
		}
		var appBuf []byte
		for len(appBuf) < 64 {
			rec, err := ReadTLSAppData(conn)
			if err != nil {
				s.badConns.Add(1)
				if !IsDeadNetworkError(err) {
					s.setLastError(err)
				}
				return
			}
			appBuf = append(appBuf, rec...)
		}
		copy(handshake[:], appBuf[:64])
		if len(appBuf) > 64 {
			extraInitial = appBuf[64:]
		}
	} else {
		copy(handshake[:5], initial5[:])
		if _, err := io.ReadFull(conn, handshake[5:]); err != nil {
			s.badConns.Add(1)
			return
		}
	}
	_ = conn.SetReadDeadline(time.Time{})

	if IsHTTPTransport(handshake[:]) {
		_, _ = io.WriteString(conn, "HTTP/1.1 404 Not Found\r\nConnection: close\r\n\r\n")
		return
	}

	var (
		cltDec  *TrackedStream
		cltEnc  *TrackedStream
		proto   uint32
		dc      int
		isMedia bool
		err     error
	)
	for _, cand := range keyring {
		cltDec, cltEnc, proto, dc, isMedia, err = ParseClientHandshake(handshake, cand.Raw)
		if err == nil {
			break
		}
	}
	// Also accept unkeyed obfuscated2 frames when a client connects without a secret.
	if err != nil && !isFakeTLS {
		cltDec, cltEnc, proto, dc, isMedia, err = ParseClientHandshake(handshake, nil)
	}
	if err != nil {
		s.badConns.Add(1)
		// Only surface proto-tag mismatches when no proxy session has ever succeeded yet;
		// stray probes or clients reconnecting with an older secret should not mask a live proxy.
		if s.activeConns.Load() <= 1 && s.lastSuccessAt.Load() == 0 {
			s.setLastError(err)
		}
		return
	}

	s.relayMTProtoSession(conn, proto, dc, isMedia, isFakeTLS, extraInitial, cltDec, cltEnc)
}

func (s *Server) acquireRelayWS(dc int, isMedia bool, relayInit [64]byte) (*WSConn, string, bool, error) {
	dialCtx, cancel := context.WithTimeout(s.ctx, 12*time.Second)
	ws, dom, fromPool, err := s.pool.Acquire(dialCtx, dc, isMedia)
	cancel()
	if err != nil {
		return nil, "", false, err
	}
	if err := ws.SendBinary(relayInit[:]); err != nil {
		if s.pool != nil {
			s.pool.MarkCooldown(dom, 30*time.Second)
			s.pool.MarkBadIP(ws.RemoteIP(), 2*time.Minute)
		}
		_ = ws.Close()
		retryCtx, retryCancel := context.WithTimeout(s.ctx, 12*time.Second)
		ws2, dom2, err2 := s.dialGatewayWS(retryCtx, dc, isMedia)
		retryCancel()
		if err2 != nil {
			return nil, "", false, err2
		}
		if err2 := ws2.SendBinary(relayInit[:]); err2 != nil {
			if s.pool != nil {
				s.pool.MarkCooldown(dom2, 30*time.Second)
				s.pool.MarkBadIP(ws2.RemoteIP(), 2*time.Minute)
			}
			_ = ws2.Close()
			return nil, "", false, err2
		}
		return ws2, dom2, false, nil
	}
	return ws, dom, fromPool, nil
}

// relayMTProtoSession bridges a client MTProto stream over the WebSocket pool.
// If a pooled or edge WebSocket drops/aborts before delivering the first
// server response byte, it transparently blacklists that endpoint IP and
// retries once on a fresh connection without tearing down Telegram's socket.
func (s *Server) relayMTProtoSession(
	conn net.Conn,
	proto uint32,
	dc int,
	isMedia bool,
	isFakeTLS bool,
	extraInitial []byte,
	cltDec, cltEnc *TrackedStream,
) {
	signedDC := dc
	if isMedia && signedDC > 0 && signedDC != 203 {
		signedDC = -signedDC
	}
	relayInit, tgEnc, tgDec, err := BuildRelayHandshake(proto, signedDC)
	if err != nil {
		s.setLastError(err)
		return
	}

	ws, dom, fromPool, err := s.acquireRelayWS(dc, isMedia, relayInit)
	if err != nil {
		s.setLastError(err)
		return
	}
	defer func() {
		if ws != nil {
			_ = ws.Close()
		}
	}()

	ctx, cancel := context.WithCancel(s.ctx)
	defer cancel()

	bufSize := 64 * 1024
	if isMedia && s.cfg.MediaRescue {
		bufSize = 256 * 1024
	}

	plainCh := make(chan []byte, 16)
	go func() {
		defer close(plainCh)
		if len(extraInitial) > 0 {
			dec := make([]byte, len(extraInitial))
			cltDec.XORKeyStream(dec, extraInitial)
			select {
			case plainCh <- dec:
			case <-ctx.Done():
				return
			}
		}
		buf := make([]byte, bufSize)
		for ctx.Err() == nil {
			var chunk []byte
			if isFakeTLS {
				_ = conn.SetReadDeadline(time.Now().Add(120 * time.Second))
				rec, err := ReadTLSAppData(conn)
				if err != nil || len(rec) == 0 {
					return
				}
				chunk = rec
			} else {
				_ = conn.SetReadDeadline(time.Now().Add(120 * time.Second))
				n, err := conn.Read(buf)
				if n > 0 {
					chunk = buf[:n]
				}
				if err != nil {
					return
				}
			}
			dec := make([]byte, len(chunk))
			cltDec.XORKeyStream(dec, chunk)
			select {
			case plainCh <- dec:
			case <-ctx.Done():
				return
			}
		}
	}()

	type wsReadEv struct {
		gen  int
		data []byte
		err  error
	}
	startWSReader := func(gen int, w *WSConn) <-chan wsReadEv {
		ch := make(chan wsReadEv, 16)
		go func() {
			defer close(ch)
			for ctx.Err() == nil {
				data, err := w.ReadBinary(120 * time.Second)
				if err != nil || len(data) == 0 {
					select {
					case ch <- wsReadEv{gen: gen, err: err}:
					case <-ctx.Done():
					}
					return
				}
				select {
				case ch <- wsReadEv{gen: gen, data: data}:
				case <-ctx.Done():
					return
				}
			}
		}()
		return ch
	}

	splitter := NewMsgSplitter(proto)
	var plainHistory []byte
	const maxReplayBuf = 64 * 1024
	const maxPreResponseRetries = 2
	sentDownstream := false
	retries := 0
	wsGen := 1
	wsCh := startWSReader(wsGen, ws)

	retryFresh := func(causeErr error) bool {
		if sentDownstream || retries >= maxPreResponseRetries || len(plainHistory) > maxReplayBuf {
			if !sentDownstream && causeErr != nil && retries >= maxPreResponseRetries {
				s.setLastError(causeErr)
			}
			return false
		}
		retries++
		if s.pool != nil {
			s.pool.MarkCooldown(dom, 45*time.Second)
			s.pool.MarkBadIP(ws.RemoteIP(), 5*time.Minute)
		}
		_ = ws.Close()

		retryCtx, retryCancel := context.WithTimeout(ctx, 10*time.Second)
		ws2, dom2, err2 := s.dialGatewayWS(retryCtx, dc, isMedia)
		retryCancel()
		if err2 != nil {
			s.setLastError(err2)
			ws = nil
			return false
		}
		relayInit2, tgEnc2, tgDec2, err2 := BuildRelayHandshake(proto, signedDC)
		if err2 != nil {
			_ = ws2.Close()
			s.setLastError(err2)
			ws = nil
			return false
		}
		if err2 := ws2.SendBinary(relayInit2[:]); err2 != nil {
			if s.pool != nil {
				s.pool.MarkCooldown(dom2, 45*time.Second)
				s.pool.MarkBadIP(ws2.RemoteIP(), 5*time.Minute)
			}
			_ = ws2.Close()
			s.setLastError(err2)
			ws = nil
			return false
		}
		splitter2 := NewMsgSplitter(proto)
		if len(plainHistory) > 0 {
			if frames := splitter2.ProcessPlain(plainHistory, tgEnc2); len(frames) > 0 {
				if err2 := ws2.SendBatch(frames); err2 != nil {
					_ = ws2.Close()
					s.setLastError(err2)
					ws = nil
					return false
				}
			}
		}
		ws = ws2
		dom = dom2
		tgEnc = tgEnc2
		tgDec = tgDec2
		splitter = splitter2
		wsGen++
		wsCh = startWSReader(wsGen, ws2)
		return true
	}

	_ = fromPool // keep parameter tracking clean for diagnostic readability
	var drainTimer *time.Timer
	var drainC <-chan time.Time
	startDrain := func() {
		plainCh = nil
		if drainTimer == nil {
			drainTimer = time.NewTimer(3 * time.Second)
			drainC = drainTimer.C
		}
	}
	defer func() {
		if drainTimer != nil {
			drainTimer.Stop()
		}
	}()
	for {
		select {
		case <-ctx.Done():
			return
		case <-drainC:
			return
		case plainChunk, ok := <-plainCh:
			if !ok {
				if tail := splitter.Flush(tgEnc); len(tail) > 0 && ws != nil {
					_ = ws.SendBatch(tail)
				}
				// Allow final server response frames to drain before closing WS.
				startDrain()
				continue
			}
			var combined []byte
			combined = plainChunk
			eofAfterBatch := false
			for i := 0; i < 8; i++ {
				select {
				case extra, more := <-plainCh:
					if !more {
						eofAfterBatch = true
						i = 8
						continue
					}
					combined = append(combined, extra...)
				default:
					i = 8
				}
			}
			s.bytesUp.Add(int64(len(combined)))
			if !sentDownstream && len(plainHistory)+len(combined) <= maxReplayBuf {
				plainHistory = append(plainHistory, combined...)
			}
			if frames := splitter.ProcessPlain(combined, tgEnc); len(frames) > 0 {
				if err := ws.SendBatch(frames); err != nil {
					if !retryFresh(err) {
						return
					}
				}
			}
			if eofAfterBatch {
				if tail := splitter.Flush(tgEnc); len(tail) > 0 && ws != nil {
					_ = ws.SendBatch(tail)
				}
				startDrain()
			}
		case ev, ok := <-wsCh:
			if !ok {
				if drainTimer != nil || !retryFresh(io.EOF) {
					return
				}
				continue
			}
			if ev.gen != wsGen {
				continue
			}
			if ev.err != nil || len(ev.data) == 0 {
				cause := ev.err
				if cause == nil {
					cause = io.EOF
				}
				if drainTimer != nil || !retryFresh(cause) {
					return
				}
				continue
			}
			if !sentDownstream {
				sentDownstream = true
				plainHistory = nil
				s.markSuccess()
			}
			s.bytesDown.Add(int64(len(ev.data)))
			tgDec.XORKeyStream(ev.data, ev.data)
			cltEnc.XORKeyStream(ev.data, ev.data)

			_ = conn.SetWriteDeadline(time.Now().Add(20 * time.Second))
			if isFakeTLS {
				if err := WriteTLSAppData(conn, ev.data); err != nil {
					return
				}
			} else {
				if _, err := conn.Write(ev.data); err != nil {
					return
				}
			}
		}
	}
}

func (s *Server) handleSocksConn(conn net.Conn) {
	_ = conn.SetReadDeadline(time.Now().Add(10 * time.Second))
	var greet [2]byte
	if _, err := io.ReadFull(conn, greet[:]); err != nil || greet[0] != 0x05 {
		return
	}
	methods := make([]byte, int(greet[1]))
	if _, err := io.ReadFull(conn, methods); err != nil {
		return
	}
	// Accept NO_AUTH (0x00).
	if _, err := conn.Write([]byte{0x05, 0x00}); err != nil {
		return
	}

	var req [4]byte
	if _, err := io.ReadFull(conn, req[:]); err != nil || req[0] != 0x05 {
		return
	}
	if req[1] != 0x01 { // Only CONNECT
		_, _ = conn.Write([]byte{0x05, 0x07, 0x00, 0x01, 0, 0, 0, 0, 0, 0})
		return
	}

	var host string
	switch req[3] {
	case 0x01:
		var ip [4]byte
		if _, err := io.ReadFull(conn, ip[:]); err != nil {
			return
		}
		host = net.IP(ip[:]).String()
	case 0x03:
		var dlen [1]byte
		if _, err := io.ReadFull(conn, dlen[:]); err != nil {
			return
		}
		dom := make([]byte, int(dlen[0]))
		if _, err := io.ReadFull(conn, dom); err != nil {
			return
		}
		host = string(dom)
	case 0x04:
		var ip [16]byte
		if _, err := io.ReadFull(conn, ip[:]); err != nil {
			return
		}
		host = net.IP(ip[:]).String()
	default:
		_, _ = conn.Write([]byte{0x05, 0x08, 0x00, 0x01, 0, 0, 0, 0, 0, 0})
		return
	}

	var pbuf [2]byte
	if _, err := io.ReadFull(conn, pbuf[:]); err != nil {
		return
	}
	port := int(binary.BigEndian.Uint16(pbuf[:]))
	_ = conn.SetReadDeadline(time.Time{})

	workerURL := strings.TrimSpace(s.cfg.CFWorkerURL)
	if s.cfg.TestWSBaseURL != "" && workerURL == "" {
		workerURL = s.cfg.TestWSBaseURL
	}
	if workerURL != "" {
		ws, err := s.dialWorkerRelay(workerURL, host, port)
		if err == nil {
			defer ws.Close()
			if _, err := conn.Write([]byte{0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0}); err != nil {
				return
			}
			s.bridgeRawWS(conn, ws)
			return
		}
		s.setLastError(err)
		if s.cfg.BaseDial != nil || s.cfg.TestWSBaseURL != "" {
			_, _ = conn.Write([]byte{0x05, 0x05, 0x00, 0x01, 0, 0, 0, 0, 0, 0})
			return
		}
		// Fall through to Flowseal native WebSocket DC bridge (or direct TCP)
		// if the configured CFWorkerURL is blocked or unreachable.
		logx.Debug("tgproxy socks5 worker relay failed, trying native fallback dst=%s:%d err=%v", host, port, err)
	}

	// Native WebSocket bridge for Telegram DC destinations when no custom Worker
	// is configured (Mirrly optimistic SOCKS5 -> obfuscated2 -> WSS pool bridge):
	// prevents blocked direct TCP connections to 149.154.x.x / 91.108.x.x on filtered ISPs.
	if s.cfg.BaseDial == nil {
		if dc, isMedia, ok := FindDCByTarget(host); ok {
			if _, err := conn.Write([]byte{0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0}); err != nil {
				return
			}
			_ = conn.SetReadDeadline(time.Now().Add(12 * time.Second))
			var handshake [64]byte
			if _, err := io.ReadFull(conn, handshake[:]); err != nil {
				return
			}
			_ = conn.SetReadDeadline(time.Time{})

			cltDec, cltEnc, proto, parsedDC, parsedMedia, err := ParseClientHandshake(handshake, nil)
			if err == nil {
				if parsedDC > 0 {
					dc = parsedDC
					isMedia = parsedMedia
				}
				s.relayMTProtoSession(conn, proto, dc, isMedia, false, nil, cltDec, cltEnc)
				return
			}
			// Client sent a non-obfuscated2 frame (e.g. HTTPS/TLS or plain MTProto) over SOCKS5:
			// forward the already-read 64-byte prefix over direct TCP instead of failing with invalid proto tag.
			dialTarget := net.JoinHostPort(host, strconv.Itoa(port))
			out, derr := egress.ClientDialer(8*time.Second).DialContext(s.ctx, "tcp", dialTarget)
			if derr != nil {
				return
			}
			defer out.Close()
			if _, werr := out.Write(handshake[:]); werr != nil {
				return
			}
			s.bytesUp.Add(int64(len(handshake)))
			s.relayTCPPair(conn, out)
			return
		}
	}

	// Direct TCP fallback when no Cloudflare Worker URL is configured (or custom BaseDial in tests).
	dialTarget := net.JoinHostPort(host, strconv.Itoa(port))
	var out net.Conn
	var err error
	if s.cfg.BaseDial != nil {
		out, err = s.cfg.BaseDial(s.ctx, "tcp", dialTarget)
	} else {
		out, err = egress.ClientDialer(8*time.Second).DialContext(s.ctx, "tcp", dialTarget)
	}
	if err != nil {
		_, _ = conn.Write([]byte{0x05, 0x05, 0x00, 0x01, 0, 0, 0, 0, 0, 0})
		return
	}
	defer out.Close()
	if _, err := conn.Write([]byte{0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0}); err != nil {
		return
	}

	s.relayTCPPair(conn, out)
}

func (s *Server) relayTCPPair(client, upstream net.Conn) {
	var wg sync.WaitGroup
	wg.Add(2)
	closeWrite := func(c net.Conn) {
		if cw, ok := c.(interface{ CloseWrite() error }); ok {
			_ = cw.CloseWrite()
		}
	}
	go func() {
		defer wg.Done()
		n, _ := io.Copy(upstream, client)
		s.bytesUp.Add(n)
		closeWrite(upstream)
	}()
	go func() {
		defer wg.Done()
		n, _ := io.Copy(client, upstream)
		s.bytesDown.Add(n)
		closeWrite(client)
	}()
	wg.Wait()
}

func (s *Server) dialWorkerRelay(workerBase, host string, port int) (*WSConn, error) {
	rawBase := strings.TrimSpace(workerBase)
	if !strings.Contains(rawBase, "://") {
		rawBase = "https://" + rawBase
	}
	u, err := url.Parse(rawBase)
	if err != nil {
		return nil, err
	}
	switch u.Scheme {
	case "http":
		u.Scheme = "ws"
	case "https", "":
		u.Scheme = "wss"
	}
	if u.Path == "" || u.Path == "/" {
		u.Path = "/apiws"
	}
	q := u.Query()
	q.Set("dst", host)
	q.Set("port", strconv.Itoa(port))
	u.RawQuery = q.Encode()

	headers := map[string]string{}
	if tok := strings.TrimSpace(s.cfg.CFWorkerToken); tok != "" {
		headers["X-Mirrly-Token"] = tok
		headers["Authorization"] = "Bearer " + tok
	}
	ctx, cancel := context.WithTimeout(s.ctx, 10*time.Second)
	defer cancel()
	return DialWS(ctx, WSDialOptions{
		RawURL:       u.String(),
		Headers:      headers,
		UseTLSSplit:  s.cfg.UseTLSSplit && u.Scheme == "wss",
		TLSSplitMode: s.cfg.TLSSplitMode,
		InsecureTLS:  s.cfg.InsecureTLS,
		BaseDial:     s.cfg.BaseDial,
		Timeout:      10 * time.Second,
	})
}

func (s *Server) bridgeRawWS(conn net.Conn, ws *WSConn) {
	ctx, cancel := context.WithCancel(s.ctx)
	defer cancel()
	var wg sync.WaitGroup
	wg.Add(2)
	go func() {
		defer wg.Done()
		defer cancel()
		buf := make([]byte, 64*1024)
		for ctx.Err() == nil {
			n, err := conn.Read(buf)
			if n > 0 {
				s.bytesUp.Add(int64(n))
				if err := ws.SendBinary(buf[:n]); err != nil {
					return
				}
			}
			if err != nil {
				return
			}
		}
	}()
	go func() {
		defer wg.Done()
		defer cancel()
		for ctx.Err() == nil {
			data, err := ws.ReadBinary(120 * time.Second)
			if err != nil || len(data) == 0 {
				return
			}
			s.bytesDown.Add(int64(len(data)))
			s.markSuccess()
			if _, err := conn.Write(data); err != nil {
				return
			}
		}
	}()
	<-ctx.Done()
	_ = conn.Close()
	_ = ws.Close()
	wg.Wait()
}
