package ikev2

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/rsa"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/binary"
	"encoding/pem"
	"math/big"
	"net"
	"testing"
	"time"
)

func generateTestCert(t *testing.T, dnsName string) (certPEM, keyPEM []byte) {
	t.Helper()
	priv, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	tmpl := &x509.Certificate{
		SerialNumber: big.NewInt(42),
		Subject:      pkix.Name{CommonName: dnsName},
		DNSNames:     []string{dnsName},
		IPAddresses:  []net.IP{net.IPv4(127, 0, 0, 1)},
		NotBefore:    time.Now().Add(-time.Hour),
		NotAfter:     time.Now().Add(24 * time.Hour),
		KeyUsage:     x509.KeyUsageDigitalSignature | x509.KeyUsageKeyEncipherment,
		ExtKeyUsage:  []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
	}
	der, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &priv.PublicKey, priv)
	if err != nil {
		t.Fatal(err)
	}
	certPEM = pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der})
	keyPEM = pem.EncodeToMemory(&pem.Block{Type: "RSA PRIVATE KEY", Bytes: x509.MarshalPKCS1PrivateKey(priv)})
	return certPEM, keyPEM
}

func makeTestIPv4Packet(src, dst net.IP, payload []byte) []byte {
	total := 20 + len(payload)
	pkt := make([]byte, total)
	pkt[0] = 0x45
	binary.BigEndian.PutUint16(pkt[2:4], uint16(total))
	pkt[8] = 64
	pkt[9] = 17
	copy(pkt[12:16], src.To4())
	copy(pkt[16:20], dst.To4())
	copy(pkt[20:], payload)
	return pkt
}

func TestIKEv2EAPMSCHAPv2DigitalSigFragmentationAndESPRoundtrip(t *testing.T) {
	certPEM, keyPEM := generateTestCert(t, "ikev2.test.local")

	for _, tc := range []struct {
		name           string
		forceDH        uint16
		directNATT     bool
		fragThreshold  int
		digitalSigAuth bool
	}{
		{name: "ecp256_rsa_method1_unfragmented", forceDH: dhECP256, fragThreshold: 0, digitalSigAuth: false},
		{name: "invalid_ke_fallback_modp2048_rfc7427_skf_fragments_direct_natt", forceDH: dhMODP2048, directNATT: true, fragThreshold: 220, digitalSigAuth: true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
			defer cancel()

			srv, err := NewServer(ServerConfig{
				ListenIP:                "127.0.0.1",
				PublicIP:                "127.0.0.1",
				DynamicPorts:            true,
				Identity:                "ikev2.test.local",
				PasswordUsers:           map[string]string{"ws_ikev2_user": "ws_ikev2_pass"},
				Certificate:             certPEM,
				PrivateKey:              keyPEM,
				DNS:                     []net.IP{net.IPv4(1, 1, 1, 1)},
				FragmentThreshold:       tc.fragThreshold,
				UseDigitalSignatureAuth: tc.digitalSigAuth,
			})
			if err != nil {
				t.Fatal(err)
			}
			srv.ForceDHGroup = tc.forceDH
			ss, err := srv.Start(ctx)
			if err != nil {
				t.Fatal(err)
			}
			defer ss.Session.Close()

			cli := NewClient(Config{
				Server:     "ikev2.test.local",
				IKEPort:    ss.IKEPort,
				NATTPort:   ss.NATTPort,
				DirectNATT: tc.directNATT,
				ResolveIPv4: func(_ context.Context, host string) (net.IP, error) {
					return net.IPv4(127, 0, 0, 1), nil
				},
				LocalID:    "ws_ikev2_user",
				RemoteID:   "ikev2.test.local",
				Username:   "ws_ikev2_user",
				Password:   "ws_ikev2_pass",
				CA:         certPEM,
				ServerName: "ikev2.test.local",
				Timeout:    6 * time.Second,
			})
			cs, err := cli.Start(ctx)
			if err != nil {
				t.Fatalf("client Start failed: %v", err)
			}
			defer cs.Close()

			if !cs.LocalPrefix.Addr().Is4() {
				t.Fatalf("expected IPv4 local prefix, got %v", cs.LocalPrefix)
			}
			if len(cs.DNSServers) == 0 || !cs.DNSServers[0].Equal(net.IPv4(1, 1, 1, 1)) {
				t.Fatalf("expected pushed DNS 1.1.1.1, got %v", cs.DNSServers)
			}

			// Verify bidirectional ESP encryption/decryption over NAT-T UDP.
			msg := []byte("icedragon-esp-ping")
			outPkt := makeTestIPv4Packet(cs.LocalPrefix.Addr().AsSlice(), net.IPv4(8, 8, 8, 8), msg)
			if err := cs.WriteOutbound(ctx, outPkt); err != nil {
				t.Fatal(err)
			}
			gotAtSrv, err := ss.Session.ReadInbound(ctx)
			if err != nil {
				t.Fatal(err)
			}
			if !bytes.HasSuffix(gotAtSrv, msg) {
				t.Fatalf("server received unexpected ESP payload: %x", gotAtSrv)
			}

			replyMsg := []byte("icedragon-esp-pong")
			replyPkt := makeTestIPv4Packet(net.IPv4(8, 8, 8, 8), cs.LocalPrefix.Addr().AsSlice(), replyMsg)
			if err := ss.Session.WriteOutbound(ctx, replyPkt); err != nil {
				t.Fatal(err)
			}
			gotAtCli, err := cs.ReadInbound(ctx)
			if err != nil {
				t.Fatal(err)
			}
			if !bytes.HasSuffix(gotAtCli, replyMsg) {
				t.Fatalf("client received unexpected ESP reply: %x", gotAtCli)
			}
		})
	}
}
