package tgproxy

import (
	"context"
	"fmt"
	"net"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

var (
	flowsealMu    sync.RWMutex
	flowsealBases = []string{
		"pclead.co.uk",
		"offshor.co.uk",
		"cakeisalie.co.uk",
		"lovetrue.co.uk",
		"noskomnadzor.co.uk",
		"sorokdva.co.uk",
		"pyatdesyatdva.co.uk",
		"kartoshka.co.uk",
		"sorokodin.co.uk",
		"pyatdesyatodin.co.uk",
		"notelega.co.uk",
		"havegreatday.co.uk",
		"pomogite.co.uk",
		"fixtelega.co.uk",
		"sadnews.co.uk",
		"onedaychamp.co.uk",
		"stopblocking.co.uk",
		"nothingthere.co.uk",
	}
)

// DefaultFlowsealDomains returns Cloudflare-fronted WebSocket gateway domains for dc
// (matching Mirrly's Flowseal CDN pool for networks that IP-block Telegram AS62041/AS44907).
func DefaultFlowsealDomains(dc int) []string {
	targetDC := dc
	if targetDC == 203 {
		targetDC = 2
	} else if targetDC < 1 || targetDC > 5 {
		targetDC = 2
	}
	flowsealMu.RLock()
	bases := append([]string(nil), flowsealBases...)
	flowsealMu.RUnlock()

	out := make([]string, 0, len(bases))
	for _, b := range bases {
		out = append(out, fmt.Sprintf("kws%d.%s", targetDC, b))
	}
	return out
}

// PromoteFlowsealHost moves a fast/winning Flowseal base domain to the front of the pool.
func PromoteFlowsealHost(host string) {
	lower := strings.ToLower(strings.TrimSpace(host))
	if idx := strings.IndexByte(lower, '.'); idx > 0 && strings.HasPrefix(lower, "kws") {
		lower = lower[idx+1:]
	}
	if lower == "" || strings.HasSuffix(lower, "telegram.org") {
		return
	}
	flowsealMu.Lock()
	defer flowsealMu.Unlock()
	for i, b := range flowsealBases {
		if b == lower {
			if i > 0 {
				copy(flowsealBases[1:i+1], flowsealBases[0:i])
				flowsealBases[0] = lower
			}
			return
		}
	}
}

// FindDCByTarget maps a Telegram datacenter IPv4, IPv6, NAT64 address, or gateway
// hostname to (dc, isMedia, ok), enabling SOCKS5 connections to bridge directly over
// WebSocket gateways even when direct TCP to Telegram IPs is blocked.
func FindDCByTarget(host string) (dc int, isMedia bool, ok bool) {
	lower := strings.Trim(strings.ToLower(strings.TrimSpace(host)), "[]")
	if lower == "" {
		return 0, false, false
	}
	// Unwrap RFC 6052 well-known NAT64 prefix 64:ff9b::/96 if present.
	if strings.HasPrefix(lower, "64:ff9b:") || strings.HasPrefix(lower, "0064:ff9b:") {
		if ip := net.ParseIP(lower); ip != nil {
			ip16 := ip.To16()
			if len(ip16) == 16 && ip16[0] == 0 && ip16[1] == 0x64 && ip16[2] == 0xff && ip16[3] == 0x9b {
				lower = net.IPv4(ip16[12], ip16[13], ip16[14], ip16[15]).String()
			}
		}
	}

	switch lower {
	case "149.154.175.50", "149.154.175.10":
		return 1, false, true
	case "149.154.175.51", "149.154.175.52":
		return 1, true, true
	case "149.154.167.51", "149.154.167.50", "149.154.167.40":
		return 2, false, true
	case "149.154.167.52", "149.154.167.53":
		return 2, true, true
	case "149.154.175.100", "149.154.175.117":
		return 3, false, true
	case "149.154.175.101":
		return 3, true, true
	case "149.154.167.91", "149.154.167.92":
		return 4, false, true
	case "149.154.167.93":
		return 4, true, true
	case "91.108.56.130", "91.108.56.165", "91.108.4.130":
		return 5, false, true
	case "91.108.56.131", "91.108.56.166":
		return 5, true, true
	case "91.105.192.100":
		return 203, false, true
	case "2001:b28:f23d:f001::a":
		return 1, false, true
	case "2001:b28:f23d:f001::b":
		return 1, true, true
	case "2001:67c:4e8:f002::a":
		return 2, false, true
	case "2001:67c:4e8:f002::b":
		return 2, true, true
	case "2001:b28:f23d:f003::a":
		return 3, false, true
	case "2001:b28:f23d:f003::b":
		return 3, true, true
	case "2001:67c:4e8:f004::a":
		return 4, false, true
	case "2001:67c:4e8:f004::b":
		return 4, true, true
	case "2001:b28:f23f:f005::a":
		return 5, false, true
	case "2001:b28:f23f:f005::b":
		return 5, true, true
	}

	if strings.Contains(lower, "pluto.web.telegram.org") {
		return 1, false, true
	}
	if strings.Contains(lower, "venus.web.telegram.org") {
		return 2, false, true
	}
	if strings.Contains(lower, "aurora.web.telegram.org") {
		return 3, false, true
	}
	if strings.Contains(lower, "vesta.web.telegram.org") {
		return 4, false, true
	}
	if strings.Contains(lower, "flora.web.telegram.org") {
		return 5, false, true
	}

	if strings.HasPrefix(lower, "149.154.175.") {
		last, _ := strconv.Atoi(lower[strings.LastIndexByte(lower, '.')+1:])
		if last >= 100 {
			return 3, false, true
		}
		return 1, false, true
	}
	if strings.HasPrefix(lower, "149.154.167.") {
		last, _ := strconv.Atoi(lower[strings.LastIndexByte(lower, '.')+1:])
		if last >= 90 {
			return 4, false, true
		}
		return 2, false, true
	}
	if strings.HasPrefix(lower, "91.108.") {
		return 5, false, true
	}
	if strings.HasPrefix(lower, "91.105.192.") {
		return 203, false, true
	}
	if strings.HasPrefix(lower, "185.76.151.") {
		return 2, false, true
	}
	if strings.HasPrefix(lower, "2001:b28:f23d:f001:") {
		return 1, strings.HasSuffix(lower, "::b"), true
	}
	if strings.HasPrefix(lower, "2001:67c:4e8:f002:") {
		return 2, strings.HasSuffix(lower, "::b"), true
	}
	if strings.HasPrefix(lower, "2001:b28:f23d:f003:") {
		return 3, strings.HasSuffix(lower, "::b"), true
	}
	if strings.HasPrefix(lower, "2001:67c:4e8:f004:") {
		return 4, strings.HasSuffix(lower, "::b"), true
	}
	if strings.HasPrefix(lower, "2001:b28:f23f:f005:") || strings.HasPrefix(lower, "2a0a:f28") {
		return 5, strings.HasSuffix(lower, "::b"), true
	}
	if strings.HasPrefix(lower, "2001:b28:f23e:") {
		return 4, false, true
	}
	return 0, false, false
}

// DefaultNamedGateway returns Telegram's named WebSocket gateway for dc (Mirrly style).
func DefaultNamedGateway(dc int) string {
	switch dc {
	case 1:
		return "pluto.web.telegram.org"
	case 2:
		return "venus.web.telegram.org"
	case 3:
		return "aurora.web.telegram.org"
	case 4:
		return "vesta.web.telegram.org"
	case 5:
		return "flora.web.telegram.org"
	default:
		return "venus.web.telegram.org"
	}
}

// DefaultDCDomains returns the primary, Media-Rescue, and named WebSocket hostnames for dc.
func DefaultDCDomains(dc int, mediaRescue bool) []string {
	if dc <= 0 {
		dc = 2
	}
	named := DefaultNamedGateway(dc)
	// Media Rescue promotes the "-1" CDN edge alongside the primary gateway.
	if mediaRescue {
		return []string{
			fmt.Sprintf("kws%d-1.web.telegram.org", dc),
			fmt.Sprintf("kws%d.web.telegram.org", dc),
			named,
		}
	}
	return []string{
		fmt.Sprintf("kws%d.web.telegram.org", dc),
		fmt.Sprintf("kws%d-1.web.telegram.org", dc),
		named,
	}
}

// DefaultDCTargetIP returns Telegram's canonical Anycast WebSocket edge IP for dc.
// These IPs serve kws*.web.telegram.org/apiws over TLS/WebSocket.
func DefaultDCTargetIP(dc int, _ bool) string {
	switch dc {
	case 1, 3:
		return "149.154.174.100"
	case 2, 4:
		return "149.154.167.99"
	case 5:
		return "149.154.170.100"
	case 203:
		return "91.105.192.100"
	default:
		return "149.154.167.99"
	}
}

// DefaultDirectDCIP returns Telegram's direct MTProto TCP datacenter IP for dc
// (used when relaying raw MTProto frames over a Cloudflare Worker TCP bridge).
func DefaultDirectDCIP(dc int, isMedia bool) string {
	switch dc {
	case 1:
		if isMedia {
			return "149.154.175.51"
		}
		return "149.154.175.50"
	case 2:
		if isMedia {
			return "149.154.167.52"
		}
		return "149.154.167.51"
	case 3:
		if isMedia {
			return "149.154.175.101"
		}
		return "149.154.175.100"
	case 4:
		if isMedia {
			return "149.154.167.93"
		}
		return "149.154.167.91"
	case 5:
		if isMedia {
			return "91.108.56.131"
		}
		return "91.108.56.130"
	case 203:
		return "91.105.192.100"
	default:
		return "149.154.167.51"
	}
}

type dcSlot struct {
	dc      int
	isMedia bool
}

type poolEntry struct {
	ws      *WSConn
	domain  string
	created time.Time
}

// DialFunc establishes a WebSocket connection for a DC gateway.
type DialFunc func(ctx context.Context, dc int, isMedia bool) (*WSConn, string, error)

// WsPool keeps warm WebSocket connections per Telegram (DC, isMedia) slot
// and tracks temporary 429/403 cooldowns across CDN hostnames.
type WsPool struct {
	dialFn     DialFunc
	poolSize   atomic.Int32
	maxAge     time.Duration
	generation atomic.Uint64

	mu        sync.Mutex
	closed    bool
	slots     map[dcSlot][]poolEntry
	refilling map[dcSlot]bool
	cooldowns map[string]time.Time
	badIPs    map[string]time.Time

	ctx    context.Context
	cancel context.CancelFunc
	wg     sync.WaitGroup

	hits   atomic.Int64
	misses atomic.Int64
}

// NewWsPool creates a WebSocket standby pool bounded to ctx.
func NewWsPool(ctx context.Context, poolSize int, dialFn DialFunc) *WsPool {
	if poolSize <= 0 {
		poolSize = 2
	}
	pCtx, cancel := context.WithCancel(ctx)
	p := &WsPool{
		dialFn:    dialFn,
		maxAge:    90 * time.Second,
		slots:     make(map[dcSlot][]poolEntry),
		refilling: make(map[dcSlot]bool),
		cooldowns: make(map[string]time.Time),
		badIPs:    make(map[string]time.Time),
		ctx:       pCtx,
		cancel:    cancel,
	}
	p.poolSize.Store(int32(poolSize))
	p.wg.Add(1)
	go p.housekeeper()
	return p
}

// Close tears down all pooled sockets and stops background refills.
func (p *WsPool) Close() {
	p.mu.Lock()
	if p.closed {
		p.mu.Unlock()
		return
	}
	p.closed = true
	p.mu.Unlock()
	p.cancel()
	p.Reset()
	p.wg.Wait()
}

// Reset invalidates and closes all currently pooled standby sockets and clears
// temporary cooldowns (e.g. after a network or TUN route change).
func (p *WsPool) Reset() {
	p.generation.Add(1)

	p.mu.Lock()
	var toClose []*WSConn
	for k, list := range p.slots {
		for _, e := range list {
			toClose = append(toClose, e.ws)
		}
		delete(p.slots, k)
	}
	clear(p.cooldowns)
	clear(p.badIPs)
	p.mu.Unlock()

	for _, ws := range toClose {
		_ = ws.Close()
	}
}

// MarkCooldown records a temporary hold on host (e.g., after HTTP 429).
func (p *WsPool) MarkCooldown(host string, dur time.Duration) {
	if host == "" {
		return
	}
	p.mu.Lock()
	p.cooldowns[strings.ToLower(host)] = time.Now().Add(dur)
	p.mu.Unlock()
}

// IsInCooldown reports whether host should currently be skipped.
func (p *WsPool) IsInCooldown(host string) bool {
	p.mu.Lock()
	until, ok := p.cooldowns[strings.ToLower(host)]
	if ok && time.Now().After(until) {
		delete(p.cooldowns, strings.ToLower(host))
		ok = false
	}
	p.mu.Unlock()
	return ok
}

// MarkBadIP temporarily blacklists a remote server IP that aborted/reset an active WebSocket.
func (p *WsPool) MarkBadIP(ip string, dur time.Duration) {
	ip = strings.TrimSpace(ip)
	if ip == "" {
		return
	}
	p.mu.Lock()
	p.badIPs[ip] = time.Now().Add(dur)
	p.mu.Unlock()
}

// IsBadIP reports whether ip recently aborted a connection and should be avoided.
func (p *WsPool) IsBadIP(ip string) bool {
	ip = strings.TrimSpace(ip)
	if ip == "" {
		return false
	}
	p.mu.Lock()
	until, ok := p.badIPs[ip]
	if ok && time.Now().After(until) {
		delete(p.badIPs, ip)
		ok = false
	}
	p.mu.Unlock()
	return ok
}

// Acquire returns a warm WebSocket from the pool or dials a fresh one.
func (p *WsPool) Acquire(ctx context.Context, dc int, isMedia bool) (*WSConn, string, bool, error) {
	slot := dcSlot{dc: dc, isMedia: isMedia}
	now := time.Now()

	p.mu.Lock()
	list := p.slots[slot]
	var chosen *poolEntry
	var discard []*WSConn
	for len(list) > 0 {
		e := list[0]
		list = list[1:]
		if !e.ws.IsClosed() && now.Sub(e.created) <= p.maxAge {
			c := e
			chosen = &c
			break
		}
		discard = append(discard, e.ws)
	}
	if len(list) == 0 {
		delete(p.slots, slot)
	} else {
		p.slots[slot] = list
	}
	shouldRefill := !p.closed && !p.refilling[slot]
	if shouldRefill {
		p.refilling[slot] = true
		p.wg.Add(1)
	}
	gen := p.generation.Load()
	p.mu.Unlock()

	for _, ws := range discard {
		_ = ws.Close()
	}

	if shouldRefill {
		go p.refill(slot, gen)
	}

	if chosen != nil {
		p.hits.Add(1)
		return chosen.ws, chosen.domain, true, nil
	}

	p.misses.Add(1)
	ws, dom, err := p.dialFn(ctx, dc, isMedia)
	return ws, dom, false, err
}

// Warmup populates standby slots for primary text & media DCs (2 and 4).
func (p *WsPool) Warmup(mediaRescue bool) {
	targets := []dcSlot{
		{dc: 2, isMedia: false},
		{dc: 4, isMedia: false},
	}
	if mediaRescue {
		targets = append(targets,
			dcSlot{dc: 2, isMedia: true},
			dcSlot{dc: 4, isMedia: true},
		)
	}
	gen := p.generation.Load()
	for _, slot := range targets {
		p.mu.Lock()
		already := p.closed || p.refilling[slot]
		if !already {
			p.refilling[slot] = true
			p.wg.Add(1)
		}
		p.mu.Unlock()
		if !already {
			go p.refill(slot, gen)
		}
	}
}

func (p *WsPool) refill(slot dcSlot, gen uint64) {
	defer p.wg.Done()
	defer func() {
		p.mu.Lock()
		delete(p.refilling, slot)
		p.mu.Unlock()
	}()

	p.mu.Lock()
	cur := len(p.slots[slot])
	p.mu.Unlock()

	target := int(p.poolSize.Load())
	if slot.isMedia && target < 3 {
		target = 3
	}
	need := target - cur
	if need <= 0 || p.generation.Load() != gen || p.ctx.Err() != nil {
		return
	}

	parallel := need
	if parallel > 4 {
		parallel = 4
	}
	sem := make(chan struct{}, parallel)
	var rwg sync.WaitGroup
	for i := 0; i < need; i++ {
		if p.generation.Load() != gen || p.ctx.Err() != nil {
			break
		}
		rwg.Add(1)
		go func() {
			defer rwg.Done()
			select {
			case sem <- struct{}{}:
			case <-p.ctx.Done():
				return
			}
			defer func() { <-sem }()
			if p.generation.Load() != gen || p.ctx.Err() != nil {
				return
			}
			dialCtx, cancel := context.WithTimeout(p.ctx, 5*time.Second)
			ws, dom, err := p.dialFn(dialCtx, slot.dc, slot.isMedia)
			cancel()
			if err != nil {
				return
			}
			if p.generation.Load() != gen || p.ctx.Err() != nil {
				_ = ws.Close()
				return
			}
			p.mu.Lock()
			if p.generation.Load() == gen && p.ctx.Err() == nil && len(p.slots[slot]) < 8 {
				p.slots[slot] = append(p.slots[slot], poolEntry{
					ws:      ws,
					domain:  dom,
					created: time.Now(),
				})
				ws = nil
			}
			p.mu.Unlock()
			if ws != nil {
				_ = ws.Close()
			}
		}()
	}
	rwg.Wait()
}

func (p *WsPool) housekeeper() {
	defer p.wg.Done()
	ticker := time.NewTicker(15 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-p.ctx.Done():
			return
		case <-ticker.C:
			p.cleanIdle()
		}
	}
}

func (p *WsPool) cleanIdle() {
	now := time.Now()
	var dead []*WSConn
	var alive []*WSConn

	p.mu.Lock()
	for slot, entries := range p.slots {
		kept := entries[:0]
		for _, e := range entries {
			if e.ws.IsClosed() || now.Sub(e.created) > p.maxAge {
				dead = append(dead, e.ws)
			} else {
				kept = append(kept, e)
				alive = append(alive, e.ws)
			}
		}
		if len(kept) == 0 {
			delete(p.slots, slot)
		} else {
			p.slots[slot] = kept
		}
	}
	p.mu.Unlock()

	for _, ws := range dead {
		_ = ws.Close()
	}
	for _, ws := range alive {
		if err := ws.SendPing(); err != nil {
			_ = ws.Close()
		}
	}
}
