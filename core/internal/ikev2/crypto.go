package ikev2

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/ecdh"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha1" //nolint:gosec // RFC 7296 NAT-D uses SHA-1 hashes.
	"crypto/sha256"
	"crypto/sha512"
	"crypto/subtle"
	"encoding/binary"
	"errors"
	"fmt"
	"hash"
	"math/big"
	"net"
)

const (
	prfKeyLen           = 32
	ikeEncryptionKeyLen = 32
	ikeIntegrityKeyLen  = 32
	ikeICVLen           = 16
	espEncryptionKeyLen = 32
	espIntegrityKeyLen  = 32
	aeadSaltLen         = 4
	aeadExplicitIVLen   = 8
	aeadTagLen          = 16
)

var modp4096Prime, _ = new(big.Int).SetString(
	"FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD1"+
		"29024E088A67CC74020BBEA63B139B22514A08798E3404DD"+
		"EF9519B3CD3A431B302B0A6DF25F14374FE1356D6D51C245"+
		"E485B576625E7EC6F44C42E9A637ED6B0BFF5CB6F406B7ED"+
		"EE386BFB5A899FA5AE9F24117C4B1FE649286651ECE45B3D"+
		"C2007CB8A163BF0598DA48361C55D39A69163FA8FD24CF5F"+
		"83655D23DCA3AD961C62F356208552BB9ED529077096966D"+
		"670C354E4ABC9804F1746C08CA18217C32905E462E36CE3B"+
		"E39E772C180E86039B2783A2EC07A28FB5C55DF06F4C52C9"+
		"DE2BCBF6955817183995497CEA956AE515D2261898FA0510"+
		"15728E5A8AAAC42DAD33170D04507A33A85521ABDF1CBA64"+
		"ECFB850458DBEF0A8AEA71575D060C7DB3970F85A6E1E4C7"+
		"ABF5AE8CDB0933D71E8C94E04A25619DCEE3D2261AD2EE6B"+
		"F12FFA06D98A0864D87602733EC86A64521F2B18177B200C"+
		"BBE117577A615D6C770988C0BAD946E208E24FA074E5AB31"+
		"43DB5BFCE0FD108E4B82D120A92108011A723C12A787E6D7"+
		"88719A10BDBA5B2699C327186AF4E23C1A946834B6150BDA"+
		"2583E9CA2AD44CE8DBBBC2DB04DE8EF92E8EFC141FBECAA6"+
		"287C59474E6BC05D99B2964FA090C3A2233BA186515BE7ED"+
		"1F612970CEE2D7AFB81BDD762170481CD0069127D5B05AA9"+
		"93B4EA988D8FDDC186FFB7DC90A6C08F4DF435C934063199"+
		"FFFFFFFFFFFFFFFF", 16)

var modp3072Prime, _ = new(big.Int).SetString(
	"FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD1"+
		"29024E088A67CC74020BBEA63B139B22514A08798E3404DD"+
		"EF9519B3CD3A431B302B0A6DF25F14374FE1356D6D51C245"+
		"E485B576625E7EC6F44C42E9A637ED6B0BFF5CB6F406B7ED"+
		"EE386BFB5A899FA5AE9F24117C4B1FE649286651ECE45B3D"+
		"C2007CB8A163BF0598DA48361C55D39A69163FA8FD24CF5F"+
		"83655D23DCA3AD961C62F356208552BB9ED529077096966D"+
		"670C354E4ABC9804F1746C08CA18217C32905E462E36CE3B"+
		"E39E772C180E86039B2783A2EC07A28FB5C55DF06F4C52C9"+
		"DE2BCBF6955817183995497CEA956AE515D2261898FA0510"+
		"15728E5A8AAAC42DAD33170D04507A33A85521ABDF1CBA64"+
		"ECFB850458DBEF0A8AEA71575D060C7DB3970F85A6E1E4C7"+
		"ABF5AE8CDB0933D71E8C94E04A25619DCEE3D2261AD2EE6B"+
		"F12FFA06D98A0864D87602733EC86A64521F2B18177B200C"+
		"BBE117577A615D6C770988C0BAD946E208E24FA074E5AB31"+
		"43DB5BFCE0FD108E4B82D120A93AD2CAFFFFFFFFFFFFFFFF", 16)

var modp2048Prime, _ = new(big.Int).SetString(
	"FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD1"+
		"29024E088A67CC74020BBEA63B139B22514A08798E3404DD"+
		"EF9519B3CD3A431B302B0A6DF25F14374FE1356D6D51C245"+
		"E485B576625E7EC6F44C42E9A637ED6B0BFF5CB6F406B7ED"+
		"EE386BFB5A899FA5AE9F24117C4B1FE649286651ECE45B3D"+
		"C2007CB8A163BF0598DA48361C55D39A69163FA8FD24CF5F"+
		"83655D23DCA3AD961C62F356208552BB9ED529077096966D"+
		"670C354E4ABC9804F1746C08CA18217C32905E462E36CE3B"+
		"E39E772C180E86039B2783A2EC07A28FB5C55DF06F4C52C9"+
		"DE2BCBF6955817183995497CEA956AE515D2261898FA0510"+
		"15728E5A8AACAA68FFFFFFFFFFFFFFFF", 16)

var modp1024Prime, _ = new(big.Int).SetString(
	"FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD1"+
		"29024E088A67CC74020BBEA63B139B22514A08798E3404DD"+
		"EF9519B3CD3A431B302B0A6DF25F14374FE1356D6D51C245"+
		"E485B576625E7EC6F44C42E9A637ED6B0BFF5CB6F406B7ED"+
		"EE386BFB5A899FA5AE9F24117C4B1FE649286651ECE65381"+
		"FFFFFFFFFFFFFFFF", 16)

func dhPublicSize(group uint16) int {
	switch group {
	case dhMODP1024:
		return 128
	case dhMODP2048:
		return 256
	case dhMODP3072:
		return 384
	case dhMODP4096:
		return 512
	case dhECP256:
		return 64
	case dhECP384:
		return 96
	default:
		return 0
	}
}

type dhKeyPair struct {
	group  uint16
	privBI *big.Int
	prime  *big.Int
	size   int
	ecPriv *ecdh.PrivateKey
}

func generateDHKey(group uint16) (*dhKeyPair, []byte, error) {
	if group == dhECP256 || group == dhECP384 {
		curve := ecdh.P256()
		coordPairLen := 64
		if group == dhECP384 {
			curve = ecdh.P384()
			coordPairLen = 96
		}
		priv, err := curve.GenerateKey(rand.Reader)
		if err != nil {
			return nil, nil, err
		}
		pub := priv.PublicKey().Bytes()
		if len(pub) != 1+coordPairLen || pub[0] != 0x04 {
			return nil, nil, fmt.Errorf("unexpected ECP group %d public key encoding", group)
		}
		return &dhKeyPair{group: group, ecPriv: priv, size: coordPairLen}, append([]byte(nil), pub[1:]...), nil
	}
	var prime *big.Int
	var size int
	switch group {
	case dhMODP1024:
		prime, size = modp1024Prime, 128
	case dhMODP2048:
		prime, size = modp2048Prime, 256
	case dhMODP3072:
		prime, size = modp3072Prime, 384
	case dhMODP4096:
		prime, size = modp4096Prime, 512
	default:
		return nil, nil, fmt.Errorf("unsupported DH group %d", group)
	}
	maximum := new(big.Int).Sub(prime, big.NewInt(3))
	privBI, err := rand.Int(rand.Reader, maximum)
	if err != nil {
		return nil, nil, err
	}
	privBI.Add(privBI, big.NewInt(2))
	public := new(big.Int).Exp(big.NewInt(2), privBI, prime)
	return &dhKeyPair{group: group, privBI: privBI, prime: prime, size: size}, leftPad(public.Bytes(), size), nil
}

func (k *dhKeyPair) secret(peerBytes []byte) ([]byte, error) {
	if k == nil {
		return nil, errors.New("nil DH key")
	}
	if k.group == dhECP256 || k.group == dhECP384 {
		curve := ecdh.P256()
		coordPairLen := 64
		if k.group == dhECP384 {
			curve = ecdh.P384()
			coordPairLen = 96
		}
		if k.ecPriv == nil || len(peerBytes) != coordPairLen {
			return nil, fmt.Errorf("invalid ECP group %d peer public value", k.group)
		}
		uncompressed := make([]byte, 1+coordPairLen)
		uncompressed[0] = 0x04
		copy(uncompressed[1:], peerBytes)
		peerPub, err := curve.NewPublicKey(uncompressed)
		if err != nil {
			return nil, fmt.Errorf("invalid ECP group %d peer key: %w", k.group, err)
		}
		return k.ecPriv.ECDH(peerPub)
	}
	if k.privBI == nil || k.prime == nil || len(peerBytes) != k.size {
		return nil, errors.New("invalid MODP key material")
	}
	peer := new(big.Int).SetBytes(peerBytes)
	upper := new(big.Int).Sub(k.prime, big.NewInt(1))
	if peer.Cmp(big.NewInt(1)) <= 0 || peer.Cmp(upper) >= 0 {
		return nil, errors.New("invalid MODP peer public value")
	}
	return leftPad(new(big.Int).Exp(peer, k.privBI, k.prime).Bytes(), k.size), nil
}

func leftPad(value []byte, length int) []byte {
	if len(value) >= length {
		return append([]byte(nil), value...)
	}
	result := make([]byte, length)
	copy(result[length-len(value):], value)
	return result
}

func randomBytes(length int) ([]byte, error) {
	result := make([]byte, length)
	if _, err := rand.Read(result); err != nil {
		return nil, err
	}
	return result, nil
}

func randomUint64() (uint64, error) {
	for {
		value, err := randomBytes(8)
		if err != nil {
			return 0, err
		}
		result := binary.BigEndian.Uint64(value)
		if result != 0 {
			return result, nil
		}
	}
}

func randomUint32() (uint32, error) {
	for {
		value, err := randomBytes(4)
		if err != nil {
			return 0, err
		}
		result := binary.BigEndian.Uint32(value)
		if result != 0 {
			return result, nil
		}
	}
}

func prfHashFunc(prfID uint16) func() hash.Hash {
	switch prfID {
	case prfHMACSHA384:
		return sha512.New384
	case prfHMACSHA512:
		return sha512.New
	default:
		return sha256.New
	}
}

func integHashFunc(integID uint16) func() hash.Hash {
	switch integID {
	case integHMACSHA384_192:
		return sha512.New384
	case integHMACSHA512_256:
		return sha512.New
	default:
		return sha256.New
	}
}

func prf(key, data []byte) []byte {
	return prfWith(prfHMACSHA256, key, data)
}

func prfWith(prfID uint16, key, data []byte) []byte {
	mac := hmac.New(prfHashFunc(prfID), key)
	_, _ = mac.Write(data)
	return mac.Sum(nil)
}

func prfPlus(key, seed []byte, length int) []byte {
	return prfPlusWith(prfHMACSHA256, key, seed, length)
}

func prfPlusWith(prfID uint16, key, seed []byte, length int) []byte {
	result := make([]byte, 0, length)
	var previous []byte
	for counter := byte(1); len(result) < length; counter++ {
		input := make([]byte, 0, len(previous)+len(seed)+1)
		input = append(input, previous...)
		input = append(input, seed...)
		input = append(input, counter)
		previous = prfWith(prfID, key, input)
		result = append(result, previous...)
	}
	return result[:length]
}

type ikeKeys struct {
	skD        []byte
	skAI, skAR []byte
	skEI, skER []byte
	skPI, skPR []byte
}

func deriveIKEKeys(ni, nr, shared []byte, initiatorSPI, responderSPI uint64) ikeKeys {
	return deriveIKEKeysWithSuite(defaultIKESuite(), ni, nr, shared, initiatorSPI, responderSPI)
}

func deriveIKEKeysWithSuite(suite ikeSuite, ni, nr, shared []byte, initiatorSPI, responderSPI uint64) ikeKeys {
	nonces := append(append([]byte(nil), ni...), nr...)
	skeyseed := prfWith(suite.prfID, nonces, shared)
	seed := append([]byte(nil), nonces...)
	var spis [16]byte
	binary.BigEndian.PutUint64(spis[:8], initiatorSPI)
	binary.BigEndian.PutUint64(spis[8:], responderSPI)
	seed = append(seed, spis[:]...)
	total := suite.prfLen + 2*suite.integKeyLen + 2*suite.encrKeyLen + 2*suite.prfLen
	material := prfPlusWith(suite.prfID, skeyseed, seed, total)
	take := func(length int) []byte {
		if length == 0 {
			return nil
		}
		value := append([]byte(nil), material[:length]...)
		material = material[length:]
		return value
	}
	return ikeKeys{
		skD:  take(suite.prfLen),
		skAI: take(suite.integKeyLen),
		skAR: take(suite.integKeyLen),
		skEI: take(suite.encrKeyLen),
		skER: take(suite.encrKeyLen),
		skPI: take(suite.prfLen),
		skPR: take(suite.prfLen),
	}
}

func (keys ikeKeys) encryptionKey(fromInitiator bool) []byte {
	if fromInitiator {
		return keys.skEI
	}
	return keys.skER
}

func (keys ikeKeys) integrityKey(fromInitiator bool) []byte {
	if fromInitiator {
		return keys.skAI
	}
	return keys.skAR
}

func encryptMessage(h ikeHeader, inner []payload, keys ikeKeys, fromInitiator bool) ([]byte, error) {
	return encryptMessageWithSuite(h, inner, keys, defaultIKESuite(), fromInitiator)
}

func encryptMessageWithSuite(h ikeHeader, inner []payload, keys ikeKeys, suite ikeSuite, fromInitiator bool) ([]byte, error) {
	first, plaintext, err := marshalPayloads(inner)
	if err != nil {
		return nil, err
	}
	return encryptRawPlaintextWithSuite(h, first, plaintext, keys, suite, fromInitiator)
}

func padPlaintext(plaintext []byte, align int) []byte {
	paddingLength := (align - (len(plaintext)+1)%align) % align
	padded := make([]byte, len(plaintext), len(plaintext)+paddingLength+1)
	copy(padded, plaintext)
	for index := 0; index < paddingLength; index++ {
		padded = append(padded, byte(index+1))
	}
	return append(padded, byte(paddingLength))
}

func encryptSKBody(rawHdr []byte, plaintext []byte, encKey, integKey []byte, suite ikeSuite) ([]byte, error) {
	if suite.aead {
		if len(encKey) != 32+aeadSaltLen {
			return nil, errors.New("invalid AES-GCM IKE key length")
		}
		block, err := aes.NewCipher(encKey[:32])
		if err != nil {
			return nil, err
		}
		aead, err := cipher.NewGCM(block)
		if err != nil {
			return nil, err
		}
		iv, err := randomBytes(aeadExplicitIVLen)
		if err != nil {
			return nil, err
		}
		nonce := make([]byte, aeadSaltLen+aeadExplicitIVLen)
		copy(nonce[:aeadSaltLen], encKey[32:])
		copy(nonce[aeadSaltLen:], iv)
		sealed := aead.Seal(nil, nonce, plaintext, rawHdr)
		out := make([]byte, 0, len(rawHdr)+len(iv)+len(sealed))
		out = append(out, rawHdr...)
		out = append(out, iv...)
		out = append(out, sealed...)
		return out, nil
	}
	block, err := aes.NewCipher(encKey)
	if err != nil {
		return nil, err
	}
	iv, err := randomBytes(aes.BlockSize)
	if err != nil {
		return nil, err
	}
	ciphertext := make([]byte, len(plaintext))
	cipher.NewCBCEncrypter(block, iv).CryptBlocks(ciphertext, plaintext)
	out := make([]byte, 0, len(rawHdr)+len(iv)+len(ciphertext)+suite.icvLen)
	out = append(out, rawHdr...)
	out = append(out, iv...)
	out = append(out, ciphertext...)
	mac := hmac.New(integHashFunc(suite.integID), integKey)
	_, _ = mac.Write(out)
	return append(out, mac.Sum(nil)[:suite.icvLen]...), nil
}

func encryptRawPlaintext(h ikeHeader, firstPayload uint8, plaintext []byte, keys ikeKeys, fromInitiator bool) ([]byte, error) {
	return encryptRawPlaintextWithSuite(h, firstPayload, plaintext, keys, defaultIKESuite(), fromInitiator)
}

func encryptRawPlaintextWithSuite(h ikeHeader, firstPayload uint8, plaintext []byte, keys ikeKeys, suite ikeSuite, fromInitiator bool) ([]byte, error) {
	align := aes.BlockSize
	ivLen := aes.BlockSize
	if suite.aead {
		align = 4 // RFC 5282 §5.1
		ivLen = aeadExplicitIVLen
	}
	padded := padPlaintext(plaintext, align)
	skLength := 4 + ivLen + len(padded) + suite.icvLen
	h.nextPayload = payloadSK
	raw := marshalIKEHeader(h, ikeHeaderLen+skLength)
	skHeader := make([]byte, 4)
	skHeader[0] = firstPayload
	binary.BigEndian.PutUint16(skHeader[2:4], uint16(skLength))
	raw = append(raw, skHeader...)
	return encryptSKBody(raw, padded, keys.encryptionKey(fromInitiator), keys.integrityKey(fromInitiator), suite)
}

// encryptFragmentedPayloads splits inner payloads into RFC 7383 SKF messages when maxFragment > 0.
func encryptFragmentedPayloads(h ikeHeader, inner []payload, keys ikeKeys, fromInitiator bool, maxFragment int) ([][]byte, error) {
	return encryptFragmentedPayloadsWithSuite(h, inner, keys, defaultIKESuite(), fromInitiator, maxFragment)
}

func encryptFragmentedPayloadsWithSuite(h ikeHeader, inner []payload, keys ikeKeys, suite ikeSuite, fromInitiator bool, maxFragment int) ([][]byte, error) {
	first, plaintext, err := marshalPayloads(inner)
	if err != nil {
		return nil, err
	}
	if maxFragment <= 0 || len(plaintext) <= maxFragment {
		msg, err := encryptRawPlaintextWithSuite(h, first, plaintext, keys, suite, fromInitiator)
		if err != nil {
			return nil, err
		}
		return [][]byte{msg}, nil
	}
	var chunks [][]byte
	for offset := 0; offset < len(plaintext); offset += maxFragment {
		end := offset + maxFragment
		if end > len(plaintext) {
			end = len(plaintext)
		}
		chunks = append(chunks, plaintext[offset:end])
	}
	align := aes.BlockSize
	ivLen := aes.BlockSize
	if suite.aead {
		align = 4
		ivLen = aeadExplicitIVLen
	}
	total := uint16(len(chunks))
	encKey := keys.encryptionKey(fromInitiator)
	integKey := keys.integrityKey(fromInitiator)
	out := make([][]byte, 0, len(chunks))
	for idx, chunk := range chunks {
		fragNum := uint16(idx + 1)
		padded := padPlaintext(chunk, align)
		skfLen := 8 + ivLen + len(padded) + suite.icvLen
		fh := h
		fh.nextPayload = payloadSKF
		raw := marshalIKEHeader(fh, ikeHeaderLen+skfLen)
		skfHdr := make([]byte, 8)
		if fragNum == 1 {
			skfHdr[0] = first
		}
		binary.BigEndian.PutUint16(skfHdr[2:4], uint16(skfLen))
		binary.BigEndian.PutUint16(skfHdr[4:6], fragNum)
		binary.BigEndian.PutUint16(skfHdr[6:8], total)
		raw = append(raw, skfHdr...)
		msg, err := encryptSKBody(raw, padded, encKey, integKey, suite)
		if err != nil {
			return nil, err
		}
		out = append(out, msg)
	}
	return out, nil
}

func decryptSKRaw(raw []byte, keys ikeKeys, fromInitiator bool) (h ikeHeader, innerNext uint8, fragNum uint16, fragTotal uint16, plaintext []byte, err error) {
	return decryptSKRawWithSuite(raw, keys, defaultIKESuite(), fromInitiator)
}

func decryptSKRawWithSuite(raw []byte, keys ikeKeys, suite ikeSuite, fromInitiator bool) (h ikeHeader, innerNext uint8, fragNum uint16, fragTotal uint16, plaintext []byte, err error) {
	h, err = parseIKEHeader(raw)
	if err != nil {
		return ikeHeader{}, 0, 0, 0, nil, err
	}
	hdrExtra := 4
	if h.nextPayload == payloadSKF {
		hdrExtra = 8
	} else if h.nextPayload != payloadSK {
		return ikeHeader{}, 0, 0, 0, nil, errors.New("missing encrypted IKE payload")
	}
	minBody := aes.BlockSize + aes.BlockSize
	if suite.aead {
		minBody = aeadExplicitIVLen + 1
	}
	if len(raw) < ikeHeaderLen+hdrExtra+minBody+suite.icvLen {
		return ikeHeader{}, 0, 0, 0, nil, errors.New("truncated encrypted IKE payload")
	}
	skLength := int(binary.BigEndian.Uint16(raw[ikeHeaderLen+2 : ikeHeaderLen+4]))
	if skLength != len(raw)-ikeHeaderLen {
		return ikeHeader{}, 0, 0, 0, nil, errors.New("invalid encrypted payload length")
	}
	if h.nextPayload == payloadSKF {
		fragNum = binary.BigEndian.Uint16(raw[ikeHeaderLen+4 : ikeHeaderLen+6])
		fragTotal = binary.BigEndian.Uint16(raw[ikeHeaderLen+6 : ikeHeaderLen+8])
		if fragNum == 0 || fragTotal == 0 || fragNum > fragTotal || fragTotal > 64 {
			return ikeHeader{}, 0, 0, 0, nil, errors.New("invalid SKF fragment numbers")
		}
	}
	ivStart := ikeHeaderLen + hdrExtra
	var decrypted []byte
	if suite.aead {
		encKey := keys.encryptionKey(fromInitiator)
		if len(encKey) != 32+aeadSaltLen {
			return ikeHeader{}, 0, 0, 0, nil, errors.New("invalid AES-GCM IKE key length")
		}
		block, berr := aes.NewCipher(encKey[:32])
		if berr != nil {
			return ikeHeader{}, 0, 0, 0, nil, berr
		}
		aead, gerr := cipher.NewGCM(block)
		if gerr != nil {
			return ikeHeader{}, 0, 0, 0, nil, gerr
		}
		nonce := make([]byte, aeadSaltLen+aeadExplicitIVLen)
		copy(nonce[:aeadSaltLen], encKey[32:])
		copy(nonce[aeadSaltLen:], raw[ivStart:ivStart+aeadExplicitIVLen])
		aad := raw[:ivStart]
		sealed := raw[ivStart+aeadExplicitIVLen:]
		var oerr error
		decrypted, oerr = aead.Open(nil, nonce, sealed, aad)
		if oerr != nil {
			return ikeHeader{}, 0, 0, 0, nil, errors.New("IKE AEAD integrity check failed")
		}
	} else {
		messageEnd := len(raw) - suite.icvLen
		mac := hmac.New(integHashFunc(suite.integID), keys.integrityKey(fromInitiator))
		_, _ = mac.Write(raw[:messageEnd])
		if subtle.ConstantTimeCompare(mac.Sum(nil)[:suite.icvLen], raw[messageEnd:]) != 1 {
			return ikeHeader{}, 0, 0, 0, nil, errors.New("IKE integrity check failed")
		}
		iv := raw[ivStart : ivStart+aes.BlockSize]
		ciphertext := raw[ivStart+aes.BlockSize : messageEnd]
		if len(ciphertext) == 0 || len(ciphertext)%aes.BlockSize != 0 {
			return ikeHeader{}, 0, 0, 0, nil, errors.New("invalid IKE ciphertext length")
		}
		block, berr := aes.NewCipher(keys.encryptionKey(fromInitiator))
		if berr != nil {
			return ikeHeader{}, 0, 0, 0, nil, berr
		}
		decrypted = make([]byte, len(ciphertext))
		cipher.NewCBCDecrypter(block, iv).CryptBlocks(decrypted, ciphertext)
	}
	if len(decrypted) == 0 {
		return ikeHeader{}, 0, 0, 0, nil, errors.New("empty decrypted IKE payload")
	}
	paddingLength := int(decrypted[len(decrypted)-1])
	if paddingLength+1 > len(decrypted) {
		return ikeHeader{}, 0, 0, 0, nil, errors.New("invalid IKE padding")
	}
	return h, raw[ikeHeaderLen], fragNum, fragTotal, decrypted[:len(decrypted)-paddingLength-1], nil
}

func parseDecryptedPayloads(first uint8, plaintext []byte) ([]payload, error) {
	payloads, err := parsePayloads(first, plaintext)
	if err != nil {
		return nil, err
	}
	for _, item := range payloads {
		if item.critical && !knownPayload(item.typeID) {
			return nil, fmt.Errorf("unsupported critical payload %d", item.typeID)
		}
	}
	return payloads, nil
}

func decryptMessage(raw []byte, keys ikeKeys, fromInitiator bool) (ikeHeader, []payload, error) {
	return decryptMessageWithSuite(raw, keys, defaultIKESuite(), fromInitiator)
}

func decryptMessageWithSuite(raw []byte, keys ikeKeys, suite ikeSuite, fromInitiator bool) (ikeHeader, []payload, error) {
	h, innerNext, _, _, plaintext, err := decryptSKRawWithSuite(raw, keys, suite, fromInitiator)
	if err != nil {
		return ikeHeader{}, nil, err
	}
	payloads, err := parseDecryptedPayloads(innerNext, plaintext)
	if err != nil {
		return ikeHeader{}, nil, err
	}
	return h, payloads, nil
}

type skfCollector struct {
	mu        syncKeyedFragments
}

type syncKeyedFragments struct {
	messageID uint32
	total     uint16
	firstNext uint8
	parts     map[uint16][]byte
}

func (c *skfCollector) push(h ikeHeader, innerNext uint8, num, total uint16, part []byte) (uint8, []byte, bool) {
	if c.mu.total != total || c.mu.messageID != h.messageID || c.mu.parts == nil {
		c.mu = syncKeyedFragments{
			messageID: h.messageID,
			total:     total,
			parts:     make(map[uint16][]byte, total),
		}
	}
	if num == 1 {
		c.mu.firstNext = innerNext
	}
	c.mu.parts[num] = append([]byte(nil), part...)
	if uint16(len(c.mu.parts)) < c.mu.total {
		return 0, nil, false
	}
	var assembled []byte
	for i := uint16(1); i <= c.mu.total; i++ {
		chunk, ok := c.mu.parts[i]
		if !ok {
			return 0, nil, false
		}
		assembled = append(assembled, chunk...)
	}
	next := c.mu.firstNext
	c.mu = syncKeyedFragments{}
	return next, assembled, true
}

func knownPayload(kind uint8) bool {
	switch kind {
	case payloadSA, payloadKE, payloadIDi, payloadIDr, payloadCERT, payloadCERTReq,
		payloadAUTH, payloadNonce, payloadNotify, payloadDelete, payloadTSi,
		payloadTSr, payloadCP, payloadEAP:
		return true
	default:
		return false
	}
}

func signedOctets(initMessage, peerNonce, skP, idBody []byte) []byte {
	return signedOctetsWithPRF(prfHMACSHA256, initMessage, peerNonce, skP, idBody)
}

func signedOctetsWithPRF(prfID uint16, initMessage, peerNonce, skP, idBody []byte) []byte {
	idHash := prfWith(prfID, skP, idBody)
	signed := make([]byte, 0, len(initMessage)+len(peerNonce)+len(idHash))
	signed = append(signed, initMessage...)
	signed = append(signed, peerNonce...)
	signed = append(signed, idHash...)
	return signed
}

func authenticationValue(secret, initMessage, peerNonce, skP, idBody []byte) []byte {
	return authenticationValueWithPRF(prfHMACSHA256, secret, initMessage, peerNonce, skP, idBody)
}

func authenticationValueWithPRF(prfID uint16, secret, initMessage, peerNonce, skP, idBody []byte) []byte {
	key := prfWith(prfID, secret, []byte("Key Pad for IKEv2"))
	return prfWith(prfID, key, signedOctetsWithPRF(prfID, initMessage, peerNonce, skP, idBody))
}

func secretEqual(left, right []byte) bool {
	return subtle.ConstantTimeCompare(left, right) == 1
}

func natDetectionHash(initiatorSPI, responderSPI uint64, ip net.IP, port int) []byte {
	value := make([]byte, 0, 16+net.IPv4len+2)
	var spis [16]byte
	binary.BigEndian.PutUint64(spis[:8], initiatorSPI)
	binary.BigEndian.PutUint64(spis[8:], responderSPI)
	value = append(value, spis[:]...)
	value = append(value, ip.To4()...)
	var encodedPort [2]byte
	binary.BigEndian.PutUint16(encodedPort[:], uint16(port))
	value = append(value, encodedPort[:]...)
	digest := sha1.Sum(value)
	return digest[:]
}

func detectsNAT(payloads []payload, source, destination []byte) bool {
	sourceMatched, destinationMatched := false, false
	sourceSeen, destinationSeen := false, false
	for _, item := range payloads {
		kind, data, ok := notifyType(item)
		if !ok {
			continue
		}
		switch kind {
		case notifyNATSource:
			sourceSeen = true
			sourceMatched = sourceMatched || hmac.Equal(data, source)
		case notifyNATDestination:
			destinationSeen = true
			destinationMatched = destinationMatched || hmac.Equal(data, destination)
		}
	}
	return (sourceSeen && !sourceMatched) || (destinationSeen && !destinationMatched)
}

type espKeyMaterial struct {
	i2rEncryption, i2rIntegrity []byte
	r2iEncryption, r2iIntegrity []byte
}

func deriveESPKeys(keys ikeKeys, ni, nr []byte) espKeyMaterial {
	return deriveESPKeysWithSuite(keys, prfHMACSHA256, defaultESPSuite(), nil, ni, nr)
}

func deriveESPKeysWithSuite(keys ikeKeys, prfID uint16, suite espSuite, dhShared, ni, nr []byte) espKeyMaterial {
	seed := make([]byte, 0, len(dhShared)+len(ni)+len(nr))
	seed = append(seed, dhShared...)
	seed = append(seed, ni...)
	seed = append(seed, nr...)
	material := prfPlusWith(prfID, keys.skD, seed, 2*(suite.encrKeyLen+suite.integKeyLen))
	take := func(length int) []byte {
		if length == 0 {
			return nil
		}
		value := append([]byte(nil), material[:length]...)
		material = material[length:]
		return value
	}
	return espKeyMaterial{
		i2rEncryption: take(suite.encrKeyLen), i2rIntegrity: take(suite.integKeyLen),
		r2iEncryption: take(suite.encrKeyLen), r2iIntegrity: take(suite.integKeyLen),
	}
}
