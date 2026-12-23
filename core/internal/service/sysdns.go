package service

import (
	"context"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"net/http"
	"net/netip"
	"strings"
	"sync"
	"time"

	"golang.org/x/net/dns/dnsmessage"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/config"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/logx"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/profiles"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/resolver"
)

// SystemDNSView describes the standalone DNS-only mode in /api/status.
type SystemDNSView struct {
	Active         bool                         `json:"active"`
	Mode           string                       `json:"mode,omitempty"`  // tunservice_encrypted_forwarder | tunservice_direct_dns | core_fallback
	Scope          string                       `json:"scope,omitempty"` // os_system | core_fallback
	PresetID       string                       `json:"preset_id,omitempty"`
	PresetName     string                       `json:"preset_name,omitempty"`
	Protocol       string                       `json:"protocol,omitempty"` // DoH | DoT | UDP
	LatencyMs      int                          `json:"latency_ms,omitempty"`
	LossPercent    int                          `json:"loss_percent,omitempty"`
	ListenAddr     string                       `json:"listen_addr,omitempty"`
	UpstreamSpecs  []string                     `json:"upstream_specs,omitempty"`
	UDPServers     []string                     `json:"udp_servers,omitempty"`
	FallbackReason string                       `json:"fallback_reason,omitempty"`
	AutoProbe      *profiles.SmartDNSAutoResult `json:"auto_probe,omitempty"`
}

// SystemDNSRequest selects a preset or automatic smart probe to apply via
// Power in the DNS scroll.
type SystemDNSRequest struct {
	Active        bool     `json:"active"`
	PresetID      string   `json:"preset_id,omitempty"`
	CustomServers []string `json:"custom_servers,omitempty"`
	RefreshAuto   bool     `json:"refresh_auto,omitempty"`
	ProbeDomain   string   `json:"probe_domain,omitempty"`
}

type sysDNSManager struct {
	opMu      sync.Mutex
	mu        sync.Mutex
	state     SystemDNSView
	lastAuto  *profiles.SmartDNSAutoResult
	fwd       *dnsForwarder
	probeHook func(profiles.DNSProbeOptions) profiles.DNSProbeOptions
}

func (m *sysDNSManager) view() *SystemDNSView {
	m.mu.Lock()
	defer m.mu.Unlock()
	if !m.state.Active && m.lastAuto == nil && m.state.PresetID == "" {
		return nil
	}
	cp := m.state
	cp.UpstreamSpecs = append([]string(nil), m.state.UpstreamSpecs...)
	cp.UDPServers = append([]string(nil), m.state.UDPServers...)
	if m.lastAuto != nil {
		autoCopy := *m.lastAuto
		cp.AutoProbe = &autoCopy
	}
	return &cp
}

type dnsForwarder struct {
	udp       net.PacketConn
	tcp       net.Listener
	udp6      net.PacketConn
	tcp6      net.Listener
	specMu    sync.RWMutex
	specs     []string
	bound53   bool
	bound53v6 bool
	ctx       context.Context
	cancel    context.CancelFunc
}

func (f *dnsForwarder) getSpecs() []string {
	f.specMu.RLock()
	out := append([]string(nil), f.specs...)
	f.specMu.RUnlock()
	return out
}

func (f *dnsForwarder) setSpecs(specs []string) {
	f.specMu.Lock()
	f.specs = append([]string(nil), specs...)
	f.specMu.Unlock()
}

func startDNSForwarder(specs []string) (*dnsForwarder, error) {
	ctx, cancel := context.WithCancel(context.Background())
	var udpConn net.PacketConn
	var err error

	// Prefer standard DNS port 127.0.0.1:53 (and [::1]:53 when available) so OS
	// DNS requests hit Core's encrypted DoH/DoT failover forwarder; gracefully
	// fall back to :0 when unprivileged or port 53 is already in use.
	udpConn, err = net.ListenPacket("udp", "127.0.0.1:53")
	if err == nil {
		tcpLn, tcpErr := net.Listen("tcp", "127.0.0.1:53")
		if tcpErr == nil {
			var udp6Conn net.PacketConn
			var tcp6Ln net.Listener
			bound53v6 := false
			if u6, u6Err := net.ListenPacket("udp6", "[::1]:53"); u6Err == nil {
				if t6, t6Err := net.Listen("tcp6", "[::1]:53"); t6Err == nil {
					udp6Conn = u6
					tcp6Ln = t6
					bound53v6 = true
				} else {
					_ = u6.Close()
				}
			}
			return launchForwarder(ctx, cancel, udpConn, tcpLn, udp6Conn, tcp6Ln, specs, true, bound53v6), nil
		}
		_ = udpConn.Close()
	}

	udpConn, err = net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		cancel()
		return nil, err
	}
	addr := udpConn.LocalAddr().(*net.UDPAddr)
	tcpLn, err := net.Listen("tcp", (&net.TCPAddr{IP: addr.IP, Port: addr.Port}).String())
	if err != nil {
		_ = udpConn.Close()
		// Retry once on another ephemeral port so UDP and TCP share the same port.
		udpConn, err = net.ListenPacket("udp", "127.0.0.1:0")
		if err != nil {
			cancel()
			return nil, err
		}
		addr = udpConn.LocalAddr().(*net.UDPAddr)
		tcpLn, err = net.Listen("tcp", (&net.TCPAddr{IP: addr.IP, Port: addr.Port}).String())
		if err != nil {
			_ = udpConn.Close()
			cancel()
			return nil, err
		}
	}
	return launchForwarder(ctx, cancel, udpConn, tcpLn, nil, nil, specs, false, false), nil
}

func launchForwarder(
	ctx context.Context,
	cancel context.CancelFunc,
	udpConn net.PacketConn,
	tcpLn net.Listener,
	udp6Conn net.PacketConn,
	tcp6Ln net.Listener,
	specs []string,
	bound53 bool,
	bound53v6 bool,
) *dnsForwarder {
	f := &dnsForwarder{
		udp:       udpConn,
		tcp:       tcpLn,
		udp6:      udp6Conn,
		tcp6:      tcp6Ln,
		specs:     append([]string(nil), specs...),
		bound53:   bound53,
		bound53v6: bound53v6,
		ctx:       ctx,
		cancel:    cancel,
	}
	go f.serveUDPConn(f.udp)
	if f.tcp != nil {
		go f.serveTCPListener(f.tcp)
	}
	if f.udp6 != nil {
		go f.serveUDPConn(f.udp6)
	}
	if f.tcp6 != nil {
		go f.serveTCPListener(f.tcp6)
	}
	return f
}

func (f *dnsForwarder) addrString() string {
	if f == nil || f.udp == nil {
		return ""
	}
	return f.udp.LocalAddr().String()
}

func (f *dnsForwarder) close() {
	if f == nil {
		return
	}
	f.cancel()
	if f.udp != nil {
		_ = f.udp.Close()
	}
	if f.tcp != nil {
		_ = f.tcp.Close()
	}
	if f.udp6 != nil {
		_ = f.udp6.Close()
	}
	if f.tcp6 != nil {
		_ = f.tcp6.Close()
	}
}

func buildServFailReply(query []byte) []byte {
	var p dnsmessage.Parser
	hdr, err := p.Start(query)
	if err != nil {
		return nil
	}
	var qs []dnsmessage.Question
	if q, err := p.Question(); err == nil {
		qs = append(qs, q)
	}
	resp := dnsmessage.Message{
		Header: dnsmessage.Header{
			ID:                 hdr.ID,
			Response:           true,
			OpCode:             hdr.OpCode,
			RecursionDesired:   hdr.RecursionDesired,
			RecursionAvailable: true,
			RCode:              dnsmessage.RCodeServerFailure,
		},
		Questions: qs,
	}
	out, err := resp.Pack()
	if err != nil {
		return nil
	}
	return out
}

func (f *dnsForwarder) serveUDPConn(conn net.PacketConn) {
	buf := make([]byte, 4096)
	sem := make(chan struct{}, 64)
	for {
		n, peer, err := conn.ReadFrom(buf)
		if err != nil {
			return
		}
		pkt := append([]byte(nil), buf[:n]...)
		select {
		case sem <- struct{}{}:
			go func(raw []byte, dst net.Addr) {
				defer func() { <-sem }()
				qCtx, cancel := context.WithTimeout(f.ctx, 4*time.Second)
				defer cancel()
				reply, _, err := resolver.ForwardOrdered(qCtx, f.getSpecs(), raw)
				if err != nil || len(reply) == 0 {
					if sf := buildServFailReply(raw); len(sf) > 0 {
						_, _ = conn.WriteTo(sf, dst)
					}
					return
				}
				_, _ = conn.WriteTo(reply, dst)
			}(pkt, peer)
		default:
			if sf := buildServFailReply(pkt); len(sf) > 0 {
				_, _ = conn.WriteTo(sf, peer)
			}
		}
	}
}

func (f *dnsForwarder) serveTCPListener(ln net.Listener) {
	for {
		conn, err := ln.Accept()
		if err != nil {
			return
		}
		go func(c net.Conn) {
			defer c.Close()
			_ = c.SetDeadline(time.Now().Add(5 * time.Second))
			var lenBuf [2]byte
			if _, err := io.ReadFull(c, lenBuf[:]); err != nil {
				return
			}
			qLen := int(binary.BigEndian.Uint16(lenBuf[:]))
			if qLen <= 0 || qLen > 65535 {
				return
			}
			raw := make([]byte, qLen)
			if _, err := io.ReadFull(c, raw); err != nil {
				return
			}
			qCtx, cancel := context.WithTimeout(f.ctx, 4*time.Second)
			defer cancel()
			reply, _, err := resolver.ForwardOrdered(qCtx, f.getSpecs(), raw)
			if err != nil || len(reply) == 0 || len(reply) > 65535 {
				if sf := buildServFailReply(raw); len(sf) > 0 && len(sf) <= 65535 {
					binary.BigEndian.PutUint16(lenBuf[:], uint16(len(sf)))
					_, _ = c.Write(lenBuf[:])
					_, _ = c.Write(sf)
				}
				return
			}
			binary.BigEndian.PutUint16(lenBuf[:], uint16(len(reply)))
			_, _ = c.Write(lenBuf[:])
			_, _ = c.Write(reply)
		}(conn)
	}
}

// AutoProbeSmartDNS executes parallel latency/reachability/anti-poisoning probes
// across SmartDNS candidates without consuming any daily test quota.
func (d *Daemon) AutoProbeSmartDNS(ctx context.Context, probeDomain string) (profiles.SmartDNSAutoResult, error) {
	opts := profiles.DNSProbeOptions{
		ProbeDomain: probeDomain,
		Samples:     2,
		Concurrency: 8,
	}
	d.sysDNS.mu.Lock()
	hook := d.sysDNS.probeHook
	d.sysDNS.mu.Unlock()
	if hook != nil {
		opts = hook(opts)
	}
	res := profiles.ProbeAndRankDNS(ctx, opts)
	d.sysDNS.mu.Lock()
	resCopy := res
	d.sysDNS.lastAuto = &resCopy
	d.sysDNS.mu.Unlock()
	d.notifyStatusChanged()
	return res, nil
}

// EnableSystemDNS resolves the staged preset (or runs/uses Automatic probe),
// starts the local encrypted failover DNS forwarder, applies OS system DNS via
// tunservice (when available) with safe unprivileged fallback, and configures Core.
func (d *Daemon) EnableSystemDNS(ctx context.Context, req SystemDNSRequest) (SystemDNSView, error) {
	d.sysDNS.opMu.Lock()
	defer d.sysDNS.opMu.Unlock()

	presetID := strings.TrimSpace(req.PresetID)
	if presetID == "" {
		presetID = "auto"
	}

	var presetName, proto string
	var latencyMs, lossPct int
	var upstreamSpecs, udpServers []string

	switch presetID {
	case "auto":
		var cached *profiles.SmartDNSAutoResult
		if !req.RefreshAuto {
			d.sysDNS.mu.Lock()
			if d.sysDNS.lastAuto != nil && d.sysDNS.lastAuto.HealthyCount > 0 && time.Since(d.sysDNS.lastAuto.ProbedAt) < 45*time.Second {
				cp := *d.sysDNS.lastAuto
				cached = &cp
			}
			d.sysDNS.mu.Unlock()
		}
		var autoRes profiles.SmartDNSAutoResult
		if cached != nil {
			autoRes = *cached
		} else {
			var err error
			autoRes, err = d.AutoProbeSmartDNS(ctx, req.ProbeDomain)
			if err != nil {
				return SystemDNSView{}, err
			}
		}
		if autoRes.HealthyCount == 0 || len(autoRes.ResolverSpecs) == 0 {
			return SystemDNSView{}, errors.New("automatic DNS probe found no healthy reachable DNS server")
		}
		presetName = autoRes.SelectedName
		proto = autoRes.Protocol
		latencyMs = autoRes.LatencyMs
		lossPct = autoRes.LossPercent
		upstreamSpecs = append(upstreamSpecs, autoRes.ResolverSpecs...)
		upstreamSpecs = appendUniqueStrings(upstreamSpecs, autoRes.FallbackSpecs)
		udpServers = append([]string(nil), autoRes.UDPServers...)
	case "custom":
		if len(req.CustomServers) == 0 {
			return SystemDNSView{}, errors.New("enter at least one custom DNS server")
		}
		if err := resolver.Validate(req.CustomServers); err != nil {
			return SystemDNSView{}, err
		}
		presetName = "Custom DNS"
		proto = inferProtocolFromSpecs(req.CustomServers)
		for _, s := range req.CustomServers {
			s = strings.TrimSpace(s)
			if s == "" {
				continue
			}
			upstreamSpecs = append(upstreamSpecs, s)
			if addr, err := netip.ParseAddr(strings.TrimPrefix(s, "udp://")); err == nil {
				udpServers = append(udpServers, addr.String())
			}
		}
	default:
		var matched *profiles.SmartDNSPreset
		for _, p := range profiles.BuiltinSmartDNSPresets() {
			if p.ID == presetID {
				cp := p
				matched = &cp
				break
			}
		}
		if matched == nil {
			return SystemDNSView{}, errors.New("unknown DNS preset: " + presetID)
		}
		presetName = matched.Name
		upstreamSpecs = presetResolverSpecs(*matched)
		udpServers = append([]string(nil), matched.UDPServers...)
		proto = inferProtocolFromPreset(*matched)
	}

	if err := resolver.Validate(upstreamSpecs); err != nil {
		return SystemDNSView{}, err
	}

	// Apply Core runtime resolver so Core and fallback connections use selected DNS.
	r, err := resolver.New(upstreamSpecs, true)
	if err != nil {
		return SystemDNSView{}, err
	}

	d.sysDNS.mu.Lock()
	existing := d.sysDNS.fwd
	var fwd *dnsForwarder
	if existing != nil && existing.bound53 {
		existing.setSpecs(upstreamSpecs)
		fwd = existing
	}
	d.sysDNS.mu.Unlock()

	if fwd == nil {
		fwd, err = startDNSForwarder(upstreamSpecs)
		if err != nil {
			return SystemDNSView{}, err
		}
		d.sysDNS.mu.Lock()
		old := d.sysDNS.fwd
		d.sysDNS.fwd = fwd
		d.sysDNS.mu.Unlock()
		if old != nil && old != fwd {
			old.close()
		}
	}
	resolver.Set(r)

	scope := "core_fallback"
	mode := "local_forwarder"
	var fallbackReason string

	if d.ApplySystemDNS != nil {
		if fwd.bound53 {
			localDNS := []string{"127.0.0.1"}
			if fwd.bound53v6 {
				localDNS = append(localDNS, "::1")
			}
			if err := d.ApplySystemDNS(localDNS); err == nil {
				scope = "os_system"
				mode = "tunservice_encrypted_forwarder"
			} else if len(udpServers) > 0 {
				if err2 := d.ApplySystemDNS(udpServers); err2 == nil {
					scope = "os_system"
					mode = "tunservice_direct_dns"
				} else {
					fallbackReason = err.Error()
				}
			} else {
				fallbackReason = err.Error()
			}
		} else if len(udpServers) > 0 {
			if err := d.ApplySystemDNS(udpServers); err == nil {
				scope = "os_system"
				mode = "tunservice_direct_dns"
			} else {
				fallbackReason = err.Error()
			}
		} else {
			fallbackReason = "privileged port 53 unavailable; running local encrypted DNS forwarder"
		}
	} else {
		fallbackReason = "OS DNS helper unavailable; using Core resolver & local forwarder"
	}

	// When OS DNS is pointed directly at upstream UDP servers, the local
	// forwarder (especially an ephemeral fallback port) is unused and should
	// be closed immediately rather than holding sockets/ports open.
	listenAddr := fwd.addrString()
	var toClose *dnsForwarder
	if mode == "tunservice_direct_dns" {
		toClose = fwd
		fwd = nil
		listenAddr = ""
	}

	d.sysDNS.mu.Lock()
	if d.sysDNS.fwd != nil && d.sysDNS.fwd != fwd {
		if toClose == nil {
			toClose = d.sysDNS.fwd
		} else if d.sysDNS.fwd != toClose {
			d.sysDNS.fwd.close()
		}
	}
	d.sysDNS.fwd = fwd
	d.sysDNS.state = SystemDNSView{
		Active:         true,
		Mode:           mode,
		Scope:          scope,
		PresetID:       presetID,
		PresetName:     presetName,
		Protocol:       proto,
		LatencyMs:      latencyMs,
		LossPercent:    lossPct,
		ListenAddr:     listenAddr,
		UpstreamSpecs:  upstreamSpecs,
		UDPServers:     udpServers,
		FallbackReason: fallbackReason,
	}
	d.sysDNS.mu.Unlock()
	if toClose != nil {
		toClose.close()
	}

	logx.Info("system DNS enabled preset=%s scope=%s mode=%s listen=%s", presetID, scope, mode, listenAddr)
	d.notifyStatusChanged()
	return *d.sysDNS.view(), nil
}

// DisableSystemDNS shuts down the local DNS forwarder, restores OS DNS via
// tunservice if applied, and restores Core's persisted config.DNS resolver.
func (d *Daemon) DisableSystemDNS() error {
	d.sysDNS.opMu.Lock()
	defer d.sysDNS.opMu.Unlock()

	d.sysDNS.mu.Lock()
	wasActive := d.sysDNS.state.Active || d.sysDNS.fwd != nil
	if d.sysDNS.fwd != nil {
		d.sysDNS.fwd.close()
		d.sysDNS.fwd = nil
	}
	d.sysDNS.state.Active = false
	d.sysDNS.state.ListenAddr = ""
	d.sysDNS.state.Mode = ""
	d.sysDNS.state.Scope = ""
	d.sysDNS.state.FallbackReason = ""
	d.sysDNS.mu.Unlock()

	var clearErr error
	if d.ClearSystemDNS != nil && wasActive {
		clearErr = d.ClearSystemDNS()
	}
	if wasActive {
		_ = configureDNS(d.config().DNS)
		logx.Info("system DNS disabled and restored")
		d.notifyStatusChanged()
	}
	return clearErr
}

func (s *dashboardServer) handleDNSAutoProbe(w http.ResponseWriter, r *http.Request) {
	var in struct {
		ProbeDomain string `json:"probe_domain"`
	}
	if r.ContentLength > 0 {
		if !readJSON(w, r, &in) {
			return
		}
	}
	res, err := s.d.AutoProbeSmartDNS(r.Context(), in.ProbeDomain)
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, res)
}

func (s *dashboardServer) handleSystemDNSControl(w http.ResponseWriter, r *http.Request) {
	var in SystemDNSRequest
	if !readJSON(w, r, &in) {
		return
	}
	if !in.Active {
		if err := s.d.DisableSystemDNS(); err != nil {
			writeError(w, http.StatusInternalServerError, err.Error())
			return
		}
		view, err := s.d.StatusView()
		if err != nil {
			writeError(w, http.StatusInternalServerError, err.Error())
			return
		}
		writeJSON(w, http.StatusOK, view)
		return
	}
	dnsView, err := s.d.EnableSystemDNS(r.Context(), in)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	// Standalone DNS-only mode clears browser proxy arming and turns off any
	// active proxy/VPN listener so Chrome is never left proxied into a dead endpoint.
	s.d.SetBrowserProxyArmed(false)
	if s.d.IsOn() {
		s.d.SetOn(false)
	}
	writeJSON(w, http.StatusOK, dnsView)
}

func presetResolverSpecs(p profiles.SmartDNSPreset) []string {
	var out []string
	out = appendUniqueStrings(out, p.DoHURLs)
	out = appendUniqueStrings(out, p.DoTServers)
	out = appendUniqueStrings(out, p.UDPServers)
	return out
}

func appendUniqueStrings(dst, items []string) []string {
	seen := make(map[string]bool, len(dst))
	for _, x := range dst {
		seen[x] = true
	}
	for _, x := range items {
		x = strings.TrimSpace(x)
		if x == "" || seen[x] {
			continue
		}
		seen[x] = true
		dst = append(dst, x)
	}
	return dst
}

func inferProtocolFromPreset(p profiles.SmartDNSPreset) string {
	if len(p.DoHURLs) > 0 {
		return "DoH"
	}
	if len(p.DoTServers) > 0 {
		return "DoT"
	}
	return "UDP"
}

func inferProtocolFromSpecs(specs []string) string {
	for _, s := range specs {
		low := strings.ToLower(strings.TrimSpace(s))
		if strings.HasPrefix(low, "https://") {
			return "DoH"
		}
		if strings.HasPrefix(low, "tls://") {
			return "DoT"
		}
	}
	return "UDP"
}

// Keep unused config import referenced if needed cleanly on all paths.
var _ = config.EffectiveEngineMode
