//go:build with_gvisor

package profiles

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"errors"
	"math/big"
	"net"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/quic-go/quic-go"
	"github.com/quic-go/quic-go/http3"
	"github.com/quic-go/quic-go/quicvarint"
	"github.com/sagernet/gvisor/pkg/tcpip/header"
)

func TestMASQUELoopbackHTTP3ConnectIPAndSPKIPin(t *testing.T) {
	srvPriv, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	srvSPKI, err := x509.MarshalPKIXPublicKey(&srvPriv.PublicKey)
	if err != nil {
		t.Fatal(err)
	}
	serial, _ := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 62))
	tmpl := &x509.Certificate{
		SerialNumber: serial,
		Subject:      pkix.Name{CommonName: "consumer-masque.cloudflareclient.com"},
		DNSNames:     []string{"consumer-masque.cloudflareclient.com", "cloudflareaccess.com"},
		IPAddresses:  []net.IP{net.ParseIP("127.0.0.1")},
		NotBefore:    time.Now().Add(-time.Hour),
		NotAfter:     time.Now().Add(24 * time.Hour),
		KeyUsage:     x509.KeyUsageDigitalSignature | x509.KeyUsageKeyEncipherment,
		ExtKeyUsage:  []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
	}
	certDER, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &srvPriv.PublicKey, srvPriv)
	if err != nil {
		t.Fatal(err)
	}

	cliPriv, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	cliPKCS8, _ := x509.MarshalPKCS8PrivateKey(cliPriv)

	gotConnect := make(chan string, 1)
	gotIPPacket := make(chan []byte, 4)

	udpConn, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.ParseIP("127.0.0.1"), Port: 0})
	if err != nil {
		t.Fatal(err)
	}
	defer udpConn.Close()

	tlsSrvCfg := http3.ConfigureTLSConfig(&tls.Config{
		Certificates: []tls.Certificate{{Certificate: [][]byte{certDER}, PrivateKey: srvPriv}},
	})
	tr := &quic.Transport{Conn: udpConn}
	defer tr.Close()
	ln, err := tr.ListenEarly(tlsSrvCfg, &quic.Config{EnableDatagrams: true})
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()

	h3Srv := &http3.Server{
		EnableDatagrams: true,
		Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if r.Method == http.MethodConnect && r.Proto == "cf-connect-ip" {
				w.Header().Set(http3.CapsuleProtocolHeader, "?1")
				w.WriteHeader(http.StatusOK)
				select {
				case gotConnect <- r.Proto:
				default:
				}
				if hs, ok := w.(http3.HTTPStreamer); ok {
					str := hs.HTTPStream()
					go func() {
						for {
							dg, err := str.ReceiveDatagram(r.Context())
							if err != nil {
								return
							}
							select {
							case gotIPPacket <- dg:
							default:
							}
						}
					}()
					<-r.Context().Done()
				}
				return
			}
			w.WriteHeader(http.StatusBadRequest)
		}),
	}
	defer h3Srv.Close()
	go func() { _ = h3Srv.ServeListener(ln) }()

	port := ln.Addr().(*net.UDPAddr).Port
	p := Profile{
		Name:     "Test-MASQUE-Loopback",
		Protocol: ProtoMASQUE,
		Server:   "127.0.0.1",
		Port:     port,
		TLS:      true,
		SNI:      "consumer-masque.cloudflareclient.com",
		MASQUE: &MASQUEConfig{
			DeviceID:        "dev-masque-1",
			PrivateKeyPKCS8: base64.StdEncoding.EncodeToString(cliPKCS8),
			EndpointPinSPKI: base64.StdEncoding.EncodeToString(srvSPKI),
			LocalAddresses:  []string{"172.16.0.2/32"},
			SNI:             "consumer-masque.cloudflareclient.com",
			MTU:             1280,
		},
	}

	eng, err := StartEngine(context.Background(), p, EngineOptions{DialTimeout: 4 * time.Second})
	if err != nil {
		t.Fatalf("StartEngine MASQUE failed: %v", err)
	}
	defer eng.Close()

	select {
	case proto := <-gotConnect:
		if proto != "cf-connect-ip" {
			t.Fatalf("unexpected CONNECT protocol %q", proto)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("timed out waiting for HTTP/3 CONNECT cf-connect-ip")
	}

	// Open a TCP dial through gVisor stack -> must emit ContextID=0 + IPv4 TCP SYN datagram!
	go func() {
		_, _ = eng.OpenTunnel("93.184.216.34:80")
	}()

	select {
	case dg := <-gotIPPacket:
		ctxID, n, err := quicvarint.Parse(dg)
		if err != nil || ctxID != 0 || n >= len(dg) {
			t.Fatalf("invalid CONNECT-IP datagram: err=%v ctxID=%d len=%d", err, ctxID, len(dg))
		}
		ipPkt := dg[n:]
		if header.IPVersion(ipPkt) != header.IPv4Version {
			t.Fatalf("expected IPv4 encapsulated packet, got version %d", header.IPVersion(ipPkt))
		}
	case <-time.After(3 * time.Second):
		t.Fatal("timed out waiting for CONNECT-IP HTTP/3 datagram")
	}

	// Verify bad SPKI pin rejects handshake!
	badProf := p
	badCfg := *p.MASQUE
	badCfg.EndpointPinSPKI = base64.StdEncoding.EncodeToString([]byte("wrong-spki-pin-material-0123456789"))
	badProf.MASQUE = &badCfg
	if badEng, err := StartEngine(context.Background(), badProf, EngineOptions{DialTimeout: 2 * time.Second}); err == nil {
		_ = badEng.Close()
		t.Fatal("expected SPKI pin mismatch to reject MASQUE handshake")
	}
}

func TestNormalizeMASQUESNIAndPort(t *testing.T) {
	if got := normalizeMASQUESNI("consumer-masque.cloudflareclient.com"); got != defaultMASQUESNI {
		t.Fatalf("normalizeMASQUESNI(legacy) = %q, want %q", got, defaultMASQUESNI)
	}
	if got := normalizeMASQUESNI("CONSUMER-MASQUE.CLOUDFLARECLIENT.COM"); got != defaultMASQUESNI {
		t.Fatalf("normalizeMASQUESNI(legacy upper) = %q, want %q", got, defaultMASQUESNI)
	}
	if got := normalizeMASQUESNI(""); got != defaultMASQUESNI {
		t.Fatalf("normalizeMASQUESNI(empty) = %q, want %q", got, defaultMASQUESNI)
	}
	if got := normalizeMASQUESNI("custom.example.com"); got != "custom.example.com" {
		t.Fatalf("normalizeMASQUESNI(custom) = %q, want custom.example.com", got)
	}

	for _, wgPort := range []int{-1, 0, 500, 1701, 2408, 4500, 51820} {
		if got := normalizeMASQUEPort(wgPort); got != 443 {
			t.Fatalf("normalizeMASQUEPort(%d) = %d, want 443", wgPort, got)
		}
	}
	for _, validPort := range []int{443, 4443, 8443, 80} {
		if got := normalizeMASQUEPort(validPort); got != validPort {
			t.Fatalf("normalizeMASQUEPort(%d) = %d, want %d", validPort, got, validPort)
		}
	}

	parsed, err := parseMASQUEURI("warp-masque://dGVzdGtleQ==@162.159.198.2:2408?sni=consumer-masque.cloudflareclient.com#Legacy")
	if err != nil {
		t.Fatalf("parseMASQUEURI failed: %v", err)
	}
	if parsed.Port != 443 || parsed.SNI != defaultMASQUESNI || parsed.MASQUE.SNI != defaultMASQUESNI {
		t.Fatalf("parseMASQUEURI did not normalize legacy SNI/port: port=%d sni=%q masque.sni=%q", parsed.Port, parsed.SNI, parsed.MASQUE.SNI)
	}
	parsed.Port = 2408
	parsed.MASQUE.SNI = legacyMASQUESNI
	built := BuildMASQUEShareURI(parsed)
	if !strings.Contains(built, "@162.159.198.2:443?") || !strings.Contains(built, "sni="+defaultMASQUESNI) {
		t.Fatalf("BuildMASQUEShareURI did not normalize legacy SNI/port: %s", built)
	}

	cliPriv, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	cliPKCS8, _ := x509.MarshalPKCS8PrivateKey(cliPriv)
	tlsCfg, err := buildMASQUETLSConfig(&MASQUEConfig{
		PrivateKeyPKCS8: base64.StdEncoding.EncodeToString(cliPKCS8),
		EndpointPinSPKI: base64.StdEncoding.EncodeToString([]byte("wrong-spki-pin-material-0123456789")),
		SNI:             legacyMASQUESNI,
	})
	if err != nil {
		t.Fatalf("buildMASQUETLSConfig failed: %v", err)
	}
	if tlsCfg.ServerName != defaultMASQUESNI {
		t.Fatalf("tlsCfg.ServerName = %q, want %q", tlsCfg.ServerName, defaultMASQUESNI)
	}
	srvPriv, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	serial, _ := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 62))
	tmpl := &x509.Certificate{SerialNumber: serial, NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().Add(time.Hour)}
	certDER, _ := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &srvPriv.PublicKey, srvPriv)
	if verr := tlsCfg.VerifyPeerCertificate([][]byte{certDER}, nil); !errors.Is(verr, errMASQUESPKIPinMismatch) {
		t.Fatalf("VerifyPeerCertificate error = %v, want errMASQUESPKIPinMismatch", verr)
	}
}
