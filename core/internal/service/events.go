package service

import (
	"encoding/json"
	"fmt"
	"net/http"
	"time"
)

func (d *Daemon) subscribeStatus() (<-chan struct{}, func()) {
	ch := make(chan struct{}, 1)
	d.eventsMu.Lock()
	if d.eventSubs == nil {
		d.eventSubs = make(map[chan struct{}]struct{})
	}
	d.eventSubs[ch] = struct{}{}
	d.eventsMu.Unlock()
	unsub := func() {
		d.eventsMu.Lock()
		delete(d.eventSubs, ch)
		d.eventsMu.Unlock()
	}
	return ch, unsub
}

func (d *Daemon) hasStatusSubscribers() bool {
	d.eventsMu.Lock()
	n := len(d.eventSubs)
	d.eventsMu.Unlock()
	return n > 0
}

func (d *Daemon) notifyStatusChanged() {
	d.eventsMu.Lock()
	for ch := range d.eventSubs {
		select {
		case ch <- struct{}{}:
		default:
		}
	}
	d.eventsMu.Unlock()
}

// SetBrowserProxyArmed marks whether the desktop app has explicitly armed the
// browser extension proxy sub-mode, advancing a monotonic sequence number so a
// fresh app activation re-arms even after a manual popup disconnect.
func (d *Daemon) SetBrowserProxyArmed(armed bool) {
	d.mu.Lock()
	if armed {
		d.browserProxyArmed = true
		nextSeq := d.browserProxySeq + 1
		if nowSeq := uint64(time.Now().UnixMilli()); nowSeq > nextSeq {
			nextSeq = nowSeq
		}
		d.browserProxySeq = nextSeq
	} else {
		d.browserProxyArmed = false
	}
	d.mu.Unlock()
	d.notifyStatusChanged()
}

// IsBrowserProxyArmed reports whether the app's Browser Extension Proxy is armed.
func (d *Daemon) IsBrowserProxyArmed() bool {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.browserProxyArmed && !d.off
}

func (s *dashboardServer) handleBrowserProxyControl(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Armed bool `json:"armed"`
	}
	if !readJSON(w, r, &in) {
		return
	}
	s.d.SetBrowserProxyArmed(in.Armed)
	view, err := s.d.StatusView()
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, view)
}

// handleEventStream serves Server-Sent Events pushing StatusView snapshots
// whenever proxy state, engine mode, browser proxy arm state, or DNS changes.
func (s *dashboardServer) handleEventStream(w http.ResponseWriter, r *http.Request) {
	flusher, ok := w.(http.Flusher)
	if !ok {
		writeError(w, http.StatusInternalServerError, "streaming is not supported")
		return
	}
	changes, unsub := s.d.subscribeStatus()
	defer unsub()

	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("X-Accel-Buffering", "no")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(http.StatusOK)

	sendSnapshot := func() bool {
		view, err := s.d.StatusView()
		if err != nil {
			return false
		}
		payload, err := json.Marshal(view)
		if err != nil {
			return false
		}
		if _, err := fmt.Fprintf(w, "event: status\ndata: %s\n\n", payload); err != nil {
			return false
		}
		flusher.Flush()
		return true
	}

	if !sendSnapshot() {
		return
	}

	keepalive := time.NewTicker(15 * time.Second)
	defer keepalive.Stop()
	for {
		select {
		case <-r.Context().Done():
			return
		case <-s.d.stop:
			_ = sendSnapshot()
			return
		case <-keepalive.C:
			if _, err := fmt.Fprint(w, ": ping\n\n"); err != nil {
				return
			}
			flusher.Flush()
		case <-changes:
			if !sendSnapshot() {
				return
			}
		}
	}
}
