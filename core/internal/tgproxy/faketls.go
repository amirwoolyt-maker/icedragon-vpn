package tgproxy

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
)

const (
	TLSRecordHeaderLen  = 5
	MaxTLSRecordPayload = 16384

	contentTypeChangeCipherSpec = 0x14
	contentTypeAlert            = 0x15
	contentTypeHandshake        = 0x16
	contentTypeApplicationData  = 0x17
)

// IsTLSHandshake reports whether hdr begins with a TLS ClientHello record header.
func IsTLSHandshake(hdr []byte) bool {
	if len(hdr) < 3 {
		return false
	}
	return hdr[0] == contentTypeHandshake && hdr[1] == 0x03 && hdr[2] >= 0x01 && hdr[2] <= 0x04
}

// ParseClientHello extracts ClientRandom and SessionID from a TLS ClientHello body.
func ParseClientHello(body []byte) (clientRandom [32]byte, sessionID [32]byte, ok bool) {
	if len(body) >= 38 {
		copy(clientRandom[:], body[6:38])
	}
	if len(body) >= 71 && body[38] == 32 {
		copy(sessionID[:], body[39:71])
		ok = true
		return clientRandom, sessionID, true
	}
	_, _ = rand.Read(sessionID[:])
	return clientRandom, sessionID, false
}

// BuildFakeTLSServerHello constructs a TLS 1.3 ServerHello + ChangeCipherSpec +
// dummy ApplicationData flight echoing sessionID. When secret16 is 16 bytes, it
// computes the MTProxy FakeTLS ServerRandom HMAC-SHA256 digest over clientRandom
// and the flight with ServerRandom initially zeroed.
func BuildFakeTLSServerHello(secret16 []byte, clientRandom, sessionID [32]byte) ([]byte, error) {
	var keySharePub [32]byte
	if _, err := rand.Read(keySharePub[:]); err != nil {
		return nil, err
	}
	var dummyAppData [53]byte
	if _, err := rand.Read(dummyAppData[:]); err != nil {
		return nil, err
	}

	resp := make([]byte, 0, 191)

	// 1. ServerHello record (122-byte payload).
	resp = append(resp, 0x16, 0x03, 0x03, 0x00, 0x7a)
	resp = append(resp, 0x02, 0x00, 0x00, 0x76) // Handshake ServerHello (118B)
	resp = append(resp, 0x03, 0x03)             // Legacy version TLS 1.2

	// Server Random offset [11:43] — zeroed while computing FakeTLS HMAC.
	serverRandomOffset := len(resp)
	resp = append(resp, make([]byte, 32)...)

	// Session ID echo (32 bytes).
	resp = append(resp, 0x20)
	resp = append(resp, sessionID[:]...)

	// Cipher Suite TLS_AES_128_GCM_SHA256 + null compression.
	resp = append(resp, 0x13, 0x01, 0x00)

	// Extensions (46 bytes): supported_versions (TLS 1.3) + key_share (x25519).
	resp = append(resp, 0x00, 0x2e)
	resp = append(resp, 0x00, 0x2b, 0x00, 0x02, 0x03, 0x04)
	resp = append(resp, 0x00, 0x33, 0x00, 0x24, 0x00, 0x1d, 0x00, 0x20)
	resp = append(resp, keySharePub[:]...)

	// 2. ChangeCipherSpec record (6 bytes).
	resp = append(resp, 0x14, 0x03, 0x03, 0x00, 0x01, 0x01)

	// 3. Dummy encrypted Finished / ApplicationData record (58 bytes).
	resp = append(resp, 0x17, 0x03, 0x03, 0x00, 0x35)
	resp = append(resp, dummyAppData[:]...)

	if len(secret16) == 16 {
		mac := hmac.New(sha256.New, secret16)
		mac.Write(clientRandom[:])
		mac.Write(resp)
		sum := mac.Sum(nil)
		copy(resp[serverRandomOffset:serverRandomOffset+32], sum[:32])
	} else {
		_, _ = rand.Read(resp[serverRandomOffset : serverRandomOffset+32])
	}

	return resp, nil
}

// HandleFakeTLSHandshake finishes reading the client's ClientHello record and
// writes back a FakeTLS ServerHello flight.
func HandleFakeTLSHandshake(rw io.ReadWriter, initial5 []byte, secret16 []byte) error {
	if len(initial5) < TLSRecordHeaderLen {
		return errors.New("tgproxy: short TLS record header")
	}
	recLen := int(binary.BigEndian.Uint16(initial5[3:5]))
	if recLen <= 0 || recLen > MaxTLSRecordPayload+2048 {
		return fmt.Errorf("tgproxy: invalid ClientHello length %d", recLen)
	}
	body := make([]byte, recLen)
	if _, err := io.ReadFull(rw, body); err != nil {
		return err
	}
	clientRandom, sessionID, _ := ParseClientHello(body)
	flight, err := BuildFakeTLSServerHello(secret16, clientRandom, sessionID)
	if err != nil {
		return err
	}
	_, err = rw.Write(flight)
	return err
}

// ReadTLSAppData reads the next TLS ApplicationData payload, skipping client
// ChangeCipherSpec / Finished records and treating Alerts or EOF cleanly.
func ReadTLSAppData(r io.Reader) ([]byte, error) {
	var hdr [TLSRecordHeaderLen]byte
	for {
		_, err := io.ReadFull(r, hdr[:])
		if err != nil {
			if errors.Is(err, io.EOF) || errors.Is(err, io.ErrUnexpectedEOF) {
				return nil, io.EOF
			}
			return nil, err
		}
		ct := hdr[0]
		recLen := int(binary.BigEndian.Uint16(hdr[3:5]))
		if recLen > MaxTLSRecordPayload+2048 {
			return nil, fmt.Errorf("tgproxy: TLS record too large (%d)", recLen)
		}
		payload := make([]byte, recLen)
		if _, err := io.ReadFull(r, payload); err != nil {
			if errors.Is(err, io.EOF) || errors.Is(err, io.ErrUnexpectedEOF) {
				return nil, io.EOF
			}
			return nil, err
		}
		switch ct {
		case contentTypeApplicationData:
			return payload, nil
		case contentTypeChangeCipherSpec, contentTypeHandshake:
			continue
		case contentTypeAlert:
			return nil, io.EOF
		}
	}
}

// WriteTLSAppData writes data framed inside TLS ApplicationData records (<= 16 KiB each).
func WriteTLSAppData(w io.Writer, data []byte) error {
	for offset := 0; offset < len(data); {
		end := offset + MaxTLSRecordPayload
		if end > len(data) {
			end = len(data)
		}
		chunk := data[offset:end]
		var rec [TLSRecordHeaderLen]byte
		rec[0] = contentTypeApplicationData
		rec[1] = 0x03
		rec[2] = 0x03
		binary.BigEndian.PutUint16(rec[3:5], uint16(len(chunk)))
		if _, err := w.Write(rec[:]); err != nil {
			return err
		}
		if _, err := w.Write(chunk); err != nil {
			return err
		}
		offset = end
	}
	return nil
}
