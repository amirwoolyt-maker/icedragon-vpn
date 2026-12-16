package tgproxy

import (
	"bufio"
	"bytes"
	"context"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha1"
	"crypto/sha256"
	"encoding/base64"
	"encoding/binary"
	"encoding/hex"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

func TestSecretParseGenerateAndLinks(t *testing.T) {
	p, err := ParseSecret(DefaultSecretHex)
	if err != nil {
		t.Fatalf("ParseSecret default failed: %v", err)
	}
	if p.Type != SecretPadded || len(p.Raw) != 16 {
		t.Fatalf("unexpected default parsed secret: %+v", p)
	}

	eeHex, err := GenerateSecret(SecretFakeTLS, "web.telegram.org")
	if err != nil {
		t.Fatalf("GenerateSecret ee failed: %v", err)
	}
	eeParsed, err := ParseSecret(eeHex)
	if err != nil {
		t.Fatalf("ParseSecret ee failed: %v", err)
	}
	if eeParsed.Type != SecretFakeTLS || eeParsed.TLSDomain != "web.telegram.org" || len(eeParsed.Raw) != 16 {
		t.Fatalf("unexpected ee secret: %+v", eeParsed)
	}

	// Base64 URL secret support
	rawEE, _ := hex.DecodeString(eeHex)
	b64 := base64.RawURLEncoding.EncodeToString(rawEE)
	b64Parsed, err := ParseSecret(b64)
	if err != nil || b64Parsed.Hex != eeHex {
		t.Fatalf("base64 secret mismatch: got %+v err=%v", b64Parsed, err)
	}

	if got := BuildTGProxyLink("127.0.0.1", 1443, eeHex); got != "tg://proxy?server=127.0.0.1&port=1443&secret="+eeHex {
		t.Fatalf("expected canonical tg://proxy?server=...&port=...&secret=..., got: %s", got)
	}
	if got := BuildTGProxyLink("0.0.0.0", 1443, eeHex); got != "tg://proxy?server=127.0.0.1&port=1443&secret="+eeHex {
		t.Fatalf("expected 0.0.0.0 normalization in tg://proxy link, got: %s", got)
	}
	if got := BuildTMeProxyLink("127.0.0.1", 1443, eeHex); got != "https://t.me/proxy?server=127.0.0.1&port=1443&secret="+eeHex {
		t.Fatalf("unexpected t.me/proxy link: %s", got)
	}
	if got := BuildTGSocksLink("127.0.0.1", 10808, "", ""); got != "tg://socks?server=127.0.0.1&port=10808" {
		t.Fatalf("unexpected tg://socks link: %s", got)
	}
	if !IsPlaceholderSecret("") || !IsPlaceholderSecret(DefaultSecretHex) {
		t.Fatal("expected empty and DefaultSecretHex to be treated as placeholder secrets")
	}
	realSec, replaced, err := EnsureRealSecret(DefaultSecretHex)
	if err != nil || !replaced || IsPlaceholderSecret(realSec) {
		t.Fatalf("EnsureRealSecret failed to replace placeholder: sec=%q replaced=%v err=%v", realSec, replaced, err)
	}
	sameSec, replaced2, err := EnsureRealSecret(realSec)
	if err != nil || replaced2 || sameSec != realSec {
		t.Fatalf("EnsureRealSecret should keep valid real secret unchanged: got=%q replaced=%v err=%v", sameSec, replaced2, err)
	}
}

func TestFakeTLSHMACAndRecordFraming(t *testing.T) {
	if !IsTLSHandshake([]byte{0x16, 0x03, 0x01, 0x01, 0x00}) {
		t.Fatal("expected TLS ClientHello detection")
	}
	if IsTLSHandshake([]byte{0xef, 0xef, 0xef, 0xef, 0x00}) {
		t.Fatal("unexpected TLS detection on MTProto bytes")
	}

	var secret16 [16]byte
	var clientRandom [32]byte
	var sessionID [32]byte
	_, _ = rand.Read(secret16[:])
	_, _ = rand.Read(clientRandom[:])
	_, _ = rand.Read(sessionID[:])

	flight, err := BuildFakeTLSServerHello(secret16[:], clientRandom, sessionID)
	if err != nil {
		t.Fatalf("BuildFakeTLSServerHello failed: %v", err)
	}
	if len(flight) != 191 {
		t.Fatalf("expected 191-byte ServerHello flight, got %d", len(flight))
	}
	if !bytes.Equal(flight[44:76], sessionID[:]) {
		t.Fatal("session ID was not echoed in ServerHello")
	}

	// Verify MTProxy FakeTLS ServerRandom HMAC calculation
	gotRandom := append([]byte(nil), flight[11:43]...)
	zeroed := append([]byte(nil), flight...)
	for i := 11; i < 43; i++ {
		zeroed[i] = 0
	}
	mac := hmac.New(sha256.New, secret16[:])
	mac.Write(clientRandom[:])
	mac.Write(zeroed)
	if !bytes.Equal(gotRandom, mac.Sum(nil)) {
		t.Fatal("ServerRandom HMAC-SHA256 mismatch")
	}

	// Test chunked TLS ApplicationData > MaxTLSRecordPayload
	bigPayload := bytes.Repeat([]byte{0x5A}, MaxTLSRecordPayload+500)
	var wire bytes.Buffer
	if err := WriteTLSAppData(&wire, bigPayload); err != nil {
		t.Fatalf("WriteTLSAppData failed: %v", err)
	}
	var got []byte
	for len(got) < len(bigPayload) {
		part, err := ReadTLSAppData(&wire)
		if err != nil {
			t.Fatalf("ReadTLSAppData failed: %v", err)
		}
		got = append(got, part...)
	}
	if !bytes.Equal(got, bigPayload) {
		t.Fatal("reconstructed ApplicationData payload mismatch")
	}
}

func TestMsgSplitterIntermediateAndAbridged(t *testing.T) {
	key := make([]byte, 32)
	iv := make([]byte, 16)
	_, _ = rand.Read(key)
	_, _ = rand.Read(iv)

	cltEnc, _ := NewTrackedStream(key, iv)
	cltDec, _ := NewTrackedStream(key, iv)
	tgEnc, _ := NewTrackedStream(key, iv)
	tgDec, _ := NewTrackedStream(key, iv)

	// Intermediate packet: 4-byte LE length (8 bytes payload) + 8 bytes payload
	p1 := make([]byte, 12)
	binary.LittleEndian.PutUint32(p1[:4], 8)
	copy(p1[4:], []byte("HELLO-TG"))
	p2 := make([]byte, 12)
	binary.LittleEndian.PutUint32(p2[:4], 8)
	copy(p2[4:], []byte("WORLD-DC"))

	joined := append(append([]byte(nil), p1...), p2...)
	cltCipher := make([]byte, len(joined))
	cltEnc.XORKeyStream(cltCipher, joined)

	splitter := NewMsgSplitter(ProtoIntermediate)
	// Feed in awkward chunks splitting packet boundary
	frames1 := splitter.Process(cltCipher[:6], cltDec, tgEnc)
	if len(frames1) != 0 {
		t.Fatalf("expected 0 complete frames after partial chunk, got %d", len(frames1))
	}
	frames2 := splitter.Process(cltCipher[6:], cltDec, tgEnc)
	if len(frames2) != 2 {
		t.Fatalf("expected 2 discrete frames, got %d", len(frames2))
	}
	tgDec.XORKeyStream(frames2[0], frames2[0])
	tgDec.XORKeyStream(frames2[1], frames2[1])
	if !bytes.Equal(frames2[0], p1) || !bytes.Equal(frames2[1], p2) {
		t.Fatalf("split frame payload mismatch")
	}
}

func TestCheckPortAvailable(t *testing.T) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("listen failed: %v", err)
	}
	defer ln.Close()

	addr := ln.Addr().(*net.TCPAddr)
	c := CheckPortAvailable("TestPort", "127.0.0.1", addr.Port)
	if !c.Occupied {
		t.Fatalf("expected port %d to be reported occupied", addr.Port)
	}
}

// mockTGWSServer runs an RFC 6455 WebSocket server supporting:
// - /apiws?dc=... (MTProto obfuscated2 echo after stripping 64B relayInit)
// - /apiws?dst=...&port=... (Cloudflare Worker style raw SOCKS5 TCP relay to local target)
func newMockGatewayServer(t *testing.T, expectedToken string) *httptest.Server {
	t.Helper()
	return httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if expectedToken != "" && r.Header.Get("X-Mirrly-Token") != expectedToken {
			http.Error(w, "unauthorized", http.StatusUnauthorized)
			return
		}
		if strings.ToLower(r.Header.Get("Upgrade")) != "websocket" {
			http.Error(w, "upgrade required", http.StatusBadRequest)
			return
		}
		hj, ok := w.(http.Hijacker)
		if !ok {
			http.Error(w, "hijack unsupported", http.StatusInternalServerError)
			return
		}
		conn, br, err := hj.Hijack()
		if err != nil {
			return
		}
		defer conn.Close()

		secKey := r.Header.Get("Sec-WebSocket-Key")
		h := sha1.New()
		h.Write([]byte(secKey))
		h.Write([]byte(wsGUID))
		accept := base64.StdEncoding.EncodeToString(h.Sum(nil))

		var resp strings.Builder
		resp.WriteString("HTTP/1.1 101 Switching Protocols\r\n")
		resp.WriteString("Upgrade: websocket\r\n")
		resp.WriteString("Connection: Upgrade\r\n")
		resp.WriteString("Sec-WebSocket-Accept: " + accept + "\r\n")
		if proto := r.Header.Get("Sec-WebSocket-Protocol"); proto != "" {
			resp.WriteString("Sec-WebSocket-Protocol: binary\r\n")
		}
		resp.WriteString("\r\n")
		_, _ = io.WriteString(conn, resp.String())

		dst := r.URL.Query().Get("dst")
		port := r.URL.Query().Get("port")
		if dst != "" && port != "" {
			serveWorkerRelayWS(conn, br.Reader, net.JoinHostPort(dst, port))
			return
		}
		serveMTProtoMockWS(conn, br.Reader)
	}))
}

func readServerWSFrame(r io.Reader) (byte, []byte, error) {
	var hdr [2]byte
	if _, err := io.ReadFull(r, hdr[:]); err != nil {
		return 0, nil, err
	}
	op := hdr[0] & 0x0F
	masked := (hdr[1] & 0x80) != 0
	plen := int(hdr[1] & 0x7F)
	switch plen {
	case 126:
		var ext [2]byte
		_, _ = io.ReadFull(r, ext[:])
		plen = int(binary.BigEndian.Uint16(ext[:]))
	case 127:
		var ext [8]byte
		_, _ = io.ReadFull(r, ext[:])
		plen = int(binary.BigEndian.Uint64(ext[:]))
	}
	var mask [4]byte
	if masked {
		_, _ = io.ReadFull(r, mask[:])
	}
	payload := make([]byte, plen)
	if plen > 0 {
		if _, err := io.ReadFull(r, payload); err != nil {
			return 0, nil, err
		}
	}
	if masked {
		for i := range payload {
			payload[i] ^= mask[i&3]
		}
	}
	return op, payload, nil
}

func writeServerWSFrame(w io.Writer, op byte, data []byte) error {
	var hdr [4]byte
	hdr[0] = 0x80 | op
	n := len(data)
	hlen := 2
	if n <= 125 {
		hdr[1] = byte(n)
	} else {
		hdr[1] = 126
		binary.BigEndian.PutUint16(hdr[2:4], uint16(n))
		hlen = 4
	}
	if _, err := w.Write(hdr[:hlen]); err != nil {
		return err
	}
	if n > 0 {
		_, err := w.Write(data)
		return err
	}
	return nil
}

func serveMTProtoMockWS(conn net.Conn, br *bufio.Reader) {
	op, initFrame, err := readServerWSFrame(br)
	if err != nil || op != 0x2 || len(initFrame) != 64 {
		return
	}
	var init64 [64]byte
	copy(init64[:], initFrame)
	tgDec, tgEnc, _, _, _, err := ParseClientHandshake(init64, nil)
	if err != nil {
		return
	}
	for {
		op, frame, err := readServerWSFrame(br)
		if err != nil || op == 0x8 {
			return
		}
		if op == 0x9 {
			_ = writeServerWSFrame(conn, 0xA, frame)
			continue
		}
		plain := make([]byte, len(frame))
		tgDec.XORKeyStream(plain, frame)

		respEnc := make([]byte, len(plain))
		tgEnc.XORKeyStream(respEnc, plain)
		if err := writeServerWSFrame(conn, 0x2, respEnc); err != nil {
			return
		}
	}
}

func serveWorkerRelayWS(wsConn net.Conn, br *bufio.Reader, target string) {
	remote, err := net.DialTimeout("tcp", target, 2*time.Second)
	if err != nil {
		return
	}
	defer remote.Close()
	go func() {
		buf := make([]byte, 8192)
		for {
			n, err := remote.Read(buf)
			if n > 0 {
				if err := writeServerWSFrame(wsConn, 0x2, buf[:n]); err != nil {
					return
				}
			}
			if err != nil {
				return
			}
		}
	}()
	for {
		op, payload, err := readServerWSFrame(br)
		if err != nil || op == 0x8 {
			return
		}
		if len(payload) > 0 {
			_, _ = remote.Write(payload)
		}
	}
}

func buildClientObfs2Handshake(secret []byte, rawDC int16, proto uint32) (
	init64 [64]byte,
	cltEnc *TrackedStream,
	cltDec *TrackedStream,
) {
	_, _ = rand.Read(init64[:])
	cltEncHash := sha256.New()
	cltEncHash.Write(init64[8:40])
	cltEncHash.Write(secret)
	cltEnc, _ = NewTrackedStream(cltEncHash.Sum(nil), init64[40:56])

	var decKeyIV [48]byte
	for i := 0; i < 48; i++ {
		decKeyIV[i] = init64[8+47-i]
	}
	cltDecHash := sha256.New()
	cltDecHash.Write(decKeyIV[:32])
	cltDecHash.Write(secret)
	cltDec, _ = NewTrackedStream(cltDecHash.Sum(nil), decKeyIV[32:])

	var tail [8]byte
	binary.LittleEndian.PutUint32(tail[0:4], proto)
	binary.LittleEndian.PutUint16(tail[4:6], uint16(rawDC))
	var full [64]byte
	cltEnc.XORKeyStream(full[:], init64[:])
	for i := 0; i < 8; i++ {
		ks := full[56+i] ^ init64[56+i]
		init64[56+i] = tail[i] ^ ks
	}
	return init64, cltEnc, cltDec
}

func TestEndToEndFakeTLSAndSocksWorker(t *testing.T) {
	mockGW := newMockGatewayServer(t, "")
	defer mockGW.Close()
	wsBase := "ws://" + strings.TrimPrefix(mockGW.URL, "http://")

	eeSecret, err := GenerateSecret(SecretFakeTLS, "google.com")
	if err != nil {
		t.Fatalf("GenerateSecret failed: %v", err)
	}
	parsedEE, _ := ParseSecret(eeSecret)

	// Echo TCP target for Cloudflare Worker SOCKS5 test
	echoLn, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("echo listen failed: %v", err)
	}
	defer echoLn.Close()
	go func() {
		for {
			c, err := echoLn.Accept()
			if err != nil {
				return
			}
			go func(conn net.Conn) {
				defer conn.Close()
				_, _ = io.Copy(conn, conn)
			}(c)
		}
	}()

	srv, err := Start(context.Background(), Config{
		ListenAddr:      "127.0.0.1:0",
		SocksListenAddr: "127.0.0.1:0",
		Secret:          eeSecret,
		MediaRescue:     true,
		WarmupOnStart:   true,
		TestWSBaseURL:   wsBase,
	})
	if err != nil {
		t.Fatalf("Start tgproxy server failed: %v", err)
	}
	defer srv.Stop()

	// Allow pre-warm pool to populate before client connect.
	time.Sleep(150 * time.Millisecond)

	// 1. Test FakeTLS MTProto connection (media DC -2)
	c, err := net.DialTimeout("tcp", srv.MTProtoAddr(), 3*time.Second)
	if err != nil {
		t.Fatalf("dial mtproto failed: %v", err)
	}
	defer c.Close()

	// Build FakeTLS ClientHello record with ClientRandom + 32B SessionID
	var clientRandom, sessionID [32]byte
	_, _ = rand.Read(clientRandom[:])
	_, _ = rand.Read(sessionID[:])
	body := make([]byte, 0, 80)
	body = append(body, 0x01, 0x00, 0x00, 0x4b, 0x03, 0x03)
	body = append(body, clientRandom[:]...)
	body = append(body, 32)
	body = append(body, sessionID[:]...)
	body = append(body, 0x00, 0x02, 0x13, 0x01, 0x01, 0x00, 0x00, 0x00)
	var chRec [5]byte
	chRec[0], chRec[1], chRec[2] = 0x16, 0x03, 0x01
	binary.BigEndian.PutUint16(chRec[3:5], uint16(len(body)))
	_, _ = c.Write(chRec[:])
	_, _ = c.Write(body)

	var srvFlight [191]byte
	if _, err := io.ReadFull(c, srvFlight[:]); err != nil {
		t.Fatalf("read ServerHello flight failed: %v", err)
	}
	if !bytes.Equal(srvFlight[44:76], sessionID[:]) {
		t.Fatal("FakeTLS ServerHello did not echo sessionID")
	}

	init64, cltEnc, cltDec := buildClientObfs2Handshake(parsedEE.Raw, -2, ProtoIntermediate)
	if err := WriteTLSAppData(c, init64[:]); err != nil {
		t.Fatalf("write init64 failed: %v", err)
	}

	// Send one Intermediate MTProto frame (8 bytes payload)
	pkt := make([]byte, 12)
	binary.LittleEndian.PutUint32(pkt[:4], 8)
	copy(pkt[4:], []byte("MEDIA-OK"))
	encPkt := make([]byte, len(pkt))
	cltEnc.XORKeyStream(encPkt, pkt)
	if err := WriteTLSAppData(c, encPkt); err != nil {
		t.Fatalf("write mtproto frame failed: %v", err)
	}

	respRecord, err := ReadTLSAppData(c)
	if err != nil {
		t.Fatalf("read echoed FakeTLS app data failed: %v", err)
	}
	cltDec.XORKeyStream(respRecord, respRecord)
	if !bytes.Equal(respRecord, pkt) {
		t.Fatalf("MTProto FakeTLS roundtrip mismatch: got %x want %x", respRecord, pkt)
	}

	// 2. Test SOCKS5 relay over Cloudflare Worker WebSocket
	sc, err := net.DialTimeout("tcp", srv.SocksAddr(), 3*time.Second)
	if err != nil {
		t.Fatalf("dial socks5 failed: %v", err)
	}
	defer sc.Close()
	_, _ = sc.Write([]byte{0x05, 0x01, 0x00})
	var authRep [2]byte
	if _, err := io.ReadFull(sc, authRep[:]); err != nil || authRep[1] != 0x00 {
		t.Fatalf("socks5 greeting failed: %v %x", err, authRep)
	}
	echoAddr := echoLn.Addr().(*net.TCPAddr)
	req := []byte{0x05, 0x01, 0x00, 0x01, 127, 0, 0, 1, byte(echoAddr.Port >> 8), byte(echoAddr.Port & 0xff)}
	_, _ = sc.Write(req)
	var rep [10]byte
	if _, err := io.ReadFull(sc, rep[:]); err != nil || rep[1] != 0x00 {
		t.Fatalf("socks5 CONNECT failed: %v %x", err, rep)
	}
	msg := []byte("CF_WORKER_RELAY_WORKS")
	_, _ = sc.Write(msg)
	gotEcho := make([]byte, len(msg))
	if _, err := io.ReadFull(sc, gotEcho); err != nil || !bytes.Equal(gotEcho, msg) {
		t.Fatalf("socks5 worker relay echo mismatch: got=%q err=%v", gotEcho, err)
	}

	stats := srv.Stats()
	if !stats.Running || !stats.FakeTLSActive || !stats.MediaRescue || stats.TotalConns < 2 || stats.BytesUp == 0 || stats.BytesDown == 0 {
		t.Fatalf("unexpected server stats: %+v", stats)
	}
	if stats.PoolHits == 0 {
		t.Fatalf("expected at least 1 warm pool hit after WarmupOnStart, got stats=%+v", stats)
	}
}

func TestDDPaddedModeAndHTTPReject(t *testing.T) {
	mockGW := newMockGatewayServer(t, "")
	defer mockGW.Close()
	wsBase := "ws://" + strings.TrimPrefix(mockGW.URL, "http://")

	// Start must automatically replace legacy all-zero DefaultSecretHex with a real secret.
	srv, err := Start(context.Background(), Config{
		ListenAddr:    "127.0.0.1:0",
		Secret:        DefaultSecretHex,
		MediaRescue:   true,
		TestWSBaseURL: wsBase,
	})
	if err != nil {
		t.Fatalf("Start dd tgproxy failed: %v", err)
	}
	defer srv.Stop()

	liveSec := srv.CurrentSecret()
	if IsPlaceholderSecret(liveSec.Hex) || liveSec.Type != SecretPadded {
		t.Fatalf("Start should replace DefaultSecretHex with a real dd secret, got %+v", liveSec)
	}
	if strings.Contains(srv.Stats().MTProtoLink, DefaultSecretHex) {
		t.Fatalf("Stats().MTProtoLink must never emit placeholder secret: %s", srv.Stats().MTProtoLink)
	}

	// Verify Media Rescue puts -1 shard first and per-DC Anycast/Direct IPs are accurate.
	domains := DefaultDCDomains(2, true)
	if len(domains) < 2 || domains[0] != "kws2-1.web.telegram.org" {
		t.Fatalf("expected Media Rescue to prioritize -1 domain, got %v", domains)
	}
	if DefaultDCTargetIP(1, false) != "149.154.174.100" ||
		DefaultDCTargetIP(2, false) != "149.154.167.99" ||
		DefaultDCTargetIP(5, false) != "149.154.170.100" {
		t.Fatalf("unexpected DefaultDCTargetIP mapping: dc1=%s dc2=%s dc5=%s",
			DefaultDCTargetIP(1, false), DefaultDCTargetIP(2, false), DefaultDCTargetIP(5, false))
	}
	if DefaultDirectDCIP(2, false) != "149.154.167.51" || DefaultDirectDCIP(4, false) != "149.154.167.91" {
		t.Fatalf("unexpected DefaultDirectDCIP mapping")
	}

	// Plain dd obfuscated2 roundtrip (Abridged packet: 8B len=2 => header 0x02 + 8 bytes)
	c, err := net.DialTimeout("tcp", srv.MTProtoAddr(), 3*time.Second)
	if err != nil {
		t.Fatalf("dial failed: %v", err)
	}
	init64, cltEnc, cltDec := buildClientObfs2Handshake(liveSec.Raw, 2, ProtoAbridged)
	_, _ = c.Write(init64[:])

	pkt := append([]byte{0x02}, []byte("PINGPING")...)
	enc := make([]byte, len(pkt))
	cltEnc.XORKeyStream(enc, pkt)
	_, _ = c.Write(enc)

	got := make([]byte, len(pkt))
	if _, err := io.ReadFull(c, got); err != nil {
		_ = c.Close()
		t.Fatalf("read echoed dd packet failed: %v", err)
	}
	_ = c.Close()
	cltDec.XORKeyStream(got, got)
	if !bytes.Equal(got, pkt) {
		t.Fatalf("dd obfuscated2 roundtrip mismatch: got %x want %x", got, pkt)
	}

	// Verify live atomic secret rotation (SetSecret) takes effect immediately without restart.
	rotatedHex, err := GenerateSecret(SecretPadded, "")
	if err != nil {
		t.Fatalf("GenerateSecret: %v", err)
	}
	rotatedParsed, err := ParseSecret(rotatedHex)
	if err != nil {
		t.Fatalf("ParseSecret: %v", err)
	}
	srv.SetSecret(rotatedParsed)
	if !strings.Contains(srv.Stats().MTProtoLink, rotatedHex) {
		t.Fatalf("expected MTProtoLink to reflect rotated secret immediately, got %s", srv.Stats().MTProtoLink)
	}

	c2, err := net.DialTimeout("tcp", srv.MTProtoAddr(), 3*time.Second)
	if err != nil {
		t.Fatalf("dial after SetSecret failed: %v", err)
	}
	init64b, cltEnc2, cltDec2 := buildClientObfs2Handshake(rotatedParsed.Raw, 2, ProtoAbridged)
	_, _ = c2.Write(init64b[:])
	enc2 := make([]byte, len(pkt))
	cltEnc2.XORKeyStream(enc2, pkt)
	_, _ = c2.Write(enc2)
	got2 := make([]byte, len(pkt))
	if _, err := io.ReadFull(c2, got2); err != nil {
		_ = c2.Close()
		t.Fatalf("read echoed packet after SetSecret failed: %v", err)
	}
	_ = c2.Close()
	cltDec2.XORKeyStream(got2, got2)
	if !bytes.Equal(got2, pkt) {
		t.Fatalf("post-rotation roundtrip mismatch: got %x want %x", got2, pkt)
	}
}

func TestMTProtoUsesConfiguredCFWorkerURL(t *testing.T) {
	var seenDst, seenPort, seenToken string
	workerSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		seenDst = r.URL.Query().Get("dst")
		seenPort = r.URL.Query().Get("port")
		seenToken = r.Header.Get("X-Mirrly-Token")
		hj, ok := w.(http.Hijacker)
		if !ok {
			http.Error(w, "no hijack", http.StatusInternalServerError)
			return
		}
		conn, br, err := hj.Hijack()
		if err != nil {
			return
		}
		defer conn.Close()

		secKey := r.Header.Get("Sec-WebSocket-Key")
		h := sha1.New()
		h.Write([]byte(secKey))
		h.Write([]byte(wsGUID))
		accept := base64.StdEncoding.EncodeToString(h.Sum(nil))
		_, _ = io.WriteString(conn,
			"HTTP/1.1 101 Switching Protocols\r\n"+
				"Upgrade: websocket\r\n"+
				"Connection: Upgrade\r\n"+
				"Sec-WebSocket-Accept: "+accept+"\r\n\r\n")
		serveMTProtoMockWS(conn, br.Reader)
	}))
	defer workerSrv.Close()

	ddHex, err := GenerateSecret(SecretPadded, "")
	if err != nil {
		t.Fatalf("GenerateSecret: %v", err)
	}
	parsedDD, _ := ParseSecret(ddHex)

	srv, err := Start(context.Background(), Config{
		ListenAddr:    "127.0.0.1:0",
		Secret:        ddHex,
		CFWorkerURL:   workerSrv.URL,
		CFWorkerToken: "persian-tok",
	})
	if err != nil {
		t.Fatalf("Start worker-backed tgproxy failed: %v", err)
	}
	defer srv.Stop()

	c, err := net.DialTimeout("tcp", srv.MTProtoAddr(), 3*time.Second)
	if err != nil {
		t.Fatalf("dial failed: %v", err)
	}
	init64, cltEnc, cltDec := buildClientObfs2Handshake(parsedDD.Raw, 2, ProtoAbridged)
	_, _ = c.Write(init64[:])
	pkt := append([]byte{0x02}, []byte("WORKERTG")...)
	enc := make([]byte, len(pkt))
	cltEnc.XORKeyStream(enc, pkt)
	_, _ = c.Write(enc)

	got := make([]byte, len(pkt))
	if _, err := io.ReadFull(c, got); err != nil {
		_ = c.Close()
		t.Fatalf("read echoed worker MTProto packet failed: %v", err)
	}
	_ = c.Close()
	cltDec.XORKeyStream(got, got)
	if !bytes.Equal(got, pkt) {
		t.Fatalf("worker MTProto roundtrip mismatch: got %x want %x", got, pkt)
	}
	if seenDst != "149.154.167.51" || seenPort != "443" || seenToken != "persian-tok" {
		t.Fatalf("unexpected worker dial params: dst=%q port=%q token=%q", seenDst, seenPort, seenToken)
	}
}

func TestMultiSecretKeyringMediaDCAndFlowsealMapping(t *testing.T) {
	if dc, media, ok := FindDCByTarget("149.154.167.52"); !ok || dc != 2 || !media {
		t.Fatalf("expected DC2 media for 149.154.167.52, got dc=%d media=%v ok=%v", dc, media, ok)
	}
	if dc, media, ok := FindDCByTarget("2001:67c:4e8:f004::a"); !ok || dc != 4 || media {
		t.Fatalf("expected DC4 text for IPv6, got dc=%d media=%v ok=%v", dc, media, ok)
	}
	if dc, media, ok := FindDCByTarget("64:ff9b::959a:a733"); !ok || dc != 2 || media {
		t.Fatalf("expected NAT64 DC2 unwrap, got dc=%d media=%v ok=%v", dc, media, ok)
	}

	PromoteFlowsealHost("kws2.lovetrue.co.uk")
	fs := DefaultFlowsealDomains(2)
	if len(fs) == 0 || fs[0] != "kws2.lovetrue.co.uk" {
		t.Fatalf("expected promoted flowseal domain first, got %v", fs)
	}

	var gotRelayDC int16
	wsSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hj, ok := w.(http.Hijacker)
		if !ok {
			return
		}
		conn, brw, err := hj.Hijack()
		if err != nil {
			return
		}
		defer conn.Close()
		accept := computeWSAccept(r.Header.Get("Sec-WebSocket-Key"))
		_, _ = brw.WriteString("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " + accept + "\r\n\r\n")
		_ = brw.Flush()
		ws := &WSConn{conn: conn, br: brw.Reader}

		initBytes, err := ws.ReadBinary(3 * time.Second)
		if err != nil || len(initBytes) != 64 {
			return
		}
		var init64 [64]byte
		copy(init64[:], initBytes)
		dec, _ := NewTrackedStream(init64[8:40], init64[40:56])
		var plain [64]byte
		dec.XORKeyStream(plain[:], init64[:])
		gotRelayDC = int16(binary.LittleEndian.Uint16(plain[60:62]))

		var encKeyIV [48]byte
		for i := 0; i < 48; i++ {
			encKeyIV[i] = init64[8+47-i]
		}
		enc, _ := NewTrackedStream(encKeyIV[:32], encKeyIV[32:])

		frame, err := ws.ReadBinary(3 * time.Second)
		if err != nil {
			return
		}
		dec.XORKeyStream(frame, frame)
		enc.XORKeyStream(frame, frame)
		_ = ws.SendBinary(frame)
	}))
	defer wsSrv.Close()

	sec1, _ := GenerateSecret(SecretPadded, "")
	sec2, _ := GenerateSecret(SecretPadded, "")
	p1, _ := ParseSecret(sec1)
	p2, _ := ParseSecret(sec2)

	srv, err := Start(context.Background(), Config{
		ListenAddr:    "127.0.0.1:0",
		Secret:        sec2,
		ExtraSecrets:  []string{sec1},
		TestWSBaseURL: strings.Replace(wsSrv.URL, "http://", "ws://", 1),
	})
	if err != nil {
		t.Fatalf("Start failed: %v", err)
	}
	defer srv.Stop()

	// Connect using older extra secret sec1 with negative media DC -2!
	c, err := net.DialTimeout("tcp", srv.MTProtoAddr(), 3*time.Second)
	if err != nil {
		t.Fatalf("dial failed: %v", err)
	}
	init64, cltEnc, cltDec := buildClientObfs2Handshake(p1.Raw, -2, ProtoAbridged)
	_, _ = c.Write(init64[:])
	pkt := append([]byte{0x02}, []byte("MEDIADC2")...)
	enc := make([]byte, len(pkt))
	cltEnc.XORKeyStream(enc, pkt)
	_, _ = c.Write(enc)
	got := make([]byte, len(pkt))
	if _, err := io.ReadFull(c, got); err != nil {
		_ = c.Close()
		t.Fatalf("read echoed packet failed: %v", err)
	}
	_ = c.Close()
	cltDec.XORKeyStream(got, got)
	if !bytes.Equal(got, pkt) {
		t.Fatalf("mismatch got %x want %x", got, pkt)
	}
	if gotRelayDC != -2 {
		t.Fatalf("expected negative media DC -2 forwarded to upstream gateway, got %d", gotRelayDC)
	}
	if len(srv.AllSecrets()) != 2 || srv.CurrentSecret().Hex != p2.Hex {
		t.Fatalf("unexpected keyring state: %+v", srv.AllSecrets())
	}
}

func TestStaleGatewayRetryAndClearLastError(t *testing.T) {
	var dialCount atomic.Int32
	mockGW := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		n := dialCount.Add(1)
		if strings.ToLower(r.Header.Get("Upgrade")) != "websocket" {
			http.Error(w, "upgrade required", http.StatusBadRequest)
			return
		}
		hj, _ := w.(http.Hijacker)
		conn, br, _ := hj.Hijack()
		defer conn.Close()

		secKey := r.Header.Get("Sec-WebSocket-Key")
		h := sha1.New()
		h.Write([]byte(secKey))
		h.Write([]byte(wsGUID))
		accept := base64.StdEncoding.EncodeToString(h.Sum(nil))
		_, _ = io.WriteString(conn, "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: "+accept+"\r\nSec-WebSocket-Protocol: binary\r\n\r\n")

		// First upstream gateway connection aborts right after reading relayInit
		// (simulating a stale/aborted Cloudflare edge connection like 188.114.96.7).
		if n == 1 {
			_, _, _ = readServerWSFrame(br.Reader)
			return
		}
		serveMTProtoMockWS(conn, br.Reader)
	}))
	defer mockGW.Close()

	sec, _ := GenerateSecret(SecretPadded, "")
	parsed, _ := ParseSecret(sec)
	srv, err := Start(context.Background(), Config{
		ListenAddr:    "127.0.0.1:0",
		Secret:        sec,
		PoolSize:      0,
		WarmupOnStart: false,
		TestWSBaseURL: strings.Replace(mockGW.URL, "http://", "ws://", 1),
	})
	if err != nil {
		t.Fatalf("Start failed: %v", err)
	}
	defer srv.Stop()

	// Seed a stale previous error and verify healthy session clears it cleanly.
	srv.setLastError(errors.New("stale transient wsasend error"))

	c, err := net.DialTimeout("tcp", srv.MTProtoAddr(), 3*time.Second)
	if err != nil {
		t.Fatalf("dial failed: %v", err)
	}
	init64, cltEnc, cltDec := buildClientObfs2Handshake(parsed.Raw, 2, ProtoIntermediate)
	_, _ = c.Write(init64[:])

	pkt := make([]byte, 12)
	binary.LittleEndian.PutUint32(pkt[:4], 8)
	copy(pkt[4:], []byte("RETRY-OK"))
	enc := make([]byte, len(pkt))
	cltEnc.XORKeyStream(enc, pkt)
	_, _ = c.Write(enc)

	got := make([]byte, len(pkt))
	if _, err := io.ReadFull(c, got); err != nil {
		_ = c.Close()
		t.Fatalf("expected transparent retry after aborted gateway WS, got: %v", err)
	}
	_ = c.Close()
	cltDec.XORKeyStream(got, got)
	if !bytes.Equal(got, pkt) {
		t.Fatalf("retry payload mismatch got %x want %x", got, pkt)
	}
	if dialCount.Load() < 2 {
		t.Fatalf("expected at least 2 upstream dials after retry, got %d", dialCount.Load())
	}
	if le := srv.Stats().LastError; le != "" {
		t.Fatalf("expected LastError cleared after healthy delivery, got %q", le)
	}
}

func TestFakeTLSClientHelloHMACDisambiguation(t *testing.T) {
	sec1, _ := GenerateSecret(SecretFakeTLS, "cloudflare.com")
	sec2, _ := GenerateSecret(SecretFakeTLS, "cloudflare.com")
	p1, _ := ParseSecret(sec1)
	p2, _ := ParseSecret(sec2)

	// Build a TLS 1.3 ClientHello carrying an HMAC digest created with secret p2.
	body := make([]byte, 0, 80)
	body = append(body, 0x01, 0x00, 0x00, 0x4b, 0x03, 0x03)
	zeroRandom := make([]byte, 32)
	body = append(body, zeroRandom...)
	var sessionID [32]byte
	_, _ = rand.Read(sessionID[:])
	body = append(body, 32)
	body = append(body, sessionID[:]...)
	body = append(body, 0x00, 0x02, 0x13, 0x01, 0x01, 0x00, 0x00, 0x00)

	var chRec [5]byte
	chRec[0], chRec[1], chRec[2] = 0x16, 0x03, 0x01
	binary.BigEndian.PutUint16(chRec[3:5], uint16(len(body)))

	mac := hmac.New(sha256.New, p2.Raw)
	mac.Write(chRec[:])
	mac.Write(body)
	sum := mac.Sum(nil)
	copy(body[6:38], sum[:32])
	// XOR low 4 bytes with timestamp as real Telegram clients do.
	body[34] ^= 0x11
	body[35] ^= 0x22
	body[36] ^= 0x33
	body[37] ^= 0x44

	if MatchesFakeTLSClientHello(chRec[:], body, p1.Raw) {
		t.Fatal("expected p1 NOT to match p2's ClientHello HMAC")
	}
	if !MatchesFakeTLSClientHello(chRec[:], body, p2.Raw) {
		t.Fatal("expected p2 to match its own ClientHello HMAC")
	}
}
