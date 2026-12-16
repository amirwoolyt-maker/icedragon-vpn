package tgproxy

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"crypto/sha256"
	"encoding/binary"
	"fmt"
	"math"
)

const (
	ProtoAbridged           uint32 = 0xEFEFEFEF
	ProtoIntermediate       uint32 = 0xEEEEEEEE
	ProtoPaddedIntermediate uint32 = 0xDDDDDDDD

	// MaxMTProtoPacketLen caps buffered discrete MTProto frame size (16 MiB).
	MaxMTProtoPacketLen = 16 * 1024 * 1024
)

// TrackedStream wraps an AES-256-CTR stream cipher while tracking exact byte
// offset so stream state can be cloned before trying fallback transports.
type TrackedStream struct {
	key       []byte
	iv        []byte
	processed uint64
	stream    cipher.Stream
}

// NewTrackedStream initializes an AES-256-CTR stream from a 32-byte key and 16-byte IV.
func NewTrackedStream(key, iv []byte) (*TrackedStream, error) {
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	if len(iv) != aes.BlockSize {
		return nil, fmt.Errorf("tgproxy: invalid iv length %d", len(iv))
	}
	keyCopy := append([]byte(nil), key...)
	ivCopy := append([]byte(nil), iv...)
	return &TrackedStream{
		key:    keyCopy,
		iv:     ivCopy,
		stream: cipher.NewCTR(block, ivCopy),
	}, nil
}

// XORKeyStream applies the CTR keystream in place and advances Processed.
func (ts *TrackedStream) XORKeyStream(dst, src []byte) {
	ts.stream.XORKeyStream(dst, src)
	ts.processed += uint64(len(src))
}

// Clone recreates an independent TrackedStream positioned at the same byte offset.
func (ts *TrackedStream) Clone() *TrackedStream {
	block, _ := aes.NewCipher(ts.key)
	cloned := &TrackedStream{
		key:       append([]byte(nil), ts.key...),
		iv:        append([]byte(nil), ts.iv...),
		processed: ts.processed,
		stream:    cipher.NewCTR(block, ts.iv),
	}
	if ts.processed > 0 {
		var scratch [16384]byte
		rem := ts.processed
		for rem > 0 {
			n := len(scratch)
			if rem < uint64(n) {
				n = int(rem)
			}
			cloned.stream.XORKeyStream(scratch[:n], scratch[:n])
			rem -= uint64(n)
		}
	}
	return cloned
}

// ValidProto reports whether tag is a known MTProto obfuscated2 transport tag.
func ValidProto(proto uint32) bool {
	return proto == ProtoAbridged || proto == ProtoIntermediate || proto == ProtoPaddedIntermediate
}

// ParseClientHandshake decrypts the 64-byte MTProto obfuscated2 init frame from
// a Telegram client, returning the client decrypt/encrypt CTR streams, transport
// protocol tag, normalized DC (positive 1..5 or 203), and media flag.
func ParseClientHandshake(handshake [64]byte, secret []byte) (
	cltDec *TrackedStream,
	cltEnc *TrackedStream,
	proto uint32,
	dc int,
	isMedia bool,
	err error,
) {
	var decKey []byte
	if len(secret) > 0 {
		decHash := sha256.New()
		decHash.Write(handshake[8:40])
		decHash.Write(secret)
		decKey = decHash.Sum(nil)
	} else {
		decKey = handshake[8:40]
	}
	decIV := handshake[40:56]

	cltDec, err = NewTrackedStream(decKey, decIV)
	if err != nil {
		return nil, nil, 0, 0, false, err
	}

	var plain [64]byte
	cltDec.XORKeyStream(plain[:], handshake[:])

	proto = binary.LittleEndian.Uint32(plain[56:60])
	if !ValidProto(proto) {
		return nil, nil, 0, 0, false, fmt.Errorf("tgproxy: invalid mtproto proto tag 0x%08x", proto)
	}

	rawDC := int16(binary.LittleEndian.Uint16(plain[60:62]))
	isMedia = rawDC < 0
	dc = int(rawDC)
	if dc < 0 {
		dc = -dc
	}
	if dc == 0 || (dc > 5 && dc != 203) {
		dc = 2
	}

	var encKeyAndIV [48]byte
	for i := 0; i < 48; i++ {
		encKeyAndIV[i] = handshake[8+47-i]
	}
	var encKey []byte
	if len(secret) > 0 {
		encHash := sha256.New()
		encHash.Write(encKeyAndIV[:32])
		encHash.Write(secret)
		encKey = encHash.Sum(nil)
	} else {
		encKey = encKeyAndIV[:32]
	}
	cltEnc, err = NewTrackedStream(encKey, encKeyAndIV[32:])
	if err != nil {
		return nil, nil, 0, 0, false, err
	}

	return cltDec, cltEnc, proto, dc, isMedia, nil
}

// BuildRelayHandshake constructs a fresh random 64-byte obfuscated2 init packet
// for the upstream WebSocket connection to Telegram Anycast gateways.
func BuildRelayHandshake(proto uint32, effectiveDC int) (
	relayInit [64]byte,
	tgEnc *TrackedStream,
	tgDec *TrackedStream,
	err error,
) {
	for {
		if _, err = rand.Read(relayInit[:]); err != nil {
			return relayInit, nil, nil, err
		}
		if relayInit[0] == 0xEF {
			continue
		}
		head4 := relayInit[:4]
		if bytes.Equal(head4, []byte("HEAD")) ||
			bytes.Equal(head4, []byte("POST")) ||
			bytes.Equal(head4, []byte("GET ")) ||
			bytes.Equal(head4, []byte{0xEE, 0xEE, 0xEE, 0xEE}) ||
			bytes.Equal(head4, []byte{0xDD, 0xDD, 0xDD, 0xDD}) {
			continue
		}
		if relayInit[0] == 0x16 && relayInit[1] == 0x03 && relayInit[2] == 0x01 && relayInit[3] == 0x02 {
			continue
		}
		if relayInit[4] == 0 && relayInit[5] == 0 && relayInit[6] == 0 && relayInit[7] == 0 {
			continue
		}
		break
	}

	tgEnc, err = NewTrackedStream(relayInit[8:40], relayInit[40:56])
	if err != nil {
		return relayInit, nil, nil, err
	}
	var decKeyIV [48]byte
	for i := 0; i < 48; i++ {
		decKeyIV[i] = relayInit[8+47-i]
	}
	tgDec, err = NewTrackedStream(decKeyIV[:32], decKeyIV[32:])
	if err != nil {
		return relayInit, nil, nil, err
	}

	var tailPlain [8]byte
	binary.LittleEndian.PutUint32(tailPlain[0:4], proto)
	binary.LittleEndian.PutUint16(tailPlain[4:6], uint16(effectiveDC))
	if _, err = rand.Read(tailPlain[6:8]); err != nil {
		return relayInit, nil, nil, err
	}

	var encryptedFull [64]byte
	tgEnc.XORKeyStream(encryptedFull[:], relayInit[:])
	for i := 0; i < 8; i++ {
		keystream := encryptedFull[56+i] ^ relayInit[56+i]
		relayInit[56+i] = tailPlain[i] ^ keystream
	}
	return relayInit, tgEnc, tgDec, nil
}

// MsgSplitter decrypts client chunks, aligns them on MTProto discrete packet
// boundaries, and re-encrypts complete packets for WebSocket binary frames.
type MsgSplitter struct {
	proto    uint32
	plainBuf []byte
	disabled bool
}

// NewMsgSplitter returns a MsgSplitter matching the negotiated MTProto transport.
func NewMsgSplitter(proto uint32) *MsgSplitter {
	return &MsgSplitter{
		proto: proto,
	}
}

// Process decrypts chunk with cltDec and returns 0 or more complete encrypted WebSocket payloads.
func (s *MsgSplitter) Process(chunk []byte, cltDec, tgEnc *TrackedStream) [][]byte {
	if len(chunk) == 0 {
		return nil
	}
	decrypted := make([]byte, len(chunk))
	cltDec.XORKeyStream(decrypted, chunk)
	return s.ProcessPlain(decrypted, tgEnc)
}

// ProcessPlain aligns already-decrypted MTProto plaintext bytes onto discrete
// packet boundaries and encrypts complete frames with tgEnc.
func (s *MsgSplitter) ProcessPlain(decrypted []byte, tgEnc *TrackedStream) [][]byte {
	if len(decrypted) == 0 {
		return nil
	}
	if s.disabled {
		out := make([]byte, len(decrypted))
		tgEnc.XORKeyStream(out, decrypted)
		return [][]byte{out}
	}

	s.plainBuf = append(s.plainBuf, decrypted...)
	var frames [][]byte

	for len(s.plainBuf) > 0 {
		pktLen := s.nextPacketLen()
		if pktLen < 0 {
			break
		}
		if pktLen == 0 {
			s.disabled = true
			rem := make([]byte, len(s.plainBuf))
			tgEnc.XORKeyStream(rem, s.plainBuf)
			s.plainBuf = nil
			frames = append(frames, rem)
			break
		}
		if len(s.plainBuf) < pktLen {
			break
		}
		out := make([]byte, pktLen)
		tgEnc.XORKeyStream(out, s.plainBuf[:pktLen])
		s.plainBuf = s.plainBuf[pktLen:]
		if len(s.plainBuf) == 0 {
			s.plainBuf = nil
		}
		frames = append(frames, out)
	}
	return frames
}

// Flush drains any remaining buffered bytes on stream termination.
func (s *MsgSplitter) Flush(tgEnc *TrackedStream) [][]byte {
	if len(s.plainBuf) == 0 {
		return nil
	}
	out := make([]byte, len(s.plainBuf))
	tgEnc.XORKeyStream(out, s.plainBuf)
	s.plainBuf = nil
	return [][]byte{out}
}

func (s *MsgSplitter) nextPacketLen() int {
	if len(s.plainBuf) == 0 {
		return -1
	}
	switch s.proto {
	case ProtoAbridged:
		first := s.plainBuf[0]
		var hdrLen, payloadLen int
		if first == 0x7F || first == 0xFF {
			if len(s.plainBuf) < 4 {
				return -1
			}
			payloadLen = (int(s.plainBuf[1]) | (int(s.plainBuf[2]) << 8) | (int(s.plainBuf[3]) << 16)) * 4
			hdrLen = 4
		} else {
			payloadLen = int(first&0x7F) * 4
			hdrLen = 1
		}
		if payloadLen <= 0 || payloadLen > MaxMTProtoPacketLen {
			return 0
		}
		if hdrLen+payloadLen > math.MaxInt {
			return 0
		}
		if len(s.plainBuf) < hdrLen+payloadLen {
			return -1
		}
		return hdrLen + payloadLen
	case ProtoIntermediate, ProtoPaddedIntermediate:
		if len(s.plainBuf) < 4 {
			return -1
		}
		payloadLen := int(binary.LittleEndian.Uint32(s.plainBuf[:4]) & 0x7FFFFFFF)
		if payloadLen <= 0 || payloadLen > MaxMTProtoPacketLen {
			return 0
		}
		if len(s.plainBuf) < 4+payloadLen {
			return -1
		}
		return 4 + payloadLen
	default:
		return 0
	}
}

// IsHTTPTransport reports whether the initial bytes resemble a plain HTTP request.
func IsHTTPTransport(data []byte) bool {
	if len(data) < 4 {
		return false
	}
	return bytes.HasPrefix(data, []byte("POST")) ||
		bytes.HasPrefix(data, []byte("GET ")) ||
		bytes.HasPrefix(data, []byte("HEAD")) ||
		bytes.HasPrefix(data, []byte("OPTIONS"))
}
