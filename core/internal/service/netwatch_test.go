package service

import (
	"context"
	"sync"
	"testing"
	"time"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/config"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/profiles"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/windscribe"
)

// A computer's network changing counts as a change, as the phone's report
// does; the same reading does not.
func TestWatchNetworkSeesAChange(t *testing.T) {
	var mu sync.Mutex
	reading := "Wi-Fi=192.168.1.100,gw 192.168.1.1"
	oldNow, oldInterval := networkNow, networkWatchInterval
	networkNow = func() (string, bool) {
		mu.Lock()
		defer mu.Unlock()
		return reading, true
	}
	networkWatchInterval = 10 * time.Millisecond
	t.Cleanup(func() { networkNow, networkWatchInterval = oldNow, oldInterval })

	d := newTestDaemon(t)
	go d.watchNetwork()
	t.Cleanup(func() { d.stopOnce.Do(func() { close(d.stop) }) })

	time.Sleep(60 * time.Millisecond)
	if n := d.networkChanges.Load(); n != 0 {
		t.Fatalf("%d changes without one", n)
	}
	mu.Lock()
	reading = "Ethernet=10.0.0.5,gw 10.0.0.1"
	mu.Unlock()
	waitForCondition(t, 2*time.Second, func() bool { return d.networkChanges.Load() == 1 })
	view, err := d.StatusView()
	if err != nil || view.NetworkChangedAt.IsZero() {
		t.Fatalf("the change is not in the status: %v", err)
	}
}

func TestSmartNetworkTransitionAutoReconnectSwitchesWindscribeAndAutoPilot(t *testing.T) {
	oldSteps := networkSettleSteps
	oldPing := pingProfileReconnect
	oldBatch := batchPingProfilesReconnect
	oldWSProbe := probeWindscribeReconnect
	oldWindscribeProbe := windscribeProtocolProbeFn
	oldProbeTimeout := reconnectProbeTimeout
	networkSettleSteps = []time.Duration{0, 10 * time.Millisecond}
	reconnectProbeTimeout = 40 * time.Millisecond
	t.Cleanup(func() {
		networkSettleSteps = oldSteps
		pingProfileReconnect = oldPing
		batchPingProfilesReconnect = oldBatch
		probeWindscribeReconnect = oldWSProbe
		windscribeProtocolProbeFn = oldWindscribeProbe
		reconnectProbeTimeout = oldProbeTimeout
	})

	// Part 1: Windscribe failover on network change (ikev2:500 blocked -> switches to stealth:443).
	d := newTestDaemon(t)
	wsNode := windscribe.ServerNode{
		Hostname: "us-east-188.whiskergalaxy.com",
		OVPNX509: "mia-206.windscribe.com",
		IP:       "23.82.138.110",
		IP2:      "23.108.49.33",
		IP3:      "23.108.49.34",
		Location: "US East",
		City:     "Miami",
		Country:  "US",
	}
	wsAcc := windscribe.Account{
		ID:            "ws_acc1",
		Username:      "u",
		IKEv2Username: "iu",
		IKEv2Password: "ip",
		OVPNCA:        "CA-PEM",
		OVPNUsername:  "ou",
		OVPNPassword:  "op",
		Nodes:         []windscribe.ServerNode{wsNode},
	}
	wsProfs := windscribe.BuildProfilesForProtocol(wsAcc, windscribe.ProtocolIKEv2, 500)
	if len(wsProfs) != 1 {
		t.Fatalf("expected 1 IKEv2 test profile, got %+v", wsProfs)
	}
	cfg := d.config()
	cfg.EngineMode = config.EngineModeProfiles
	cfg.WindscribeAccounts = []windscribe.Account{wsAcc}
	cfg.ActiveWindscribeID = wsAcc.ID
	cfg.WindscribeProtocol = windscribe.ProtocolIKEv2
	cfg.WindscribePort = 500
	cfg.Profiles = wsProfs
	cfg.ActiveProfileID = wsProfs[0].ID
	if _, err := d.updateSettings(cfg, nil); err != nil {
		t.Fatalf("updateSettings(ws): %v", err)
	}

	// Build a minimal local sing-box engine profile without dialing the public internet.
	profEng, err := profiles.StartEngine(context.Background(), profiles.Profile{
		ID:       wsProfs[0].ID,
		Name:     wsProfs[0].Name,
		Source:   windscribe.ProfileSourceTag,
		Protocol: profiles.ProtoShadowsocks,
		Server:   "203.0.113.10", // non-loopback so smart network failover triggers
		Port:     443,
		Method:   "aes-128-gcm",
		Password: "secret",
	}, profiles.EngineOptions{})
	if err != nil {
		t.Fatalf("StartEngine: %v", err)
	}
	t.Cleanup(func() { _ = profEng.Close() })
	eng := &proxyEngine{profileEng: profEng}
	d.mu.Lock()
	d.engine = eng
	d.mu.Unlock()

	pingProfileReconnect = func(context.Context, profiles.Profile, string) int { return -1 }
	probeWindscribeReconnect = func(_ context.Context, acc windscribe.Account, node windscribe.ServerNode, _ func(context.Context, profiles.Profile) int) windscribe.ProtocolProbeReport {
		return windscribe.ProtocolProbeReport{
			NodeName:     node.City,
			NodeHostname: node.Hostname,
			BestProtocol: windscribe.ProtocolStealth,
			BestPort:     443,
			BestMs:       75,
		}
	}
	d.networkChange(true)
	waitForCondition(t, 2*time.Second, func() bool {
		c := d.config()
		return c.WindscribeProtocol == windscribe.ProtocolStealth && c.WindscribePort == 443
	})

	// Part 2: Auto-Pilot failover on network change across non-Windscribe profiles.
	d.mu.Lock()
	d.engine = eng
	d.mu.Unlock()
	pDead := profiles.Profile{ID: "p_dead", Name: "Dead", Protocol: profiles.ProtoShadowsocks, Server: "203.0.113.11", Port: 443, Method: "aes-128-gcm", Password: "p"}
	pAlive := profiles.Profile{ID: "p_alive", Name: "Alive", Protocol: profiles.ProtoShadowsocks, Server: "203.0.113.12", Port: 443, Method: "aes-128-gcm", Password: "p"}
	// Re-mount engine profile to pDead (non-Windscribe) before triggering change.
	profEng2, err := profiles.StartEngine(context.Background(), pDead, profiles.EngineOptions{})
	if err != nil {
		t.Fatalf("StartEngine(pDead): %v", err)
	}
	t.Cleanup(func() { _ = profEng2.Close() })
	d.mu.Lock()
	d.engine = &proxyEngine{profileEng: profEng2}
	d.mu.Unlock()

	apCfg := d.config()
	apCfg.AutoPilotEnabled = true
	apCfg.WindscribeAccounts = nil
	apCfg.Profiles = []profiles.Profile{pDead, pAlive}
	apCfg.ActiveProfileID = pDead.ID
	if _, err := d.updateSettings(apCfg, nil); err != nil {
		t.Fatalf("updateSettings(autopilot): %v", err)
	}

	batchPingProfilesReconnect = func(_ context.Context, list []profiles.Profile, _ []string, _ string, _ int) []profiles.Profile {
		out := append([]profiles.Profile(nil), list...)
		out[0].LatencyMs = -1
		out[1].LatencyMs = 44
		return out
	}
	d.networkChange(true)
	waitForCondition(t, 2*time.Second, func() bool {
		return d.config().ActiveProfileID == pAlive.ID
	})
}
