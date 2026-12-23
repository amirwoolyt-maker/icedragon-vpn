package ikev2

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/hmac"
	"crypto/rand"
	"crypto/subtle"
	"encoding/binary"
	"errors"
	"sync"
)

const (
	espHeaderLen = 8
	espICVLen    = 16
	ipv4Protocol = 4
)

type espDirection struct {
	spi        uint32
	encryption []byte
	integrity  []byte
}

type espSA struct {
	suite    espSuite
	outbound espDirection
	inbound  espDirection

	outMu  sync.Mutex
	seq    uint32
	inMu   sync.Mutex
	window replayWindow
}

func newInitiatorESP(spiOut, spiIn uint32, material espKeyMaterial) *espSA {
	return newInitiatorESPWithSuite(spiOut, spiIn, defaultESPSuite(), material)
}

func newInitiatorESPWithSuite(spiOut, spiIn uint32, suite espSuite, material espKeyMaterial) *espSA {
	return &espSA{
		suite:    suite,
		outbound: espDirection{spi: spiOut, encryption: material.i2rEncryption, integrity: material.i2rIntegrity},
		inbound:  espDirection{spi: spiIn, encryption: material.r2iEncryption, integrity: material.r2iIntegrity},
	}
}

func newResponderESP(spiOut, spiIn uint32, material espKeyMaterial) *espSA {
	return newResponderESPWithSuite(spiOut, spiIn, defaultESPSuite(), material)
}

func newResponderESPWithSuite(spiOut, spiIn uint32, suite espSuite, material espKeyMaterial) *espSA {
	return &espSA{
		suite:    suite,
		outbound: espDirection{spi: spiOut, encryption: material.r2iEncryption, integrity: material.r2iIntegrity},
		inbound:  espDirection{spi: spiIn, encryption: material.i2rEncryption, integrity: material.i2rIntegrity},
	}
}

func (sa *espSA) encapsulate(inner []byte) ([]byte, error) {
	if _, err := validIPv4Packet(inner); err != nil {
		return nil, err
	}
	sa.outMu.Lock()
	if sa.seq == ^uint32(0) {
		sa.outMu.Unlock()
		return nil, errors.New("ikev2: ESP sequence space exhausted")
	}
	sa.seq++
	sequence := sa.seq
	sa.outMu.Unlock()

	align := aes.BlockSize
	if sa.suite.aead {
		align = 4 // RFC 4303 §2.4
	}
	paddingLength := (align - (len(inner)+2)%align) % align
	plaintext := make([]byte, 0, len(inner)+paddingLength+2)
	plaintext = append(plaintext, inner...)
	for index := 0; index < paddingLength; index++ {
		plaintext = append(plaintext, byte(index+1))
	}
	plaintext = append(plaintext, byte(paddingLength), ipv4Protocol)

	if sa.suite.aead {
		if len(sa.outbound.encryption) != 32+aeadSaltLen {
			return nil, errors.New("ikev2: invalid AES-GCM ESP key length")
		}
		block, err := aes.NewCipher(sa.outbound.encryption[:32])
		if err != nil {
			return nil, err
		}
		aead, err := cipher.NewGCM(block)
		if err != nil {
			return nil, err
		}
		var iv [aeadExplicitIVLen]byte
		binary.BigEndian.PutUint64(iv[:], uint64(sequence))
		nonce := make([]byte, aeadSaltLen+aeadExplicitIVLen)
		copy(nonce[:aeadSaltLen], sa.outbound.encryption[32:])
		copy(nonce[aeadSaltLen:], iv[:])
		var hdr [espHeaderLen]byte
		binary.BigEndian.PutUint32(hdr[:4], sa.outbound.spi)
		binary.BigEndian.PutUint32(hdr[4:8], sequence)
		sealed := aead.Seal(nil, nonce, plaintext, hdr[:])
		packet := make([]byte, 0, espHeaderLen+aeadExplicitIVLen+len(sealed))
		packet = append(packet, hdr[:]...)
		packet = append(packet, iv[:]...)
		packet = append(packet, sealed...)
		return packet, nil
	}

	block, err := aes.NewCipher(sa.outbound.encryption)
	if err != nil {
		return nil, err
	}
	icvLen := sa.suite.icvLen
	if icvLen == 0 {
		icvLen = espICVLen
	}
	packet := make([]byte, espHeaderLen+aes.BlockSize+len(plaintext), espHeaderLen+aes.BlockSize+len(plaintext)+icvLen)
	binary.BigEndian.PutUint32(packet[:4], sa.outbound.spi)
	binary.BigEndian.PutUint32(packet[4:8], sequence)
	iv := packet[espHeaderLen : espHeaderLen+aes.BlockSize]
	if _, err := rand.Read(iv); err != nil {
		return nil, err
	}
	cipher.NewCBCEncrypter(block, iv).CryptBlocks(packet[espHeaderLen+aes.BlockSize:], plaintext)
	mac := hmac.New(integHashFunc(sa.suite.integID), sa.outbound.integrity)
	_, _ = mac.Write(packet)
	return append(packet, mac.Sum(nil)[:icvLen]...), nil
}

func (sa *espSA) decapsulate(packet []byte) ([]byte, error) {
	icvLen := sa.suite.icvLen
	if icvLen == 0 {
		icvLen = espICVLen
	}
	minLen := espHeaderLen + aes.BlockSize + aes.BlockSize + icvLen
	if sa.suite.aead {
		minLen = espHeaderLen + aeadExplicitIVLen + 2 + aeadTagLen
	}
	if len(packet) < minLen {
		return nil, errors.New("ikev2: ESP packet is truncated")
	}
	if binary.BigEndian.Uint32(packet[:4]) != sa.inbound.spi {
		return nil, errors.New("ikev2: unexpected ESP SPI")
	}
	sequence := binary.BigEndian.Uint32(packet[4:8])
	if sequence == 0 {
		return nil, errors.New("ikev2: invalid ESP sequence")
	}

	var plaintext []byte
	if sa.suite.aead {
		if len(sa.inbound.encryption) != 32+aeadSaltLen {
			return nil, errors.New("ikev2: invalid AES-GCM ESP key length")
		}
		block, err := aes.NewCipher(sa.inbound.encryption[:32])
		if err != nil {
			return nil, err
		}
		aead, err := cipher.NewGCM(block)
		if err != nil {
			return nil, err
		}
		nonce := make([]byte, aeadSaltLen+aeadExplicitIVLen)
		copy(nonce[:aeadSaltLen], sa.inbound.encryption[32:])
		copy(nonce[aeadSaltLen:], packet[espHeaderLen:espHeaderLen+aeadExplicitIVLen])
		var oerr error
		plaintext, oerr = aead.Open(nil, nonce, packet[espHeaderLen+aeadExplicitIVLen:], packet[:espHeaderLen])
		if oerr != nil {
			return nil, errors.New("ikev2: ESP AEAD integrity check failed")
		}
		sa.inMu.Lock()
		if sa.window.seen(sequence) {
			sa.inMu.Unlock()
			return nil, errors.New("ikev2: replayed ESP packet")
		}
		sa.inMu.Unlock()
	} else {
		messageEnd := len(packet) - icvLen
		mac := hmac.New(integHashFunc(sa.suite.integID), sa.inbound.integrity)
		_, _ = mac.Write(packet[:messageEnd])
		if subtle.ConstantTimeCompare(mac.Sum(nil)[:icvLen], packet[messageEnd:]) != 1 {
			return nil, errors.New("ikev2: ESP integrity check failed")
		}
		sa.inMu.Lock()
		if sa.window.seen(sequence) {
			sa.inMu.Unlock()
			return nil, errors.New("ikev2: replayed ESP packet")
		}
		sa.inMu.Unlock()

		iv := packet[espHeaderLen : espHeaderLen+aes.BlockSize]
		ciphertext := packet[espHeaderLen+aes.BlockSize : messageEnd]
		if len(ciphertext)%aes.BlockSize != 0 {
			return nil, errors.New("ikev2: invalid ESP ciphertext length")
		}
		block, err := aes.NewCipher(sa.inbound.encryption)
		if err != nil {
			return nil, err
		}
		plaintext = make([]byte, len(ciphertext))
		cipher.NewCBCDecrypter(block, iv).CryptBlocks(plaintext, ciphertext)
	}
	if len(plaintext) < 2 || plaintext[len(plaintext)-1] != ipv4Protocol {
		return nil, errors.New("ikev2: ESP payload is not an IPv4 tunnel packet")
	}
	paddingLength := int(plaintext[len(plaintext)-2])
	if paddingLength+2 > len(plaintext) {
		return nil, errors.New("ikev2: invalid ESP padding length")
	}
	paddingStart := len(plaintext) - paddingLength - 2
	for index := 0; index < paddingLength; index++ {
		if plaintext[paddingStart+index] != byte(index+1) {
			return nil, errors.New("ikev2: invalid ESP padding")
		}
	}
	inner := plaintext[:paddingStart]
	length, err := validIPv4Packet(inner)
	if err != nil {
		return nil, err
	}
	sa.inMu.Lock()
	if sa.window.seen(sequence) {
		sa.inMu.Unlock()
		return nil, errors.New("ikev2: replayed ESP packet")
	}
	sa.window.add(sequence)
	sa.inMu.Unlock()
	return append([]byte(nil), inner[:length]...), nil
}

func validIPv4Packet(packet []byte) (int, error) {
	if len(packet) < 20 || packet[0]>>4 != 4 {
		return 0, errors.New("ikev2: invalid inner IPv4 packet")
	}
	headerLength := int(packet[0]&0x0f) * 4
	length := int(binary.BigEndian.Uint16(packet[2:4]))
	if headerLength < 20 || length < headerLength || length > len(packet) {
		return 0, errors.New("ikev2: invalid inner IPv4 length")
	}
	return length, nil
}

type replayWindow struct {
	top  uint32
	mask uint64
}

func (window *replayWindow) seen(sequence uint32) bool {
	if sequence == 0 {
		return true
	}
	if sequence > window.top {
		return false
	}
	difference := window.top - sequence
	return difference >= 64 || window.mask&(uint64(1)<<difference) != 0
}

func (window *replayWindow) add(sequence uint32) {
	if sequence > window.top {
		shift := sequence - window.top
		if shift >= 64 {
			window.mask = 0
		} else {
			window.mask <<= shift
		}
		window.mask |= 1
		window.top = sequence
		return
	}
	difference := window.top - sequence
	if difference < 64 {
		window.mask |= uint64(1) << difference
	}
}
