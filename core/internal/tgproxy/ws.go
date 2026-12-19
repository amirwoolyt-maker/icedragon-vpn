package tgproxy

import (
	"bufio"
	"context"
	"crypto/rand"
	"crypto/sha1"
	"crypto/tls"
	"encoding/base64"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/textproto"
	"net/url"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/egress"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/hellosplit"
)

const wsGUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

// WSHandshakeError records an HTTP upgrade failure (e.g. 429 rate-limit or ISP redirect).
type WSHandshakeError struct {
	StatusCode int
	StatusLine string
}

func (e *WSHandshakeError) Error() string {
	return fmt.Sprintf("ws handshake failed: HTTP %d (%s)", e.StatusCode, e.StatusLine)
}

// IsCooldownError reports whether an error should trigger domain/IP cooldown
// (e.g. HTTP 429/403/503 or abrupt TCP reset / wsasend abort).
func IsCooldownError(err error) bool {
	if err == nil {
		return false
	}
	var he *WSHandshakeError
	if errors.As(err, &he) {
		return he.StatusCode == 429 || he.StatusCode == 403 || he.StatusCode == 503
	}
	return IsDeadNetworkError(err)
}

// IsDeadNetworkError reports whether err indicates an aborted or reset socket
// that should trigger temporary endpoint avoidance and seamless retry.
func IsDeadNetworkError(err error) bool {
	if err == nil {
		return false
	}
	if errors.Is(err, io.EOF) || errors.Is(err, io.ErrUnexpectedEOF) || errors.Is(err, net.ErrClosed) {
		return true
	}
	msg := strings.ToLower(err.Error())
	return strings.Contains(msg, "wsasend") ||
		strings.Contains(msg, "wsarecv") ||
		strings.Contains(msg, "connection was aborted") ||
		strings.Contains(msg, "connection reset") ||
		strings.Contains(msg, "broken pipe") ||
		strings.Contains(msg, "forcibly closed") ||
		strings.Contains(msg, "eof")
}

// WSDialOptions configures an outbound RFC 6455 WebSocket dial.
type WSDialOptions struct {
	RawURL        string
	ConnectAddr   string // Optional IP:port override while keeping Host/SNI from RawURL
	Subprotocols  []string
	Headers       map[string]string
	UseTLSSplit   bool
	TLSSplitMode  string
	Timeout       time.Duration
	InsecureTLS   bool // Tests using self-signed httptest servers only
	BaseDial      func(ctx context.Context, network, addr string) (net.Conn, error)
}

// WSConn is a lightweight RFC 6455 binary WebSocket connection over net.Conn.
type WSConn struct {
	conn       net.Conn
	br         *bufio.Reader
	remoteAddr string
	writeMu    sync.Mutex
	closed     atomic.Bool
}

// RemoteIP returns the remote IP address of the connected WebSocket endpoint, if available.
func (w *WSConn) RemoteIP() string {
	if w == nil || w.remoteAddr == "" {
		return ""
	}
	host, _, err := net.SplitHostPort(w.remoteAddr)
	if err != nil {
		return w.remoteAddr
	}
	return host
}

// DialWS opens a WebSocket connection using TLS (or plain ws:// on port 80),
// optional ClientHello fragmentation via hellosplit, and custom connect address.
func DialWS(ctx context.Context, opts WSDialOptions) (*WSConn, error) {
	parsed, err := url.Parse(opts.RawURL)
	if err != nil {
		return nil, fmt.Errorf("tgproxy: invalid ws url: %w", err)
	}
	host := parsed.Hostname()
	port := parsed.Port()
	if port == "" {
		if parsed.Scheme == "ws" || parsed.Scheme == "http" {
			port = "80"
		} else {
			port = "443"
		}
	}
	dialTarget := opts.ConnectAddr
	if dialTarget == "" {
		dialTarget = net.JoinHostPort(host, port)
	}
	timeout := opts.Timeout
	if timeout <= 0 {
		timeout = 8 * time.Second
	}
	dialCtx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()

	dialFn := opts.BaseDial
	if dialFn == nil {
		dialFn = egress.ClientDialer(timeout).DialContext
	}
	rawConn, err := dialFn(dialCtx, "tcp", dialTarget)
	if err != nil {
		return nil, err
	}
	remoteAddr := ""
	if ra := rawConn.RemoteAddr(); ra != nil {
		remoteAddr = ra.String()
	}
	if tc, ok := rawConn.(*net.TCPConn); ok {
		_ = tc.SetNoDelay(true)
		_ = tc.SetKeepAlive(true)
		_ = tc.SetKeepAlivePeriod(15 * time.Second)
		_ = tc.SetReadBuffer(256 * 1024)
		_ = tc.SetWriteBuffer(256 * 1024)
	}

	conn := rawConn
	useTLS := parsed.Scheme == "wss" || parsed.Scheme == "https"
	if useTLS {
		if opts.UseTLSSplit {
			mode := opts.TLSSplitMode
			if mode == "" {
				mode = hellosplit.SNI
			}
			conn = hellosplit.WrapWithMode(conn, mode)
		}
		tlsCfg := &tls.Config{
			ServerName:         host,
			MinVersion:         tls.VersionTLS12,
			NextProtos:         []string{"http/1.1"},
			InsecureSkipVerify: opts.InsecureTLS, //nolint:gosec // explicit opt-in for loopback test certs
		}
		tlsConn := tls.Client(conn, tlsCfg)
		if err := tlsConn.HandshakeContext(dialCtx); err != nil {
			_ = conn.Close()
			return nil, err
		}
		conn = tlsConn
	}

	var nonce [16]byte
	if _, err := rand.Read(nonce[:]); err != nil {
		_ = conn.Close()
		return nil, err
	}
	secKey := base64.StdEncoding.EncodeToString(nonce[:])

	reqPath := parsed.RequestURI()
	if reqPath == "" {
		reqPath = "/"
	}
	hostHdr := host
	if port != "443" && port != "80" {
		hostHdr = net.JoinHostPort(host, port)
	}

	var req strings.Builder
	fmt.Fprintf(&req, "GET %s HTTP/1.1\r\n", reqPath)
	fmt.Fprintf(&req, "Host: %s\r\n", hostHdr)
	req.WriteString("Upgrade: websocket\r\n")
	req.WriteString("Connection: Upgrade\r\n")
	fmt.Fprintf(&req, "Sec-WebSocket-Key: %s\r\n", secKey)
	req.WriteString("Sec-WebSocket-Version: 13\r\n")
	if len(opts.Subprotocols) > 0 {
		fmt.Fprintf(&req, "Sec-WebSocket-Protocol: %s\r\n", strings.Join(opts.Subprotocols, ", "))
	}
	hasOrigin := false
	for k := range opts.Headers {
		if strings.EqualFold(k, "Origin") {
			hasOrigin = true
			break
		}
	}
	if !hasOrigin && strings.HasSuffix(strings.ToLower(host), ".web.telegram.org") {
		req.WriteString("Origin: https://web.telegram.org\r\n")
	}
	req.WriteString("User-Agent: Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36\r\n")
	for k, v := range opts.Headers {
		if k != "" && v != "" {
			fmt.Fprintf(&req, "%s: %s\r\n", k, v)
		}
	}
	req.WriteString("\r\n")

	if deadline, ok := dialCtx.Deadline(); ok {
		_ = conn.SetDeadline(deadline)
	}
	if _, err := io.WriteString(conn, req.String()); err != nil {
		_ = conn.Close()
		return nil, err
	}

	br := bufio.NewReaderSize(conn, 128*1024)
	resp, err := http.ReadResponse(br, nil)
	if err != nil {
		_ = conn.Close()
		return nil, err
	}
	_ = resp.Body.Close()
	if resp.StatusCode != http.StatusSwitchingProtocols {
		_ = conn.Close()
		return nil, &WSHandshakeError{
			StatusCode: resp.StatusCode,
			StatusLine: resp.Status,
		}
	}
	expectedAccept := computeWSAccept(secKey)
	if !strings.EqualFold(strings.TrimSpace(resp.Header.Get("Sec-WebSocket-Accept")), expectedAccept) &&
		textproto.CanonicalMIMEHeaderKey("Sec-WebSocket-Accept") != "" {
		// Verify RFC 6455 Sec-WebSocket-Accept accurately (case-sensitive base64 match).
		if strings.TrimSpace(resp.Header.Get("Sec-WebSocket-Accept")) != expectedAccept {
			_ = conn.Close()
			return nil, errors.New("tgproxy: invalid Sec-WebSocket-Accept")
		}
	}

	_ = conn.SetDeadline(time.Time{})
	return &WSConn{conn: conn, br: br, remoteAddr: remoteAddr}, nil
}

func computeWSAccept(key string) string {
	h := sha1.New()
	h.Write([]byte(key))
	h.Write([]byte(wsGUID))
	return base64.StdEncoding.EncodeToString(h.Sum(nil))
}

// IsClosed reports whether the connection has been closed.
func (w *WSConn) IsClosed() bool {
	return w.closed.Load()
}

// Close closes the underlying network connection idempotently.
func (w *WSConn) Close() error {
	if w.closed.Swap(true) {
		return nil
	}
	// Set a short write deadline so a stalled peer cannot hold writeMu/Close for 15s.
	_ = w.conn.SetWriteDeadline(time.Now().Add(500 * time.Millisecond))
	if w.writeMu.TryLock() {
		_ = w.writeFrameLocked(0x8, nil)
		w.writeMu.Unlock()
	}
	return w.conn.Close()
}

// SendBinary sends one binary WebSocket message.
func (w *WSConn) SendBinary(data []byte) error {
	if w.IsClosed() {
		return net.ErrClosed
	}
	w.writeMu.Lock()
	defer w.writeMu.Unlock()
	return w.writeFrameLocked(0x2, data)
}

// SendBatch sends multiple binary WebSocket frames sequentially under one write lock.
func (w *WSConn) SendBatch(frames [][]byte) error {
	if len(frames) == 0 {
		return nil
	}
	if w.IsClosed() {
		return net.ErrClosed
	}
	w.writeMu.Lock()
	defer w.writeMu.Unlock()
	for _, f := range frames {
		if err := w.writeFrameLocked(0x2, f); err != nil {
			return err
		}
	}
	return nil
}

// SendPing writes a WebSocket ping frame.
func (w *WSConn) SendPing() error {
	if w.IsClosed() {
		return net.ErrClosed
	}
	w.writeMu.Lock()
	defer w.writeMu.Unlock()
	return w.writeFrameLocked(0x9, []byte("ping"))
}

func (w *WSConn) sendPong(payload []byte) error {
	if w.IsClosed() {
		return nil
	}
	w.writeMu.Lock()
	defer w.writeMu.Unlock()
	if len(payload) > 125 {
		payload = payload[:125]
	}
	return w.writeFrameLocked(0xA, payload)
}

func (w *WSConn) writeFrameLocked(opcode byte, payload []byte) error {
	n := len(payload)
	var hdr [14]byte
	hdr[0] = 0x80 | (opcode & 0x0F)
	off := 2
	switch {
	case n <= 125:
		hdr[1] = 0x80 | byte(n)
	case n <= 65535:
		hdr[1] = 0x80 | 126
		binary.BigEndian.PutUint16(hdr[2:4], uint16(n))
		off = 4
	default:
		hdr[1] = 0x80 | 127
		binary.BigEndian.PutUint64(hdr[2:10], uint64(n))
		off = 10
	}
	var mask [4]byte
	if _, err := rand.Read(mask[:]); err != nil {
		return err
	}
	copy(hdr[off:off+4], mask[:])
	off += 4

	_ = w.conn.SetWriteDeadline(time.Now().Add(15 * time.Second))
	// Single contiguous write avoids splitting tiny header + payload across two TLS records.
	frame := make([]byte, off+n)
	copy(frame[:off], hdr[:off])
	if n > 0 {
		dst := frame[off:]
		for i, b := range payload {
			dst[i] = b ^ mask[i&3]
		}
	}
	if _, err := w.conn.Write(frame); err != nil {
		return err
	}
	return nil
}

// ReadBinary reads the next complete binary/text WebSocket message, handling
// fragmented frames and automatically answering control Ping frames.
func (w *WSConn) ReadBinary(timeout time.Duration) ([]byte, error) {
	var assembled []byte
	for {
		if timeout > 0 {
			_ = w.conn.SetReadDeadline(time.Now().Add(timeout))
		}
		var b [2]byte
		if _, err := io.ReadFull(w.br, b[:]); err != nil {
			return nil, err
		}
		fin := (b[0] & 0x80) != 0
		opcode := b[0] & 0x0F
		masked := (b[1] & 0x80) != 0
		plen := uint64(b[1] & 0x7F)

		switch plen {
		case 126:
			var ext [2]byte
			if _, err := io.ReadFull(w.br, ext[:]); err != nil {
				return nil, err
			}
			plen = uint64(binary.BigEndian.Uint16(ext[:]))
		case 127:
			var ext [8]byte
			if _, err := io.ReadFull(w.br, ext[:]); err != nil {
				return nil, err
			}
			plen = binary.BigEndian.Uint64(ext[:])
		}
		if plen > MaxMTProtoPacketLen+4096 {
			return nil, fmt.Errorf("tgproxy: ws frame too large (%d)", plen)
		}

		var mask [4]byte
		if masked {
			if _, err := io.ReadFull(w.br, mask[:]); err != nil {
				return nil, err
			}
		}
		payload := make([]byte, plen)
		if plen > 0 {
			if _, err := io.ReadFull(w.br, payload); err != nil {
				return nil, err
			}
		}
		if masked {
			for i := range payload {
				payload[i] ^= mask[i&3]
			}
		}

		switch opcode {
		case 0x8: // Close
			_ = w.Close()
			return nil, io.EOF
		case 0x9: // Ping
			_ = w.sendPong(payload)
			continue
		case 0xA: // Pong
			continue
		case 0x1, 0x2, 0x0:
			if len(assembled) == 0 && fin {
				return payload, nil
			}
			if len(assembled)+len(payload) > MaxMTProtoPacketLen+4096 {
				return nil, fmt.Errorf("tgproxy: ws message too large (%d)", len(assembled)+len(payload))
			}
			assembled = append(assembled, payload...)
			if fin {
				return assembled, nil
			}
		}
	}
}
