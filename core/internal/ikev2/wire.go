package ikev2

import (
	"bytes"
	"encoding/binary"
	"errors"
	"fmt"
	"net"
	"strings"
)

const (
	ikeHeaderLen = 28
	ikeVersion   = 0x20

	payloadNone    = 0
	payloadSA      = 33
	payloadKE      = 34
	payloadIDi     = 35
	payloadIDr     = 36
	payloadCERT    = 37
	payloadCERTReq = 38
	payloadAUTH    = 39
	payloadNonce   = 40
	payloadNotify  = 41
	payloadDelete  = 42
	payloadTSi     = 44
	payloadTSr     = 45
	payloadSK      = 46
	payloadCP      = 47
	payloadEAP     = 48
	payloadSKF     = 53 // RFC 7383 Encrypted and Authenticated Fragment

	exchangeIKEInit     = 34
	exchangeIKEAuth     = 35
	exchangeCreateChild = 36
	exchangeInformation = 37

	flagInitiator = 0x08
	flagVersion   = 0x10
	flagResponse  = 0x20

	protocolIKE = 1
	protocolESP = 3

	transformEncryption = 1
	transformPRF        = 2
	transformIntegrity  = 3
	transformDH         = 4
	transformESN        = 5

	encrAESCBC          = 12
	encrAESGCM16        = 20
	prfHMACSHA256       = 5
	prfHMACSHA384       = 6
	prfHMACSHA512       = 7
	integNone           = 0
	integHMACSHA256_128 = 12
	integHMACSHA384_192 = 13
	integHMACSHA512_256 = 14
	dhMODP1024          = 2
	dhMODP2048          = 14
	dhMODP3072          = 15
	dhMODP4096          = 16
	dhECP256            = 19
	dhECP384            = 20
	esnDisabled         = 0

	notifyNoProposalChosen        = 14
	notifyInvalidKE               = 17
	notifyAuthenticationFailed    = 24
	notifyNoAdditionalSAs         = 35
	notifyInternalAddressFail     = 36
	notifyTSUnacceptable          = 38
	notifyNATSource               = 16388
	notifyNATDestination          = 16389
	notifyCookie                  = 16390
	notifyRekeySA                 = 16393
	notifyRedirect                = 16406
	notifyFragmentationSupported  = 16430
	notifySignatureHashAlgorithms = 16431

	hashAlgSHA256 = 2
	hashAlgSHA384 = 3
	hashAlgSHA512 = 4

	authRSASignature     = 1
	authSharedKey        = 2
	authDigitalSignature = 14 // RFC 7427

	idIPv4   = 1
	idFQDN   = 2
	idRFC822 = 3
	idKeyID  = 11
	tsIPv4   = 7
	tsIPv6   = 8

	cfgRequest = 1
	cfgReply   = 2
	cfgIPv4    = 1
	cfgNetmask = 2
	cfgDNS     = 3
	cfgSubnet  = 13
)

type ikeHeader struct {
	initiatorSPI uint64
	responderSPI uint64
	nextPayload  uint8
	version      uint8
	exchange     uint8
	flags        uint8
	messageID    uint32
	length       uint32
}

func parseIKEHeader(raw []byte) (ikeHeader, error) {
	if len(raw) < ikeHeaderLen {
		return ikeHeader{}, errors.New("IKE header is truncated")
	}
	h := ikeHeader{
		initiatorSPI: binary.BigEndian.Uint64(raw[0:8]),
		responderSPI: binary.BigEndian.Uint64(raw[8:16]),
		nextPayload:  raw[16],
		version:      raw[17],
		exchange:     raw[18],
		flags:        raw[19],
		messageID:    binary.BigEndian.Uint32(raw[20:24]),
		length:       binary.BigEndian.Uint32(raw[24:28]),
	}
	if h.version>>4 != 2 {
		return ikeHeader{}, fmt.Errorf("unsupported IKE major version %d", h.version>>4)
	}
	if h.length != uint32(len(raw)) {
		return ikeHeader{}, errors.New("IKE message length does not match datagram")
	}
	if h.initiatorSPI == 0 {
		return ikeHeader{}, errors.New("zero initiator SPI")
	}
	return h, nil
}

func marshalIKEHeader(h ikeHeader, length int) []byte {
	raw := make([]byte, ikeHeaderLen)
	binary.BigEndian.PutUint64(raw[0:8], h.initiatorSPI)
	binary.BigEndian.PutUint64(raw[8:16], h.responderSPI)
	raw[16], raw[17], raw[18], raw[19] = h.nextPayload, ikeVersion, h.exchange, h.flags
	binary.BigEndian.PutUint32(raw[20:24], h.messageID)
	binary.BigEndian.PutUint32(raw[24:28], uint32(length))
	return raw
}

type payload struct {
	typeID   uint8
	critical bool
	data     []byte
}

func marshalMessage(h ikeHeader, payloads []payload) ([]byte, error) {
	next, encoded, err := marshalPayloads(payloads)
	if err != nil {
		return nil, err
	}
	h.nextPayload = next
	raw := marshalIKEHeader(h, ikeHeaderLen+len(encoded))
	return append(raw, encoded...), nil
}

func marshalPayloads(payloads []payload) (uint8, []byte, error) {
	if len(payloads) == 0 {
		return payloadNone, nil, nil
	}
	var out []byte
	for index, item := range payloads {
		length := 4 + len(item.data)
		if length > 65535 {
			return 0, nil, fmt.Errorf("IKE payload %d exceeds maximum length", item.typeID)
		}
		header := make([]byte, 4)
		if index+1 < len(payloads) {
			header[0] = payloads[index+1].typeID
		}
		if item.critical {
			header[1] = 0x80
		}
		binary.BigEndian.PutUint16(header[2:4], uint16(length))
		out = append(out, header...)
		out = append(out, item.data...)
	}
	return payloads[0].typeID, out, nil
}

func parseMessagePayloads(raw []byte, h ikeHeader) ([]payload, error) {
	return parsePayloads(h.nextPayload, raw[ikeHeaderLen:])
}

func parsePayloads(first uint8, raw []byte) ([]payload, error) {
	var out []payload
	next := first
	for next != payloadNone {
		if len(raw) < 4 {
			return nil, errors.New("truncated IKE generic payload header")
		}
		length := int(binary.BigEndian.Uint16(raw[2:4]))
		if length < 4 || length > len(raw) {
			return nil, errors.New("invalid IKE payload length")
		}
		out = append(out, payload{
			typeID:   next,
			critical: raw[1]&0x80 != 0,
			data:     append([]byte(nil), raw[4:length]...),
		})
		next = raw[0]
		raw = raw[length:]
	}
	if len(raw) != 0 {
		return nil, errors.New("trailing bytes after final IKE payload")
	}
	return out, nil
}

func firstPayload(payloads []payload, kind uint8) (payload, bool) {
	for _, item := range payloads {
		if item.typeID == kind {
			return item, true
		}
	}
	return payload{}, false
}

type identity struct {
	typeID uint8
	data   []byte
}

func parseIdentity(value string) (identity, error) {
	value = strings.TrimSpace(value)
	if value == "" {
		return identity{}, errors.New("empty identity")
	}
	switch {
	case strings.HasPrefix(value, "ipv4:"):
		ip := net.ParseIP(strings.TrimPrefix(value, "ipv4:")).To4()
		if ip == nil {
			return identity{}, errors.New("invalid ipv4 identity")
		}
		return identity{typeID: idIPv4, data: append([]byte(nil), ip...)}, nil
	case strings.HasPrefix(value, "email:"):
		email := strings.TrimPrefix(value, "email:")
		if email == "" {
			return identity{}, errors.New("empty email identity")
		}
		return identity{typeID: idRFC822, data: []byte(email)}, nil
	case strings.HasPrefix(value, "fqdn:"):
		fqdn := strings.TrimPrefix(value, "fqdn:")
		if fqdn == "" {
			return identity{}, errors.New("empty fqdn identity")
		}
		return identity{typeID: idFQDN, data: []byte(fqdn)}, nil
	case strings.HasPrefix(value, "keyid:"):
		key := strings.TrimPrefix(value, "keyid:")
		if key == "" {
			return identity{}, errors.New("empty keyid identity")
		}
		return identity{typeID: idKeyID, data: []byte(key)}, nil
	}
	if ip := net.ParseIP(value).To4(); ip != nil {
		return identity{typeID: idIPv4, data: append([]byte(nil), ip...)}, nil
	}
	if strings.Contains(value, "@") {
		return identity{typeID: idRFC822, data: []byte(value)}, nil
	}
	return identity{typeID: idFQDN, data: []byte(value)}, nil
}

func decodeIdentity(data []byte) (identity, error) {
	if len(data) < 4 {
		return identity{}, errors.New("identity payload is truncated")
	}
	id := identity{typeID: data[0], data: append([]byte(nil), data[4:]...)}
	switch id.typeID {
	case idIPv4:
		if len(id.data) != net.IPv4len {
			return identity{}, errors.New("invalid IPv4 identity")
		}
	case idFQDN, idRFC822, idKeyID:
		if len(id.data) == 0 {
			return identity{}, errors.New("empty identity value")
		}
	default:
		return identity{}, fmt.Errorf("unsupported identity type %d", id.typeID)
	}
	return id, nil
}

func (id identity) body() []byte {
	return append([]byte{id.typeID, 0, 0, 0}, id.data...)
}

func (id identity) key() string {
	if id.typeID == idIPv4 {
		return fmt.Sprintf("%d:%s", id.typeID, net.IP(id.data).String())
	}
	return fmt.Sprintf("%d:%s", id.typeID, id.data)
}

func (id identity) stringValue() string {
	if id.typeID == idIPv4 && len(id.data) == 4 {
		return net.IP(id.data).String()
	}
	return string(id.data)
}

func (id identity) equal(other identity) bool {
	return id.typeID == other.typeID && bytes.Equal(id.data, other.data)
}

type transform struct {
	typeID uint8
	id     uint16
	keyLen uint16
}

type ikeSuite struct {
	encrID      uint16
	encrKeyLen  int // 32 for AES-256-CBC, 36 (32 key + 4 salt) for AES-256-GCM-16
	aead        bool
	prfID       uint16
	prfLen      int // 32, 48, 64
	integID     uint16
	integKeyLen int // 0 for AEAD, 32/48/64 for HMAC
	icvLen      int // 16, 24, 32
	dhGroup     uint16
}

type espSuite struct {
	encrID      uint16
	encrKeyLen  int
	aead        bool
	integID     uint16
	integKeyLen int
	icvLen      int
}

func defaultIKESuite() ikeSuite {
	return ikeSuite{
		encrID:      encrAESCBC,
		encrKeyLen:  32,
		aead:        false,
		prfID:       prfHMACSHA256,
		prfLen:      32,
		integID:     integHMACSHA256_128,
		integKeyLen: 32,
		icvLen:      16,
		dhGroup:     dhECP256,
	}
}

func defaultESPSuite() espSuite {
	return espSuite{
		encrID:      encrAESCBC,
		encrKeyLen:  32,
		aead:        false,
		integID:     integHMACSHA256_128,
		integKeyLen: 32,
		icvLen:      16,
	}
}

func prfOutputLen(prfID uint16) (int, bool) {
	switch prfID {
	case prfHMACSHA256:
		return 32, true
	case prfHMACSHA384:
		return 48, true
	case prfHMACSHA512:
		return 64, true
	default:
		return 0, false
	}
}

func integParams(integID uint16) (keyLen, icvLen int, ok bool) {
	switch integID {
	case integHMACSHA256_128:
		return 32, 16, true
	case integHMACSHA384_192:
		return 48, 24, true
	case integHMACSHA512_256:
		return 64, 32, true
	default:
		return 0, 0, false
	}
}

func ikeProposalsPayload(groups ...uint16) payload {
	if len(groups) == 0 {
		groups = []uint16{dhECP256, dhECP384, dhMODP2048, dhMODP3072, dhMODP4096}
	}
	// Proposal 1: AES-256-GCM-16 (AEAD, no integrity transform per RFC 5282 / RFC 7296).
	p1 := []transform{
		{typeID: transformEncryption, id: encrAESGCM16, keyLen: 256},
		{typeID: transformPRF, id: prfHMACSHA256},
		{typeID: transformPRF, id: prfHMACSHA384},
		{typeID: transformPRF, id: prfHMACSHA512},
	}
	for _, group := range groups {
		p1 = append(p1, transform{typeID: transformDH, id: group})
	}
	// Proposal 2: AES-256-CBC + HMAC-SHA2-{256,384,512} fallback.
	p2 := []transform{
		{typeID: transformEncryption, id: encrAESCBC, keyLen: 256},
		{typeID: transformPRF, id: prfHMACSHA256},
		{typeID: transformPRF, id: prfHMACSHA384},
		{typeID: transformPRF, id: prfHMACSHA512},
		{typeID: transformIntegrity, id: integHMACSHA256_128},
		{typeID: transformIntegrity, id: integHMACSHA384_192},
		{typeID: transformIntegrity, id: integHMACSHA512_256},
	}
	for _, group := range groups {
		p2 = append(p2, transform{typeID: transformDH, id: group})
	}
	all := encodeProposal(1, protocolIKE, nil, p1, true)
	all = append(all, encodeProposal(2, protocolIKE, nil, p2, false)...)
	return payload{typeID: payloadSA, data: all}
}

func ikeSelectedProposalPayload(suite ikeSuite) payload {
	transforms := []transform{
		{typeID: transformEncryption, id: suite.encrID, keyLen: 256},
		{typeID: transformPRF, id: suite.prfID},
	}
	if !suite.aead {
		transforms = append(transforms, transform{typeID: transformIntegrity, id: suite.integID})
	}
	transforms = append(transforms, transform{typeID: transformDH, id: suite.dhGroup})
	return payload{
		typeID: payloadSA,
		data:   encodeProposal(1, protocolIKE, nil, transforms, false),
	}
}

func espProposal(spi uint32) payload {
	var value [4]byte
	binary.BigEndian.PutUint32(value[:], spi)
	p1 := []transform{
		{typeID: transformEncryption, id: encrAESGCM16, keyLen: 256},
		{typeID: transformESN, id: esnDisabled},
	}
	p2 := []transform{
		{typeID: transformEncryption, id: encrAESCBC, keyLen: 256},
		{typeID: transformIntegrity, id: integHMACSHA256_128},
		{typeID: transformIntegrity, id: integHMACSHA384_192},
		{typeID: transformIntegrity, id: integHMACSHA512_256},
		{typeID: transformESN, id: esnDisabled},
	}
	all := encodeProposal(1, protocolESP, value[:], p1, true)
	all = append(all, encodeProposal(2, protocolESP, value[:], p2, false)...)
	return payload{typeID: payloadSA, data: all}
}

func espSelectedProposal(spi uint32, suite espSuite, dhGroup ...uint16) payload {
	var value [4]byte
	binary.BigEndian.PutUint32(value[:], spi)
	transforms := []transform{
		{typeID: transformEncryption, id: suite.encrID, keyLen: 256},
	}
	if !suite.aead {
		transforms = append(transforms, transform{typeID: transformIntegrity, id: suite.integID})
	}
	if len(dhGroup) > 0 && dhGroup[0] != 0 {
		transforms = append(transforms, transform{typeID: transformDH, id: dhGroup[0]})
	}
	transforms = append(transforms, transform{typeID: transformESN, id: esnDisabled})
	return payload{
		typeID: payloadSA,
		data:   encodeProposal(1, protocolESP, value[:], transforms, false),
	}
}

func encodeProposal(num, protocol uint8, spi []byte, transforms []transform, more bool) []byte {
	proposal := make([]byte, 8, 8+len(spi)+12*len(transforms))
	if more {
		proposal[0] = 2
	}
	proposal[4], proposal[5], proposal[6], proposal[7] = num, protocol, uint8(len(spi)), uint8(len(transforms))
	proposal = append(proposal, spi...)
	for index, item := range transforms {
		length := 8
		if item.keyLen != 0 {
			length += 4
		}
		encoded := make([]byte, length)
		if index+1 < len(transforms) {
			encoded[0] = 3
		}
		binary.BigEndian.PutUint16(encoded[2:4], uint16(length))
		encoded[4] = item.typeID
		binary.BigEndian.PutUint16(encoded[6:8], item.id)
		if item.keyLen != 0 {
			binary.BigEndian.PutUint16(encoded[8:10], 0x800e)
			binary.BigEndian.PutUint16(encoded[10:12], item.keyLen)
		}
		proposal = append(proposal, encoded...)
	}
	binary.BigEndian.PutUint16(proposal[2:4], uint16(len(proposal)))
	return proposal
}

func selectProposal(data []byte, protocol uint8, allowedGroups ...uint16) ([]byte, uint16, bool) {
	if protocol == protocolIKE {
		suite, ok := selectIKESuite(data, allowedGroups...)
		return nil, suite.dhGroup, ok
	}
	spi, _, ok := selectESPSuite(data)
	return spi, 0, ok
}

func selectIKESuite(data []byte, allowedGroups ...uint16) (ikeSuite, bool) {
	return selectIKESuiteWithFilter(data, 0, 0, 0, allowedGroups...)
}

func selectIKESuiteWithFilter(data []byte, wantEncr, wantPRF, wantInteg uint16, allowedGroups ...uint16) (ikeSuite, bool) {
	for len(data) >= 8 {
		length := int(binary.BigEndian.Uint16(data[2:4]))
		if length < 8 || length > len(data) {
			return ikeSuite{}, false
		}
		proposal := data[:length]
		spiLen := int(proposal[6])
		if proposal[5] == protocolIKE && spiLen == 0 && 8 <= len(proposal) {
			if suite, ok := matchIKEProposal(proposal[8:], int(proposal[7]), wantEncr, wantPRF, wantInteg, allowedGroups); ok {
				return suite, true
			}
		}
		data = data[length:]
	}
	return ikeSuite{}, false
}

func selectESPSuite(data []byte) ([]byte, espSuite, bool) {
	for len(data) >= 8 {
		length := int(binary.BigEndian.Uint16(data[2:4]))
		if length < 8 || length > len(data) {
			return nil, espSuite{}, false
		}
		proposal := data[:length]
		spiLen := int(proposal[6])
		if proposal[5] == protocolESP && spiLen == 4 && 8+spiLen <= len(proposal) {
			if suite, ok := matchESPProposal(proposal[8+spiLen:], int(proposal[7])); ok {
				return append([]byte(nil), proposal[8:8+spiLen]...), suite, true
			}
		}
		data = data[length:]
	}
	return nil, espSuite{}, false
}

func matchIKEProposal(raw []byte, count int, wantEncr, wantPRF, wantInteg uint16, allowedGroups []uint16) (ikeSuite, bool) {
	var (
		hasEncr, hasPRF, hasInteg, hasDH bool
		hasNonZeroInteg                  bool
		suite                            ikeSuite
	)
	for index := 0; index < count; index++ {
		if len(raw) < 8 {
			return ikeSuite{}, false
		}
		length := int(binary.BigEndian.Uint16(raw[2:4]))
		if length < 8 || length > len(raw) {
			return ikeSuite{}, false
		}
		kind, id := raw[4], binary.BigEndian.Uint16(raw[6:8])
		switch kind {
		case transformEncryption:
			if wantEncr != 0 && id != wantEncr {
				break
			}
			if !hasEncr && (id == encrAESGCM16 || id == encrAESCBC) && hasKeyLength(raw[8:length], 256) {
				hasEncr = true
				suite.encrID = id
				if id == encrAESGCM16 {
					suite.aead = true
					suite.encrKeyLen = 36 // 32-byte AES-256 key + 4-byte salt
					suite.icvLen = 16
				} else {
					suite.aead = false
					suite.encrKeyLen = 32
				}
			}
		case transformPRF:
			if wantPRF != 0 && id != wantPRF {
				break
			}
			if length == 8 && !hasPRF {
				if pLen, ok := prfOutputLen(id); ok {
					hasPRF = true
					suite.prfID = id
					suite.prfLen = pLen
				}
			}
		case transformIntegrity:
			if length != 8 {
				break
			}
			if id == integNone {
				break
			}
			hasNonZeroInteg = true
			if wantInteg != 0 && id != wantInteg {
				break
			}
			if !hasInteg {
				if kLen, icvLen, ok := integParams(id); ok {
					hasInteg = true
					suite.integID = id
					suite.integKeyLen = kLen
					suite.icvLen = icvLen
				}
			}
		case transformDH:
			if length == 8 && !hasDH {
				for _, allowed := range allowedGroups {
					if id == allowed {
						hasDH = true
						suite.dhGroup = id
						break
					}
				}
			}
		default:
			// Ignore unknown non-IKE transforms inside a proposal per strict mismatch rejection.
			return ikeSuite{}, false
		}
		raw = raw[length:]
	}
	if len(raw) != 0 || !hasEncr || !hasPRF || !hasDH {
		return ikeSuite{}, false
	}
	if suite.aead {
		if hasNonZeroInteg {
			return ikeSuite{}, false
		}
		suite.integID = integNone
		suite.integKeyLen = 0
		suite.icvLen = 16
		return suite, true
	}
	if !hasInteg {
		return ikeSuite{}, false
	}
	return suite, true
}

func matchESPProposal(raw []byte, count int) (espSuite, bool) {
	var (
		hasEncr, hasInteg bool
		hasNonZeroInteg   bool
		esnAllowed        = true
		hasESN            bool
		suite             espSuite
	)
	for index := 0; index < count; index++ {
		if len(raw) < 8 {
			return espSuite{}, false
		}
		length := int(binary.BigEndian.Uint16(raw[2:4]))
		if length < 8 || length > len(raw) {
			return espSuite{}, false
		}
		kind, id := raw[4], binary.BigEndian.Uint16(raw[6:8])
		switch kind {
		case transformEncryption:
			if !hasEncr && (id == encrAESGCM16 || id == encrAESCBC) && hasKeyLength(raw[8:length], 256) {
				hasEncr = true
				suite.encrID = id
				if id == encrAESGCM16 {
					suite.aead = true
					suite.encrKeyLen = 36
					suite.icvLen = 16
				} else {
					suite.aead = false
					suite.encrKeyLen = 32
				}
			}
		case transformIntegrity:
			if length != 8 {
				break
			}
			if id == integNone {
				break
			}
			hasNonZeroInteg = true
			if !hasInteg {
				if kLen, icvLen, ok := integParams(id); ok {
					hasInteg = true
					suite.integID = id
					suite.integKeyLen = kLen
					suite.icvLen = icvLen
				}
			}
		case transformDH:
			// Optional PFS DH group in CREATE_CHILD_SA proposals; verified separately via KE payload.
		case transformESN:
			if length != 8 {
				return espSuite{}, false
			}
			if id == esnDisabled {
				hasESN = true
				esnAllowed = true
			} else if !hasESN {
				esnAllowed = false
			}
		default:
			return espSuite{}, false
		}
		raw = raw[length:]
	}
	if len(raw) != 0 || !hasEncr || !esnAllowed {
		return espSuite{}, false
	}
	if suite.aead {
		if hasNonZeroInteg {
			return espSuite{}, false
		}
		suite.integID = integNone
		suite.integKeyLen = 0
		suite.icvLen = 16
		return suite, true
	}
	if !hasInteg {
		return espSuite{}, false
	}
	return suite, true
}

func hasKeyLength(attributes []byte, want uint16) bool {
	for len(attributes) >= 4 {
		kind := binary.BigEndian.Uint16(attributes[0:2])
		if kind&0x8000 != 0 {
			if kind&0x7fff == 14 && binary.BigEndian.Uint16(attributes[2:4]) == want {
				return true
			}
			attributes = attributes[4:]
			continue
		}
		length := int(binary.BigEndian.Uint16(attributes[2:4]))
		if len(attributes) < 4+length {
			return false
		}
		attributes = attributes[4+length:]
	}
	return false
}

func keyExchangePayload(group uint16, public []byte) payload {
	data := make([]byte, 4, 4+len(public))
	binary.BigEndian.PutUint16(data[0:2], group)
	return payload{typeID: payloadKE, data: append(data, public...)}
}

func parseKeyExchange(data []byte, group uint16) ([]byte, error) {
	size := dhPublicSize(group)
	if size == 0 || len(data) != 4+size || binary.BigEndian.Uint16(data[:2]) != group {
		return nil, fmt.Errorf("invalid DH group %d key exchange", group)
	}
	return append([]byte(nil), data[4:]...), nil
}

func notifyPayload(kind uint16, data []byte) payload {
	body := make([]byte, 4, 4+len(data))
	binary.BigEndian.PutUint16(body[2:4], kind)
	return payload{typeID: payloadNotify, data: append(body, data...)}
}

func signatureHashAlgsPayload() payload {
	data := make([]byte, 6)
	binary.BigEndian.PutUint16(data[0:2], hashAlgSHA256)
	binary.BigEndian.PutUint16(data[2:4], hashAlgSHA384)
	binary.BigEndian.PutUint16(data[4:6], hashAlgSHA512)
	return notifyPayload(notifySignatureHashAlgorithms, data)
}

func notifyType(item payload) (uint16, []byte, bool) {
	if item.typeID != payloadNotify || len(item.data) < 4 {
		return 0, nil, false
	}
	spiLen := int(item.data[1])
	if len(item.data) < 4+spiLen {
		return 0, nil, false
	}
	return binary.BigEndian.Uint16(item.data[2:4]), item.data[4+spiLen:], true
}

func deleteIKEPayload() payload {
	return payload{typeID: payloadDelete, data: []byte{protocolIKE, 0, 0, 0}}
}

func authPayload(value []byte) payload {
	return payload{typeID: payloadAUTH, data: append([]byte{authSharedKey, 0, 0, 0}, value...)}
}

func rsaAuthPayload(value []byte) payload {
	return payload{typeID: payloadAUTH, data: append([]byte{authRSASignature, 0, 0, 0}, value...)}
}

func parseAuth(data []byte) ([]byte, error) {
	if len(data) < 5 || data[0] != authSharedKey {
		return nil, errors.New("unsupported authentication method")
	}
	return data[4:], nil
}

func parseSignatureAuth(data []byte) (method uint8, body []byte, err error) {
	if len(data) < 5 {
		return 0, nil, errors.New("truncated responder AUTH payload")
	}
	switch data[0] {
	case authRSASignature, authDigitalSignature:
		return data[0], data[4:], nil
	default:
		return 0, nil, fmt.Errorf("unsupported responder authentication method %d", data[0])
	}
}

func certificatePayload(der []byte) payload {
	return payload{typeID: payloadCERT, data: append([]byte{4}, der...)}
}

func eapPayload(packet []byte) payload {
	return payload{typeID: payloadEAP, data: append([]byte(nil), packet...)}
}

func trafficSelectorPayload(kind uint8, start, end net.IP) payload {
	body := make([]byte, 4, 20)
	body[0] = 1
	selector := make([]byte, 16)
	selector[0] = tsIPv4
	binary.BigEndian.PutUint16(selector[2:4], 16)
	binary.BigEndian.PutUint16(selector[6:8], 65535)
	copy(selector[8:12], start.To4())
	copy(selector[12:16], end.To4())
	return payload{typeID: kind, data: append(body, selector...)}
}

func parseIPv4Selectors(data []byte) ([][2]net.IP, error) {
	if len(data) < 4 {
		return nil, errors.New("traffic selector payload is truncated")
	}
	count := int(data[0])
	data = data[4:]
	result := make([][2]net.IP, 0, count)
	for index := 0; index < count; index++ {
		if len(data) < 4 {
			return nil, errors.New("truncated traffic selector header")
		}
		tsType := data[0]
		selLen := int(binary.BigEndian.Uint16(data[2:4]))
		if selLen < 8 || selLen > len(data) {
			return nil, errors.New("invalid traffic selector length")
		}
		if tsType == tsIPv6 {
			// Skip IPv6 selectors cleanly when responders return mixed IPv4+IPv6 TS lists.
			if selLen != 40 {
				return nil, errors.New("invalid IPv6 traffic selector length")
			}
			data = data[selLen:]
			continue
		}
		if tsType != tsIPv4 || data[1] != 0 || selLen != 16 ||
			binary.BigEndian.Uint16(data[4:6]) != 0 || binary.BigEndian.Uint16(data[6:8]) != 65535 {
			return nil, errors.New("unsupported traffic selector")
		}
		start := append(net.IP(nil), data[8:12]...)
		end := append(net.IP(nil), data[12:16]...)
		if binary.BigEndian.Uint32(start) > binary.BigEndian.Uint32(end) {
			return nil, errors.New("reversed traffic selector range")
		}
		result = append(result, [2]net.IP{start, end})
		data = data[16:]
	}
	if len(data) != 0 || len(result) == 0 {
		return nil, errors.New("invalid traffic selector list")
	}
	return result, nil
}

type configAttribute struct {
	typeID uint16
	value  []byte
}

func configPayload(kind uint8, attributes ...configAttribute) payload {
	body := []byte{kind, 0, 0, 0}
	for _, attribute := range attributes {
		header := make([]byte, 4)
		binary.BigEndian.PutUint16(header[:2], attribute.typeID)
		binary.BigEndian.PutUint16(header[2:4], uint16(len(attribute.value)))
		body = append(body, header...)
		body = append(body, attribute.value...)
	}
	return payload{typeID: payloadCP, data: body}
}

func parseConfig(data []byte) (uint8, []configAttribute, error) {
	if len(data) < 4 {
		return 0, nil, errors.New("configuration payload is truncated")
	}
	kind := data[0]
	data = data[4:]
	var attributes []configAttribute
	for len(data) != 0 {
		if len(data) < 4 {
			return 0, nil, errors.New("configuration attribute is truncated")
		}
		length := int(binary.BigEndian.Uint16(data[2:4]))
		if length > len(data)-4 {
			return 0, nil, errors.New("invalid configuration attribute length")
		}
		attributes = append(attributes, configAttribute{
			typeID: binary.BigEndian.Uint16(data[:2]) & 0x7fff,
			value:  append([]byte(nil), data[4:4+length]...),
		})
		data = data[4+length:]
	}
	return kind, attributes, nil
}

func containsConfigAttribute(attributes []configAttribute, kind uint16) bool {
	for _, attribute := range attributes {
		if attribute.typeID == kind {
			return true
		}
	}
	return false
}

// BuildProbeInit constructs a standards-compliant RFC 7296 IKE_SA_INIT probe
// carrying our supported cryptographic proposals, an ephemeral ECP-256 KE
// payload, and a 32-byte nonce so reachability probes match real handshakes.
func BuildProbeInit() ([]byte, error) {
	spi, err := randomUint64()
	if err != nil {
		return nil, err
	}
	_, pub, err := generateDHKey(dhECP256)
	if err != nil {
		return nil, err
	}
	nonce, err := randomBytes(32)
	if err != nil {
		return nil, err
	}
	groups := []uint16{dhECP256, dhECP384, dhMODP2048, dhMODP3072, dhMODP4096}
	return marshalMessage(ikeHeader{
		initiatorSPI: spi,
		exchange:     exchangeIKEInit,
		flags:        flagInitiator,
	}, []payload{
		ikeProposalsPayload(groups...),
		keyExchangePayload(dhECP256, pub),
		{typeID: payloadNonce, data: nonce},
	})
}

// ValidateProbeInitResponse verifies that resp is a valid RFC 7296 IKE_SA_INIT
// response matching req's Initiator SPI and either accepting a supported SA
// proposal or requesting a supported DH group via INVALID_KE_PAYLOAD. Error
// notifies such as NO_PROPOSAL_CHOSEN or INVALID_SYNTAX are rejected.
func ValidateProbeInitResponse(req, resp []byte) bool {
	reqHdr, err := parseIKEHeader(req)
	if err != nil {
		return false
	}
	if len(resp) >= 4 && binary.BigEndian.Uint32(resp[:4]) == 0 {
		resp = resp[4:]
	}
	respHdr, err := parseIKEHeader(resp)
	if err != nil {
		return false
	}
	if respHdr.initiatorSPI != reqHdr.initiatorSPI ||
		respHdr.exchange != exchangeIKEInit ||
		respHdr.flags&flagResponse == 0 ||
		respHdr.messageID != 0 {
		return false
	}
	payloads, err := parseMessagePayloads(resp, respHdr)
	if err != nil {
		return false
	}
	groups := []uint16{dhECP256, dhECP384, dhMODP2048, dhMODP3072, dhMODP4096}
	hasCookie := false
	for _, item := range payloads {
		kind, data, ok := notifyType(item)
		if !ok {
			continue
		}
		if kind == notifyCookie && len(data) > 0 {
			hasCookie = true
			continue
		}
		if kind >= 16384 {
			continue
		}
		if kind == notifyInvalidKE && len(data) >= 2 {
			preferred := binary.BigEndian.Uint16(data[:2])
			for _, g := range groups {
				if preferred == g {
					return true
				}
			}
		}
		return false
	}
	if hasCookie {
		return true
	}
	if respHdr.responderSPI == 0 {
		return false
	}
	sa, ok := firstPayload(payloads, payloadSA)
	if !ok {
		return false
	}
	_, ok = selectIKESuite(sa.data, groups...)
	return ok
}
