package ikev2

import (
	"bytes"
	"context"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha1"
	"crypto/sha256"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/asn1"
	"encoding/binary"
	"encoding/pem"
	"errors"
	"math/big"
	"net"
	"strings"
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
		forceEncr      uint16
		forcePRF       uint16
		forceInteg     uint16
		directNATT     bool
		fragThreshold  int
		digitalSigAuth bool
	}{
		{name: "ecp256_rsa_method1_unfragmented", forceDH: dhECP256, forceEncr: encrAESCBC, forcePRF: prfHMACSHA256, forceInteg: integHMACSHA256_128, fragThreshold: 0, digitalSigAuth: false},
		{name: "invalid_ke_fallback_modp2048_rfc7427_skf_fragments_direct_natt", forceDH: dhMODP2048, forceEncr: encrAESCBC, forcePRF: prfHMACSHA256, forceInteg: integHMACSHA256_128, directNATT: true, fragThreshold: 220, digitalSigAuth: true},
		{name: "aes256gcm16_sha384_ecp384_skf_fragments", forceDH: dhECP384, forceEncr: encrAESGCM16, forcePRF: prfHMACSHA384, fragThreshold: 220, digitalSigAuth: true},
		{name: "aes256cbc_sha512_modp3072", forceDH: dhMODP3072, forceEncr: encrAESCBC, forcePRF: prfHMACSHA512, forceInteg: integHMACSHA512_256, fragThreshold: 0, digitalSigAuth: true},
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
			srv.ForceEncrID = tc.forceEncr
			srv.ForcePRFID = tc.forcePRF
			srv.ForceIntegID = tc.forceInteg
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

func TestIKEv2CryptoSuitesAndDHRoundtrip(t *testing.T) {
	// 1. DH agreement across ECP-256, ECP-384, MODP-2048, MODP-3072, MODP-4096.
	for _, group := range []uint16{dhECP256, dhECP384, dhMODP2048, dhMODP3072, dhMODP4096} {
		a, pubA, err := generateDHKey(group)
		if err != nil {
			t.Fatalf("generateDHKey(%d) A: %v", group, err)
		}
		b, pubB, err := generateDHKey(group)
		if err != nil {
			t.Fatalf("generateDHKey(%d) B: %v", group, err)
		}
		if len(pubA) != dhPublicSize(group) || len(pubB) != dhPublicSize(group) {
			t.Fatalf("group %d public size mismatch: got %d/%d want %d", group, len(pubA), len(pubB), dhPublicSize(group))
		}
		secA, err := a.secret(pubB)
		if err != nil {
			t.Fatalf("group %d secret A: %v", group, err)
		}
		secB, err := b.secret(pubA)
		if err != nil {
			t.Fatalf("group %d secret B: %v", group, err)
		}
		if !bytes.Equal(secA, secB) {
			t.Fatalf("group %d shared secret mismatch", group)
		}
	}

	// 2. PRF and PRF+ lengths across SHA-256, SHA-384, SHA-512.
	for _, tc := range []struct {
		prfID uint16
		want  int
	}{
		{prfHMACSHA256, 32},
		{prfHMACSHA384, 48},
		{prfHMACSHA512, 64},
	} {
		out := prfWith(tc.prfID, []byte("key"), []byte("data"))
		if len(out) != tc.want {
			t.Fatalf("prfWith(%d) len=%d want %d", tc.prfID, len(out), tc.want)
		}
		exp := prfPlusWith(tc.prfID, []byte("key"), []byte("seed"), tc.want*3+7)
		if len(exp) != tc.want*3+7 {
			t.Fatalf("prfPlusWith(%d) len=%d want %d", tc.prfID, len(exp), tc.want*3+7)
		}
	}

	// 3. SA proposal encode/decode and AEAD+INTEG rejection.
	sa := ikeProposalsPayload(dhECP256, dhECP384, dhMODP2048, dhMODP3072, dhMODP4096)
	chosen, ok := selectIKESuite(sa.data, dhECP384)
	if !ok || !chosen.aead || chosen.encrID != encrAESGCM16 || chosen.dhGroup != dhECP384 {
		t.Fatalf("unexpected selected IKE suite: ok=%v suite=%+v", ok, chosen)
	}
	badAEAD := encodeProposal(1, protocolIKE, nil, []transform{
		{typeID: transformEncryption, id: encrAESGCM16, keyLen: 256},
		{typeID: transformPRF, id: prfHMACSHA256},
		{typeID: transformIntegrity, id: integHMACSHA256_128},
		{typeID: transformDH, id: dhECP256},
	}, false)
	if _, ok := selectIKESuite(badAEAD, dhECP256); ok {
		t.Fatal("expected AEAD proposal with non-zero integrity transform to be rejected")
	}

	// 4. IKE SK / SKF and ESP round-trips for GCM-16 and CBC+SHA384/SHA512.
	ni := bytes.Repeat([]byte{0x11}, 32)
	nr := bytes.Repeat([]byte{0x22}, 32)
	shared := bytes.Repeat([]byte{0x33}, 48)
	suites := []struct {
		name string
		ike  ikeSuite
		esp  espSuite
	}{
		{
			name: "gcm16_sha256",
			ike:  ikeSuite{encrID: encrAESGCM16, encrKeyLen: 36, aead: true, prfID: prfHMACSHA256, prfLen: 32, icvLen: 16, dhGroup: dhECP256},
			esp:  espSuite{encrID: encrAESGCM16, encrKeyLen: 36, aead: true, icvLen: 16},
		},
		{
			name: "gcm16_sha384",
			ike:  ikeSuite{encrID: encrAESGCM16, encrKeyLen: 36, aead: true, prfID: prfHMACSHA384, prfLen: 48, icvLen: 16, dhGroup: dhECP384},
			esp:  espSuite{encrID: encrAESGCM16, encrKeyLen: 36, aead: true, icvLen: 16},
		},
		{
			name: "cbc_sha384",
			ike:  ikeSuite{encrID: encrAESCBC, encrKeyLen: 32, prfID: prfHMACSHA384, prfLen: 48, integID: integHMACSHA384_192, integKeyLen: 48, icvLen: 24, dhGroup: dhMODP3072},
			esp:  espSuite{encrID: encrAESCBC, encrKeyLen: 32, integID: integHMACSHA384_192, integKeyLen: 48, icvLen: 24},
		},
		{
			name: "cbc_sha512",
			ike:  ikeSuite{encrID: encrAESCBC, encrKeyLen: 32, prfID: prfHMACSHA512, prfLen: 64, integID: integHMACSHA512_256, integKeyLen: 64, icvLen: 32, dhGroup: dhMODP4096},
			esp:  espSuite{encrID: encrAESCBC, encrKeyLen: 32, integID: integHMACSHA512_256, integKeyLen: 64, icvLen: 32},
		},
	}
	for _, tc := range suites {
		t.Run(tc.name, func(t *testing.T) {
			keys := deriveIKEKeysWithSuite(tc.ike, ni, nr, shared, 111, 222)
			inner := []payload{{typeID: payloadNonce, data: bytes.Repeat([]byte{0xab}, 200)}}
			hdr := ikeHeader{initiatorSPI: 111, responderSPI: 222, exchange: exchangeIKEAuth, flags: flagInitiator, messageID: 1}
			enc, err := encryptMessageWithSuite(hdr, inner, keys, tc.ike, true)
			if err != nil {
				t.Fatalf("encryptMessageWithSuite: %v", err)
			}
			_, got, err := decryptMessageWithSuite(enc, keys, tc.ike, true)
			if err != nil || len(got) != 1 || !bytes.Equal(got[0].data, inner[0].data) {
				t.Fatalf("decryptMessageWithSuite failed: err=%v len=%d", err, len(got))
			}
			// Flip a byte and verify integrity/AEAD rejects it.
			tampered := append([]byte(nil), enc...)
			tampered[len(tampered)-1] ^= 0xff
			if _, _, err := decryptMessageWithSuite(tampered, keys, tc.ike, true); err == nil {
				t.Fatal("expected tampered IKE message to fail authentication")
			}
			// Fragmented SKF round-trip.
			frags, err := encryptFragmentedPayloadsWithSuite(hdr, inner, keys, tc.ike, false, 64)
			if err != nil || len(frags) < 2 {
				t.Fatalf("encryptFragmentedPayloadsWithSuite: err=%v count=%d", err, len(frags))
			}
			var col skfCollector
			var assembled []byte
			var firstNext uint8
			var ready bool
			for _, f := range frags {
				fh, inext, fn, ft, pt, derr := decryptSKRawWithSuite(f, keys, tc.ike, false)
				if derr != nil {
					t.Fatalf("decryptSKRawWithSuite fragment: %v", derr)
				}
				firstNext, assembled, ready = col.push(fh, inext, fn, ft, pt)
			}
			if !ready {
				t.Fatal("SKF collector did not reassemble all fragments")
			}
			decoded, err := parseDecryptedPayloads(firstNext, assembled)
			if err != nil || len(decoded) != 1 || !bytes.Equal(decoded[0].data, inner[0].data) {
				t.Fatalf("SKF reassembled payload mismatch: err=%v", err)
			}
			// ESP round-trip + tamper + replay rejection.
			espMat := deriveESPKeysWithSuite(keys, tc.ike.prfID, tc.esp, nil, ni, nr)
			ini := newInitiatorESPWithSuite(0x1002, 0x1001, tc.esp, espMat)
			rsp := newResponderESPWithSuite(0x1001, 0x1002, tc.esp, espMat)
			ipPkt := makeTestIPv4Packet(net.IPv4(10, 0, 0, 2), net.IPv4(1, 1, 1, 1), []byte("roundtrip-esp"))
			wire, err := ini.encapsulate(ipPkt)
			if err != nil {
				t.Fatalf("esp encapsulate: %v", err)
			}
			decPkt, err := rsp.decapsulate(wire)
			if err != nil || !bytes.Equal(decPkt, ipPkt) {
				t.Fatalf("esp decapsulate failed: err=%v", err)
			}
			if _, err := rsp.decapsulate(wire); err == nil {
				t.Fatal("expected replayed ESP packet to be rejected")
			}
			badWire := append([]byte(nil), wire...)
			badWire[len(badWire)-1] ^= 0x55
			if _, err := rsp.decapsulate(badWire); err == nil {
				t.Fatal("expected tampered ESP packet to be rejected")
			}
		})
	}
}

func TestParseIPv4SelectorsSkipsIPv6(t *testing.T) {
	// Build mixed [IPv6 (40B), IPv4 (16B)] TS payload.
	body := []byte{2, 0, 0, 0}
	v6 := make([]byte, 40)
	v6[0] = tsIPv6
	binary.BigEndian.PutUint16(v6[2:4], 40)
	binary.BigEndian.PutUint16(v6[6:8], 65535)
	v4 := make([]byte, 16)
	v4[0] = tsIPv4
	binary.BigEndian.PutUint16(v4[2:4], 16)
	binary.BigEndian.PutUint16(v4[6:8], 65535)
	copy(v4[8:12], net.IPv4(10, 0, 0, 2).To4())
	copy(v4[12:16], net.IPv4(10, 0, 0, 2).To4())
	mixed := append(append(body, v6...), v4...)
	sels, err := parseIPv4Selectors(mixed)
	if err != nil || len(sels) != 1 || !sels[0][0].Equal(net.IPv4(10, 0, 0, 2)) {
		t.Fatalf("expected IPv6 skipped and IPv4 kept, got err=%v sels=%v", err, sels)
	}
	// IPv6-only must fail.
	onlyV6 := append([]byte{1, 0, 0, 0}, v6...)
	if _, err := parseIPv4Selectors(onlyV6); err == nil {
		t.Fatal("expected IPv6-only selector list to return error")
	}
	// Bad IPv6 selector length must fail.
	badV6 := append([]byte{1, 0, 0, 0}, v6[:20]...)
	binary.BigEndian.PutUint16(badV6[6:8], 20)
	if _, err := parseIPv4Selectors(badV6); err == nil {
		t.Fatal("expected malformed IPv6 selector length to return error")
	}
}

func TestProbeInitAndValidateResponse(t *testing.T) {
	req, err := BuildProbeInit()
	if err != nil {
		t.Fatalf("BuildProbeInit: %v", err)
	}
	reqHdr, err := parseIKEHeader(req)
	if err != nil {
		t.Fatalf("parseIKEHeader(req): %v", err)
	}
	// 1. Valid SA response passes.
	okResp, err := marshalMessage(ikeHeader{
		initiatorSPI: reqHdr.initiatorSPI,
		responderSPI: 0xdeadbeef01,
		exchange:     exchangeIKEInit,
		flags:        flagResponse,
	}, []payload{ikeSelectedProposalPayload(defaultIKESuite())})
	if err != nil || !ValidateProbeInitResponse(req, okResp) {
		t.Fatalf("expected valid SA probe response accepted, err=%v", err)
	}
	// 2. NO_PROPOSAL_CHOSEN rejected.
	noProp, _ := marshalMessage(ikeHeader{
		initiatorSPI: reqHdr.initiatorSPI,
		responderSPI: 0xdeadbeef01,
		exchange:     exchangeIKEInit,
		flags:        flagResponse,
	}, []payload{notifyPayload(notifyNoProposalChosen, nil)})
	if ValidateProbeInitResponse(req, noProp) {
		t.Fatal("expected NO_PROPOSAL_CHOSEN rejected")
	}
	// 3. Mismatched Initiator SPI rejected.
	badSPI, _ := marshalMessage(ikeHeader{
		initiatorSPI: reqHdr.initiatorSPI ^ 1,
		responderSPI: 0xdeadbeef01,
		exchange:     exchangeIKEInit,
		flags:        flagResponse,
	}, []payload{ikeSelectedProposalPayload(defaultIKESuite())})
	if ValidateProbeInitResponse(req, badSPI) {
		t.Fatal("expected mismatched Initiator SPI rejected")
	}
	// 4. INVALID_KE_PAYLOAD for supported ECP-384 accepted; unsupported group rejected.
	ke384 := make([]byte, 2)
	binary.BigEndian.PutUint16(ke384, dhECP384)
	invKEOk, _ := marshalMessage(ikeHeader{
		initiatorSPI: reqHdr.initiatorSPI,
		exchange:     exchangeIKEInit,
		flags:        flagResponse,
	}, []payload{notifyPayload(notifyInvalidKE, ke384)})
	if !ValidateProbeInitResponse(req, invKEOk) {
		t.Fatal("expected INVALID_KE_PAYLOAD for supported ECP-384 accepted")
	}
	keBad := make([]byte, 2)
	binary.BigEndian.PutUint16(keBad, 99)
	invKEBad, _ := marshalMessage(ikeHeader{
		initiatorSPI: reqHdr.initiatorSPI,
		exchange:     exchangeIKEInit,
		flags:        flagResponse,
	}, []payload{notifyPayload(notifyInvalidKE, keBad)})
	if ValidateProbeInitResponse(req, invKEBad) {
		t.Fatal("expected INVALID_KE_PAYLOAD for unsupported group rejected")
	}
	// 5. RFC 7296 §2.6 COOKIE response (responderSPI == 0) accepted as live responder.
	cookieResp, _ := marshalMessage(ikeHeader{
		initiatorSPI: reqHdr.initiatorSPI,
		exchange:     exchangeIKEInit,
		flags:        flagResponse,
	}, []payload{notifyPayload(notifyCookie, []byte("cookie-bytes"))})
	if !ValidateProbeInitResponse(req, cookieResp) {
		t.Fatal("expected COOKIE IKE_SA_INIT response accepted")
	}
}

func TestVerifyRSAPSSOmittedHashDefaultsToSHA1(t *testing.T) {
	priv, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	cert := &x509.Certificate{PublicKey: &priv.PublicKey}
	signed := []byte("rfc8017-default-sha1-pss")
	d1 := sha1.Sum(signed)
	sig1, err := rsa.SignPSS(rand.Reader, priv, crypto.SHA1, d1[:], nil)
	if err != nil {
		t.Fatal(err)
	}
	algBytes, err := asn1.Marshal(pkix.AlgorithmIdentifier{Algorithm: oidRSAPSS})
	if err != nil {
		t.Fatal(err)
	}
	body := append([]byte{byte(len(algBytes))}, algBytes...)
	body = append(body, sig1...)
	if err := verifyResponderSignature(cert, authDigitalSignature, signed, body); err != nil {
		t.Fatalf("expected omitted PSS hashAlgorithm to default to SHA-1: %v", err)
	}
	d256 := sha256.Sum256(signed)
	sig256, err := rsa.SignPSS(rand.Reader, priv, crypto.SHA256, d256[:], nil)
	if err != nil {
		t.Fatal(err)
	}
	badBody := append([]byte{byte(len(algBytes))}, algBytes...)
	badBody = append(badBody, sig256...)
	if err := verifyResponderSignature(cert, authDigitalSignature, signed, badBody); err == nil {
		t.Fatal("expected SHA-256 PSS signature with omitted hashAlgorithm to be rejected")
	}
}

func TestClientHandleRekeyChildWithAndWithoutPFS(t *testing.T) {
	suite := ikeSuite{encrID: encrAESGCM16, encrKeyLen: 36, aead: true, prfID: prfHMACSHA384, prfLen: 48, icvLen: 16, dhGroup: dhECP384}
	esp := espSuite{encrID: encrAESGCM16, encrKeyLen: 36, aead: true, icvLen: 16}
	ni := bytes.Repeat([]byte{0x01}, 32)
	nr := bytes.Repeat([]byte{0x02}, 32)
	keys := deriveIKEKeysWithSuite(suite, ni, nr, bytes.Repeat([]byte{0x03}, 48), 1, 2)
	oldMat := deriveESPKeysWithSuite(keys, suite.prfID, esp, nil, ni, nr)
	oldClientSA := newInitiatorESPWithSuite(0xaa02, 0xaa01, esp, oldMat)
	ct := &clientTransport{
		settings: clientSettings{logger: nil},
		ikeSuite: suite,
		keys:     keys,
		esp:      oldClientSA,
		assigned: net.IPv4(10, 0, 0, 5),
	}
	for _, withPFS := range []bool{false, true} {
		curOutSPI := ct.esp.outbound.spi
		var rekeySPIBytes [4]byte
		binary.BigEndian.PutUint32(rekeySPIBytes[:], curOutSPI)
		rekeyNotify := payload{
			typeID: payloadNotify,
			data:   append([]byte{protocolESP, 4, byte(notifyRekeySA >> 8), byte(notifyRekeySA & 0xff)}, rekeySPIBytes[:]...),
		}
		peerNonce, _ := randomBytes(32)
		peerNewSPI := uint32(0xbb01)
		if withPFS {
			peerNewSPI = 0xcc01
		}
		inner := []payload{
			rekeyNotify,
			espSelectedProposal(peerNewSPI, esp),
			{typeID: payloadNonce, data: peerNonce},
			trafficSelectorPayload(payloadTSi, net.IPv4zero, net.IPv4bcast),
			trafficSelectorPayload(payloadTSr, ct.assigned, ct.assigned),
		}
		var peerDH *dhKeyPair
		if withPFS {
			var peerPub []byte
			var err error
			peerDH, peerPub, err = generateDHKey(dhECP384)
			if err != nil {
				t.Fatal(err)
			}
			inner = append(inner, keyExchangePayload(dhECP384, peerPub))
		}
		// Ensure logger is non-nil for rekey log call.
		ct.settings, _ = resolveClientSettings(context.Background(), Config{
			Server: "127.0.0.1", LocalID: "a", RemoteID: "b", PSK: "s",
		})
		resp := ct.handleRekeyChild(inner)
		saItem, ok := firstPayload(resp, payloadSA)
		if !ok {
			t.Fatalf("withPFS=%v: missing SA in rekey response", withPFS)
		}
		ourSPIBytes, chosenESP, ok := selectESPSuite(saItem.data)
		if !ok || !chosenESP.aead {
			t.Fatalf("withPFS=%v: unexpected ESP suite in rekey response", withPFS)
		}
		ourNonceItem, ok := firstPayload(resp, payloadNonce)
		if !ok {
			t.Fatalf("withPFS=%v: missing Nonce in rekey response", withPFS)
		}
		var dhShared []byte
		if withPFS {
			// Verify selected ESP SA proposal echoes transformDH matching ECP-384 per RFC 7296 §1.3.3.
			var sawDH bool
			if len(saItem.data) >= 8+4 {
				rawT := saItem.data[8+4:]
				for len(rawT) >= 8 {
					tLen := int(binary.BigEndian.Uint16(rawT[2:4]))
					if tLen < 8 || tLen > len(rawT) {
						break
					}
					if rawT[4] == transformDH && binary.BigEndian.Uint16(rawT[6:8]) == dhECP384 {
						sawDH = true
					}
					rawT = rawT[tLen:]
				}
			}
			if !sawDH {
				t.Fatal("withPFS=true: expected selected Child SA proposal to echo DH ECP-384 transform")
			}
			keItem, ok := firstPayload(resp, payloadKE)
			if !ok {
				t.Fatalf("withPFS=true: missing KE in rekey response")
			}
			ourPub, err := parseKeyExchange(keItem.data, dhECP384)
			if err != nil {
				t.Fatal(err)
			}
			dhShared, err = peerDH.secret(ourPub)
			if err != nil {
				t.Fatal(err)
			}
		}
		newMat := deriveESPKeysWithSuite(keys, suite.prfID, chosenESP, dhShared, peerNonce, ourNonceItem.data)
		peerSA := newInitiatorESPWithSuite(binary.BigEndian.Uint32(ourSPIBytes), peerNewSPI, chosenESP, newMat)
		pkt := makeTestIPv4Packet(net.IPv4(8, 8, 8, 8), ct.assigned, []byte("after-rekey"))
		wire, err := peerSA.encapsulate(pkt)
		if err != nil {
			t.Fatal(err)
		}
		got, err := ct.esp.decapsulate(wire)
		if err != nil || !bytes.Equal(got, pkt) {
			t.Fatalf("withPFS=%v: new SA failed to decapsulate peer packet: err=%v", withPFS, err)
		}
		reply := makeTestIPv4Packet(ct.assigned, net.IPv4(8, 8, 8, 8), []byte("rekey-reply"))
		rwire, err := ct.esp.encapsulate(reply)
		if err != nil {
			t.Fatal(err)
		}
		rgot, err := peerSA.decapsulate(rwire)
		if err != nil || !bytes.Equal(rgot, reply) {
			t.Fatalf("withPFS=%v: peer SA failed to decapsulate client reply: err=%v", withPFS, err)
		}
		// Deleting superseded Child SA (prevESP) must acknowledge paired inbound SPI and NOT be fatal.
		oldOutSPI := ct.prevESP.outbound.spi
		oldInSPI := ct.prevESP.inbound.spi
		delBody := make([]byte, 8)
		delBody[0] = protocolESP
		delBody[1] = 4
		binary.BigEndian.PutUint16(delBody[2:4], 1)
		binary.BigEndian.PutUint32(delBody[4:8], oldOutSPI)
		delResp, fatal := ct.handleDelete([]payload{{typeID: payloadDelete, data: delBody}})
		if fatal || ct.prevESP != nil || len(delResp) != 1 || binary.BigEndian.Uint32(delResp[0].data[4:8]) != oldInSPI {
			t.Fatalf("withPFS=%v: unexpected handleDelete(prevESP) result: fatal=%v prevNil=%v resp=%+v", withPFS, fatal, ct.prevESP == nil, delResp)
		}
	}
	// Deleting IKE SA must be fatal.
	if _, fatal := ct.handleDelete([]payload{deleteIKEPayload()}); !fatal {
		t.Fatal("expected Delete(IKE) to be fatal")
	}
}

func TestHandleRekeyChildTruncatedPayloadDoesNotPanic(t *testing.T) {
	suite := ikeSuite{encrID: encrAESGCM16, encrKeyLen: 36, aead: true, prfID: prfHMACSHA384, prfLen: 48, icvLen: 16, dhGroup: dhECP256}
	esp := espSuite{encrID: encrAESGCM16, encrKeyLen: 36, aead: true, icvLen: 16}
	ni := bytes.Repeat([]byte{0x01}, 32)
	nr := bytes.Repeat([]byte{0x02}, 32)
	keys := deriveIKEKeysWithSuite(suite, ni, nr, bytes.Repeat([]byte{0x03}, 32), 1, 2)
	mat := deriveESPKeysWithSuite(keys, suite.prfID, esp, nil, ni, nr)
	ct := &clientTransport{
		ikeSuite: suite,
		keys:     keys,
		esp:      newInitiatorESPWithSuite(0x1111, 0x2222, esp, mat),
		assigned: net.IPv4(10, 0, 0, 5),
	}
	// Truncated REKEY_SA notify payloads (4..7 bytes) must not panic.
	for _, length := range []int{4, 5, 6, 7} {
		raw := make([]byte, length)
		raw[0] = protocolESP
		raw[1] = 4
		raw[2] = byte(notifyRekeySA >> 8)
		raw[3] = byte(notifyRekeySA & 0xff)
		resp := ct.handleRekeyChild([]payload{{typeID: payloadNotify, data: raw}})
		kind, _, ok := notifyType(resp[0])
		if !ok || kind != notifyNoAdditionalSAs {
			t.Fatalf("len=%d: expected NO_ADDITIONAL_SAS, got ok=%v kind=%d", length, ok, kind)
		}
	}
}

func TestHandshakeCookieRetryAndECP256First(t *testing.T) {
	pc, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 0})
	if err != nil {
		t.Fatal(err)
	}
	defer pc.Close()
	srvAddr := pc.LocalAddr().(*net.UDPAddr)

	wantCookie := []byte("icedragon-stateless-cookie-42")
	var reqCount int
	var firstSPI, secondSPI uint64
	var sawCookieFirst bool
	var sawFallbackGroups bool
	errCh := make(chan error, 1)

	go func() {
		defer close(errCh)
		buf := make([]byte, 65535)
		for i := 0; i < 3; i++ {
			_ = pc.SetReadDeadline(time.Now().Add(5 * time.Second))
			n, from, rerr := pc.ReadFromUDP(buf)
			if rerr != nil {
				errCh <- rerr
				return
			}
			wire := buf[:n]
			hdr, perr := parseIKEHeader(wire)
			if perr != nil {
				errCh <- perr
				return
			}
			pls, perr := parseMessagePayloads(wire, hdr)
			if perr != nil {
				errCh <- perr
				return
			}
			reqCount++
			switch i {
			case 0:
				firstSPI = hdr.initiatorSPI
				sa, ok := firstPayload(pls, payloadSA)
				if !ok {
					errCh <- errors.New("missing SA payload on first init")
					return
				}
				if _, ok := selectIKESuite(sa.data, dhECP256); !ok {
					errCh <- errors.New("expected ECP-256 proposal on first init")
					return
				}
				if _, ok := selectIKESuite(sa.data, dhMODP3072); ok {
					errCh <- errors.New("expected ECP-256 alone on first init, but MODP-3072 was also proposed")
					return
				}
				cookieResp, _ := marshalMessage(ikeHeader{
					initiatorSPI: hdr.initiatorSPI,
					exchange:     exchangeIKEInit,
					flags:        flagResponse,
				}, []payload{notifyPayload(notifyCookie, wantCookie)})
				_, _ = pc.WriteToUDP(cookieResp, from)
			case 1:
				secondSPI = hdr.initiatorSPI
				if len(pls) > 0 {
					if kind, data, ok := notifyType(pls[0]); ok && kind == notifyCookie && bytes.Equal(data, wantCookie) {
						sawCookieFirst = true
					}
				}
				// Reply with NO_PROPOSAL_CHOSEN and a non-zero responderSPI to verify
				// fallback to the full DH group list runs for non-zero SPIs too.
				rejResp, _ := marshalMessage(ikeHeader{
					initiatorSPI: hdr.initiatorSPI,
					responderSPI: 0x0102030405060708,
					exchange:     exchangeIKEInit,
					flags:        flagResponse,
				}, []payload{notifyPayload(notifyNoProposalChosen, nil)})
				_, _ = pc.WriteToUDP(rejResp, from)
			case 2:
				sa, ok := firstPayload(pls, payloadSA)
				if !ok {
					errCh <- errors.New("missing SA payload on fallback init")
					return
				}
				if _, ok := selectIKESuite(sa.data, dhMODP3072); ok {
					sawFallbackGroups = true
				}
				rejResp, _ := marshalMessage(ikeHeader{
					initiatorSPI: hdr.initiatorSPI,
					responderSPI: 0x0102030405060708,
					exchange:     exchangeIKEInit,
					flags:        flagResponse,
				}, []payload{notifyPayload(notifyNoProposalChosen, nil)})
				_, _ = pc.WriteToUDP(rejResp, from)
			}
		}
	}()

	settings, err := resolveClientSettings(context.Background(), Config{
		Server:                    "127.0.0.1",
		IKEPort:                   srvAddr.Port,
		NATTPort:                  srvAddr.Port,
		LocalID:                   "a",
		RemoteID:                  "b",
		PSK:                       "secret",
		DisableForceEncapsulation: true,
		Timeout:                   5 * time.Second,
	})
	if err != nil {
		t.Fatal(err)
	}
	cliConn, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 0})
	if err != nil {
		t.Fatal(err)
	}
	defer cliConn.Close()
	ct := &clientTransport{
		settings: settings,
		conn:     cliConn,
		localIP:  net.IPv4(127, 0, 0, 1),
		ikeSuite: defaultIKESuite(),
		done:     make(chan error, 1),
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_, _, _, herr := ct.handshake(ctx)
	if rerr := <-errCh; rerr != nil {
		t.Fatalf("mock responder error: %v", rerr)
	}
	if reqCount != 3 {
		t.Fatalf("expected 3 IKE_SA_INIT packets (initial + cookie retry + fallback), got %d", reqCount)
	}
	if firstSPI != secondSPI {
		t.Fatalf("expected cookie retry to keep initiator SPI (%#x != %#x)", firstSPI, secondSPI)
	}
	if !sawCookieFirst {
		t.Fatal("expected COOKIE notify as the FIRST payload on retry per RFC 7296 §2.6")
	}
	if !sawFallbackGroups {
		t.Fatal("expected fallback IKE_SA_INIT with full DH group list after NO_PROPOSAL_CHOSEN with non-zero responderSPI")
	}
	if herr == nil || !strings.Contains(herr.Error(), "cryptographic proposal") {
		t.Fatalf("expected final NO_PROPOSAL_CHOSEN after fallback retry, got: %v", herr)
	}
}
