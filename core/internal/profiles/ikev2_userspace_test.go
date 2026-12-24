//go:build with_gvisor

package profiles

import (
	"context"
	"crypto/rand"
	"crypto/rsa"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/pem"
	"io"
	"math/big"
	"net"
	"net/http"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/ikev2"
	tun "github.com/sagernet/sing-tun"
	"github.com/sagernet/gvisor/pkg/buffer"
	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/adapters/gonet"
	"github.com/sagernet/gvisor/pkg/tcpip/header"
	"github.com/sagernet/gvisor/pkg/tcpip/network/ipv4"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"
)

func generateLoopbackIKEv2Cert(t *testing.T, dnsName string) ([]byte, []byte) {
	t.Helper()
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatalf("rsa.GenerateKey: %v", err)
	}
	now := time.Now().Add(-time.Hour)
	tpl := &x509.Certificate{
		SerialNumber: big.NewInt(101),
		Subject:      pkix.Name{CommonName: dnsName},
		NotBefore:    now,
		NotAfter:     now.Add(24 * time.Hour),
		KeyUsage:     x509.KeyUsageDigitalSignature | x509.KeyUsageKeyEncipherment,
		ExtKeyUsage:  []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		DNSNames:     []string{dnsName},
		IPAddresses:  []net.IP{net.ParseIP("127.0.0.1")},
	}
	der, err := x509.CreateCertificate(rand.Reader, tpl, tpl, &key.PublicKey, key)
	if err != nil {
		t.Fatalf("CreateCertificate: %v", err)
	}
	certPEM := pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der})
	keyPEM := pem.EncodeToMemory(&pem.Block{Type: "RSA PRIVATE KEY", Bytes: x509.MarshalPKCS1PrivateKey(key)})
	return certPEM, keyPEM
}

func TestBuildIKEv2ClientConfig(t *testing.T) {
	prof500 := Profile{
		ID:       "ws-500",
		Protocol: ProtoIKEv2,
		Server:   "nl.whiskergalaxy.com",
		Port:     500,
		IKEv2: &IKEv2Config{
			RemoteHost: "nl-001.whiskergalaxy.com",
			RemoteIP:   "198.51.100.10",
			Username:   "ws-user",
			Password:   "ws-pass",
		},
	}
	cfg, err := buildIKEv2ClientConfig(prof500, EngineOptions{DialTimeout: 9 * time.Second})
	if err != nil {
		t.Fatalf("buildIKEv2ClientConfig(500): %v", err)
	}
	if cfg.Server != "198.51.100.10" {
		t.Fatalf("Server = %q, want 198.51.100.10", cfg.Server)
	}
	if cfg.ServerName != "nl-001.whiskergalaxy.com" || cfg.RemoteID != "nl-001.whiskergalaxy.com" {
		t.Fatalf("unexpected ServerName/RemoteID: %q / %q", cfg.ServerName, cfg.RemoteID)
	}
	if cfg.DirectNATT || cfg.IKEPort != 500 || cfg.NATTPort != 4500 {
		t.Fatalf("unexpected port/DirectNATT: direct=%v ike=%d natt=%d", cfg.DirectNATT, cfg.IKEPort, cfg.NATTPort)
	}
	if cfg.Timeout != 9*time.Second || cfg.ResolveIPv4 == nil {
		t.Fatalf("unexpected timeout/resolver: %v %v", cfg.Timeout, cfg.ResolveIPv4 != nil)
	}

	prof4500 := prof500
	prof4500.Port = 4500
	prof4500.IKEv2 = &IKEv2Config{
		RemoteHost: "nl-001.whiskergalaxy.com",
		RemoteIP:   "10.10.34.36", // blocked IP must be skipped in favor of RemoteHost + DoH ResolveIPv4
		Username:   "ws-user",
		Password:   "ws-pass",
	}
	cfg4500, err := buildIKEv2ClientConfig(prof4500, EngineOptions{})
	if err != nil {
		t.Fatalf("buildIKEv2ClientConfig(4500): %v", err)
	}
	if !cfg4500.DirectNATT || cfg4500.Server != "nl-001.whiskergalaxy.com" {
		t.Fatalf("expected DirectNATT=true and block-page RemoteIP ignored, got direct=%v server=%q", cfg4500.DirectNATT, cfg4500.Server)
	}
}

func TestUserspaceIKEv2EngineEndToEndHTTP(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()

	const host = "ikev2-test.icedragon.local"
	certPEM, keyPEM := generateLoopbackIKEv2Cert(t, host)

	srv, err := ikev2.NewServer(ikev2.ServerConfig{
		ListenIP:                "127.0.0.1",
		PublicIP:                "127.0.0.1",
		DynamicPorts:            true,
		Identity:                host,
		PasswordUsers:           map[string]string{"alice": "s3cr3t"},
		Certificate:             certPEM,
		PrivateKey:              keyPEM,
		PoolPrefix:              "10.99.0.0/24",
		DNS:                     []net.IP{net.ParseIP("10.99.0.1")},
		MTU:                     1400,
		FragmentThreshold:       700,
		UseDigitalSignatureAuth: true,
	})
	if err != nil {
		t.Fatalf("NewServer: %v", err)
	}
	srv.ForceDHGroup = 14 // Also exercise INVALID_KE_PAYLOAD -> MODP-2048 negotiation

	ss, err := srv.Start(ctx)
	if err != nil {
		t.Fatalf("srv.Start: %v", err)
	}
	defer ss.Session.Close()

	// Mount a virtual HTTP server inside the responder-side gVisor TCP/IP stack.
	srvEp, srvStack, _, _, err := initGVisorL3Stack(1400, []string{"10.99.0.1/24"})
	if err != nil {
		t.Fatalf("initGVisorL3Stack(server): %v", err)
	}
	pumpCtx, cancelPump := context.WithCancel(ctx)
	var pumpWG sync.WaitGroup
	defer func() {
		cancelPump()
		srvEp.Close()
		srvStack.Close()
		for _, ep := range srvStack.CleanupEndpoints() {
			ep.Abort()
		}
		pumpWG.Wait()
	}()

	pumpWG.Add(2)
	go func() {
		defer pumpWG.Done()
		for {
			pkt := srvEp.ReadContext(pumpCtx)
			if pkt == nil {
				return
			}
			view := pkt.ToView()
			raw := append([]byte(nil), view.AsSlice()...)
			view.Release()
			pkt.DecRef()
			if len(raw) == 0 {
				continue
			}
			if werr := ss.Session.WriteOutbound(pumpCtx, raw); werr != nil {
				return
			}
		}
	}()
	go func() {
		defer pumpWG.Done()
		for pumpCtx.Err() == nil {
			raw, rerr := ss.Session.ReadInbound(pumpCtx)
			if rerr != nil {
				return
			}
			if len(raw) < 20 || header.IPVersion(raw) != header.IPv4Version {
				continue
			}
			pkt := stack.NewPacketBuffer(stack.PacketBufferOptions{
				Payload: buffer.MakeWithData(raw),
			})
			srvEp.InjectInbound(ipv4.ProtocolNumber, pkt)
			pkt.DecRef()
		}
	}()

	ln, err := gonet.ListenTCP(srvStack, tcpip.FullAddress{
		NIC:  tun.DefaultNIC,
		Port: 8080,
	}, ipv4.ProtocolNumber)
	if err != nil {
		t.Fatalf("gonet.ListenTCP: %v", err)
	}
	defer ln.Close()

	httpSrv := &http.Server{
		Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			w.WriteHeader(http.StatusOK)
			_, _ = w.Write([]byte("ok-ikev2-gvisor"))
		}),
	}
	go func() { _ = httpSrv.Serve(ln) }()
	defer httpSrv.Close()

	prof := Profile{
		ID:       "ws-loopback",
		Protocol: ProtoIKEv2,
		Server:   "127.0.0.1",
		Port:     ss.IKEPort,
		IKEv2: &IKEv2Config{
			RemoteHost: host,
			RemoteIP:   "127.0.0.1",
			Username:   "alice",
			Password:   "s3cr3t",
		},
	}
	clientCfg := ikev2.Config{
		Server:     "127.0.0.1",
		IKEPort:    ss.IKEPort,
		NATTPort:   ss.NATTPort,
		LocalID:    "alice",
		RemoteID:   host,
		Username:   "alice",
		Password:   "s3cr3t",
		CA:         certPEM,
		ServerName: host,
		Timeout:    10 * time.Second,
	}

	eng, err := startUserspaceIKEv2EngineWithConfig(ctx, prof, clientCfg, EngineOptions{DialTimeout: 8 * time.Second})
	if err != nil {
		t.Fatalf("startUserspaceIKEv2EngineWithConfig: %v", err)
	}
	defer eng.Close()

	httpClient := &http.Client{
		Timeout: 8 * time.Second,
		Transport: &http.Transport{
			DialContext: func(_ context.Context, _, addr string) (net.Conn, error) {
				return eng.OpenTunnel(addr)
			},
		},
	}
	resp, err := httpClient.Get("http://10.99.0.1:8080/hello")
	if err != nil {
		t.Fatalf("httpClient.Get over IKEv2+gVisor tunnel: %v", err)
	}
	body, err := io.ReadAll(resp.Body)
	_ = resp.Body.Close()
	if err != nil {
		t.Fatalf("read response body: %v", err)
	}
	if resp.StatusCode != http.StatusOK || string(body) != "ok-ikev2-gvisor" {
		t.Fatalf("unexpected HTTP response: status=%d body=%q", resp.StatusCode, string(body))
	}
	if err := eng.Close(); err != nil {
		t.Fatalf("eng.Close: %v", err)
	}
}

func TestMiamiSnowIKEv2ProfileVerifyCertAndRejectMismatch(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()

	// Official Miami Snow per-node server identity (`us-east-188.whiskergalaxy.com`)
	// passed from Windscribe serverlist into buildIKEv2ClientConfig (never `us-east.windscribe.com`).
	const miamiHost = "us-east-188.whiskergalaxy.com"
	miamiProf := Profile{
		ID:       "ws_acc_us_east_188_whiskergalaxy_com",
		Name:     "Miami Snow",
		Protocol: ProtoIKEv2,
		Server:   miamiHost,
		Port:     500,
		IKEv2: &IKEv2Config{
			RemoteHost: miamiHost,
			RemoteIP:   "23.82.138.110",
			Username:   "ike_user",
			Password:   "ike_pass",
		},
	}
	cfgCheck, err := buildIKEv2ClientConfig(miamiProf, EngineOptions{DialTimeout: 8 * time.Second})
	if err != nil {
		t.Fatalf("buildIKEv2ClientConfig(Miami Snow): %v", err)
	}
	if cfgCheck.Server != "23.82.138.110" || cfgCheck.RemoteID != miamiHost || cfgCheck.ServerName != miamiHost || cfgCheck.IKEPort != 500 || cfgCheck.DirectNATT {
		t.Fatalf("unexpected Miami Snow IKEv2 config: Server=%q RemoteID=%q ServerName=%q Port=%d DirectNATT=%v",
			cfgCheck.Server, cfgCheck.RemoteID, cfgCheck.ServerName, cfgCheck.IKEPort, cfgCheck.DirectNATT)
	}
	if cfgCheck.SkipVerify {
		t.Fatal("certificate verification must stay enabled")
	}

	// 1. Responder with matching Miami Snow node SAN must succeed.
	goodCert, goodKey := generateLoopbackIKEv2Cert(t, miamiHost)
	goodSrv, err := ikev2.NewServer(ikev2.ServerConfig{
		ListenIP:                "127.0.0.1",
		PublicIP:                "127.0.0.1",
		DynamicPorts:            true,
		Identity:                miamiHost,
		PasswordUsers:           map[string]string{"ike_user": "ike_pass"},
		Certificate:             goodCert,
		PrivateKey:              goodKey,
		PoolPrefix:              "10.98.0.0/24",
		UseDigitalSignatureAuth: true,
	})
	if err != nil {
		t.Fatalf("NewServer(good): %v", err)
	}
	goodSess, err := goodSrv.Start(ctx)
	if err != nil {
		t.Fatalf("goodSrv.Start: %v", err)
	}
	defer goodSess.Session.Close()

	loopProf := miamiProf
	loopProf.Port = goodSess.IKEPort
	loopProf.IKEv2 = &IKEv2Config{
		RemoteHost: miamiHost,
		RemoteIP:   "127.0.0.1",
		Username:   "ike_user",
		Password:   "ike_pass",
	}
	goodCfg, err := buildIKEv2ClientConfig(loopProf, EngineOptions{DialTimeout: 8 * time.Second})
	if err != nil {
		t.Fatalf("buildIKEv2ClientConfig(loop): %v", err)
	}
	goodCfg.Server = "127.0.0.1" // explicit loopback override after checking buildIKEv2ClientConfig resolved Server/RemoteID/ServerName above
	goodCfg.NATTPort = goodSess.NATTPort
	goodCfg.CA = goodCert
	eng, err := startUserspaceIKEv2EngineWithConfig(ctx, loopProf, goodCfg, EngineOptions{DialTimeout: 8 * time.Second})
	if err != nil {
		t.Fatalf("Miami Snow handshake with matching cert failed: %v", err)
	}
	_ = eng.Close()

	// 2. Responder presenting a mismatched SAN (even region-level or another node) MUST be rejected.
	badCert, badKey := generateLoopbackIKEv2Cert(t, "wrong-node.whiskergalaxy.com")
	badSrv, err := ikev2.NewServer(ikev2.ServerConfig{
		ListenIP:                "127.0.0.1",
		PublicIP:                "127.0.0.1",
		DynamicPorts:            true,
		Identity:                "wrong-node.whiskergalaxy.com",
		PasswordUsers:           map[string]string{"ike_user": "ike_pass"},
		Certificate:             badCert,
		PrivateKey:              badKey,
		PoolPrefix:              "10.98.1.0/24",
		UseDigitalSignatureAuth: true,
	})
	if err != nil {
		t.Fatalf("NewServer(bad): %v", err)
	}
	badSess, err := badSrv.Start(ctx)
	if err != nil {
		t.Fatalf("badSrv.Start: %v", err)
	}
	defer badSess.Session.Close()

	badProf := loopProf
	badProf.Port = badSess.IKEPort
	badCfg, err := buildIKEv2ClientConfig(badProf, EngineOptions{DialTimeout: 8 * time.Second})
	if err != nil {
		t.Fatalf("buildIKEv2ClientConfig(bad): %v", err)
	}
	badCfg.Server = "127.0.0.1"
	badCfg.NATTPort = badSess.NATTPort
	badCfg.CA = badCert
	if _, err := startUserspaceIKEv2EngineWithConfig(ctx, badProf, badCfg, EngineOptions{DialTimeout: 8 * time.Second}); err == nil || !strings.Contains(err.Error(), "does not match certificate") {
		t.Fatalf("expected hostname mismatch rejection for mismatched cert, got %v", err)
	}
}
