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
	prfHMACSHA256       = 5
	integHMACSHA256_128 = 12
	dhMODP1024          = 2
	dhMODP2048          = 14
	dhECP256            = 19
	esnDisabled         = 0

	notifyNoProposalChosen         = 14
	notifyInvalidKE                = 17
	notifyAuthenticationFailed     = 24
	notifyNoAdditionalSAs          = 35
	notifyInternalAddressFail      = 36
	notifyTSUnacceptable           = 38
	notifyNATSource                = 16388
	notifyNATDestination           = 16389
	notifyRedirect                 = 16406
	notifyFragmentationSupported   = 16430
	notifySignatureHashAlgorithms  = 16431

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

func ikeProposalsPayload(groups ...uint16) payload {
	var all []byte
	for idx, group := range groups {
		transforms := []transform{
			{typeID: transformEncryption, id: encrAESCBC, keyLen: 256},
			{typeID: transformPRF, id: prfHMACSHA256},
			{typeID: transformIntegrity, id: integHMACSHA256_128},
			{typeID: transformDH, id: group},
		}
		more := idx+1 < len(groups)
		all = append(all, encodeProposal(uint8(idx+1), protocolIKE, nil, transforms, more)...)
	}
	return payload{typeID: payloadSA, data: all}
}

func espProposal(spi uint32) payload {
	var value [4]byte
	binary.BigEndian.PutUint32(value[:], spi)
	return payload{
		typeID: payloadSA,
		data: encodeProposal(1, protocolESP, value[:], []transform{
			{typeID: transformEncryption, id: encrAESCBC, keyLen: 256},
			{typeID: transformIntegrity, id: integHMACSHA256_128},
			{typeID: transformESN, id: esnDisabled},
		}, false),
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
	for len(data) >= 8 {
		length := int(binary.BigEndian.Uint16(data[2:4]))
		if length < 8 || length > len(data) {
			return nil, 0, false
		}
		proposal := data[:length]
		spiLen := int(proposal[6])
		expectedSPILen := 0
		if protocol == protocolESP {
			expectedSPILen = 4
		}
		if proposal[5] == protocol && spiLen == expectedSPILen && 8+spiLen <= len(proposal) {
			if group, ok := proposalMatches(proposal[8+spiLen:], int(proposal[7]), protocol, allowedGroups); ok {
				return append([]byte(nil), proposal[8:8+spiLen]...), group, true
			}
		}
		data = data[length:]
	}
	return nil, 0, false
}

func proposalMatches(raw []byte, count int, protocol uint8, allowedGroups []uint16) (uint16, bool) {
	seen := make(map[uint8]bool)
	var chosenGroup uint16
	for index := 0; index < count; index++ {
		if len(raw) < 8 {
			return 0, false
		}
		length := int(binary.BigEndian.Uint16(raw[2:4]))
		if length < 8 || length > len(raw) {
			return 0, false
		}
		kind, id := raw[4], binary.BigEndian.Uint16(raw[6:8])
		switch kind {
		case transformEncryption:
			if id == encrAESCBC && hasKeyLength(raw[8:length], 256) {
				seen[kind] = true
			}
		case transformPRF:
			if protocol != protocolIKE {
				return 0, false
			}
			if id == prfHMACSHA256 && length == 8 {
				seen[kind] = true
			}
		case transformIntegrity:
			if id == integHMACSHA256_128 && length == 8 {
				seen[kind] = true
			}
		case transformDH:
			if protocol != protocolIKE {
				return 0, false
			}
			if length == 8 {
				for _, allowed := range allowedGroups {
					if id == allowed {
						seen[kind] = true
						chosenGroup = id
						break
					}
				}
			}
		case transformESN:
			if protocol != protocolESP {
				return 0, false
			}
			if id == esnDisabled && length == 8 {
				seen[kind] = true
			}
		default:
			return 0, false
		}
		raw = raw[length:]
	}
	if len(raw) != 0 {
		return 0, false
	}
	if protocol == protocolIKE {
		return chosenGroup, seen[transformEncryption] && seen[transformPRF] && seen[transformIntegrity] && seen[transformDH]
	}
	return 0, seen[transformEncryption] && seen[transformIntegrity]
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
		if len(data) < 16 || data[0] != tsIPv4 || data[1] != 0 ||
			binary.BigEndian.Uint16(data[2:4]) != 16 ||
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
