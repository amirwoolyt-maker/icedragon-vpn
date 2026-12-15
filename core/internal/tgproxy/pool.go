package tgproxy

import (
	"context"
	"fmt"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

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
	slots     map[dcSlot][]poolEntry
	refilling map[dcSlot]bool
	cooldowns map[string]time.Time

	ctx    context.Context
	cancel context.CancelFunc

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
		maxAge:    30 * time.Second,
		slots:     make(map[dcSlot][]poolEntry),
		refilling: make(map[dcSlot]bool),
		cooldowns: make(map[string]time.Time),
		ctx:       pCtx,
		cancel:    cancel,
	}
	p.poolSize.Store(int32(poolSize))
	go p.housekeeper()
	return p
}

// Close tears down all pooled sockets and stops background refills.
func (p *WsPool) Close() {
	p.cancel()
	p.generation.Add(1)

	p.mu.Lock()
	var toClose []*WSConn
	for k, list := range p.slots {
		for _, e := range list {
			toClose = append(toClose, e.ws)
		}
		delete(p.slots, k)
	}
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
	shouldRefill := !p.refilling[slot]
	if shouldRefill {
		p.refilling[slot] = true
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
		already := p.refilling[slot]
		if !already {
			p.refilling[slot] = true
		}
		p.mu.Unlock()
		if !already {
			go p.refill(slot, gen)
		}
	}
}

func (p *WsPool) refill(slot dcSlot, gen uint64) {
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

	for i := 0; i < need; i++ {
		if p.generation.Load() != gen || p.ctx.Err() != nil {
			return
		}
		dialCtx, cancel := context.WithTimeout(p.ctx, 8*time.Second)
		ws, dom, err := p.dialFn(dialCtx, slot.dc, slot.isMedia)
		cancel()
		if err != nil {
			continue
		}
		if p.generation.Load() != gen || p.ctx.Err() != nil {
			_ = ws.Close()
			return
		}
		p.mu.Lock()
		if len(p.slots[slot]) < 8 {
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
	}
}

func (p *WsPool) housekeeper() {
	ticker := time.NewTicker(10 * time.Second)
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
