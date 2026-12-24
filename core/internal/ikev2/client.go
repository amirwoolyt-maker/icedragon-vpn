package ikev2

import (
	"context"
	"crypto/x509"
	"encoding/binary"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"sync"
	"time"
)

// Client connects to a remote IKEv2 responder in userspace using UDP sockets
// and produces a Session carrying raw IPv4 packets inside ESP.
type Client struct{ Config Config }

// NewClient constructs a new pure-Go IKEv2 initiator.
func NewClient(config Config) *Client { return &Client{Config: config} }

// Start performs IKE_SA_INIT, IKE_AUTH (+ EAP-MSCHAPv2 when Username is set),
// Child SA setup, and starts background ESP + NAT-T keepalive loops.
func (client *Client) Start(ctx context.Context) (*Session, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	settings, err := resolveClientSettings(ctx, client.Config)
	if err != nil {
		return nil, err
	}
	routeTarget := settings.ikeAddr
	if settings.directNATT {
		routeTarget = settings.nattAddr
	}
	var conn *net.UDPConn
	if client.Config.ListenUDP != nil {
		conn, err = client.Config.ListenUDP(routeTarget)
	} else {
		conn, err = net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4zero})
	}
	if err != nil {
		return nil, fmt.Errorf("ikev2: bind UDP: %w", err)
	}
	var localIP net.IP
	if client.Config.LocalIPv4 != nil {
		localIP, err = client.Config.LocalIPv4(routeTarget)
	} else if bound, ok := conn.LocalAddr().(*net.UDPAddr); ok && bound.IP.To4() != nil && !bound.IP.To4().IsUnspecified() {
		localIP = append(net.IP(nil), bound.IP.To4()...)
	} else {
		localIP, err = outboundIPv4(routeTarget)
	}
	if err != nil {
		if client.Config.ListenUDP != nil {
			// When a custom egress socket (e.g. Android VpnService.protect) is used,
			// fall back to 0.0.0.0 so NAT detection naturally enables UDP 4500 instead
			// of aborting on a TUN-only routing error.
			localIP = net.IPv4zero.To4()
		} else {
			_ = conn.Close()
			return nil, err
		}
	}
	transport := &clientTransport{
		settings: settings,
		conn:     conn,
		localIP:  localIP,
		ikeSuite: defaultIKESuite(),
		done:     make(chan error, 1),
	}
	closeOnError := true
	defer func() {
		if closeOnError {
			_ = transport.Close()
		}
	}()

	handshakeCtx, cancel := context.WithTimeout(ctx, settings.timeout)
	defer cancel()
	address, prefixBits, dnsServers, err := transport.handshake(handshakeCtx)
	if err != nil {
		return nil, fmt.Errorf("ikev2: handshake: %w", err)
	}
	assigned, ok := netip.AddrFromSlice(address)
	if !ok {
		return nil, errors.New("ikev2: responder assigned an invalid IPv4 address")
	}
	sess := newSession(
		netip.PrefixFrom(assigned.Unmap(), prefixBits),
		dnsServers,
		settings.mtu,
		func() error { return transport.Close() },
		transport.done,
	)
	transport.session = sess
	transport.start()
	closeOnError = false
	settings.logger.Printf("[ikev2] tunnel established: address=%s/%d dns=%v natt=%v", assigned, prefixBits, dnsServers, transport.natt)
	return sess, nil
}

type clientTransport struct {
	settings clientSettings
	conn     *net.UDPConn
	localIP  net.IP
	session  *Session

	initiatorSPI, responderSPI uint64
	ni, nr                     []byte
	ikeSuite                   ikeSuite
	keys                       ikeKeys
	espMu                      sync.RWMutex
	esp                        *espSA
	prevESP                    *espSA
	hasLastRekey               bool
	lastRekeyMsgID             uint32
	lastRekeyResp              []payload
	natt                       bool
	assigned                   net.IP
	remoteSelectors            [][2]net.IP
	skfIn                      skfCollector

	runContext    context.Context
	cancelRun     context.CancelFunc
	done          chan error
	closeOnce     sync.Once
	failOnce      sync.Once
	writeMu       sync.Mutex
	nextMessageID uint32
}

func (client *clientTransport) handshake(ctx context.Context) (net.IP, int, []net.IP, error) {
	groups := append([]uint16(nil), client.settings.proposedGroups...)
	if len(groups) == 0 {
		// Propose ECP-256 alone first so strongSwan accepts in 1 RTT instead of
		// replying INVALID_KE(pref_group=15) to mixed DH proposal lists.
		groups = []uint16{dhECP256}
	}
	activeGroup := groups[0]

	var (
		message1, message2 []byte
		from               *net.UDPAddr
		payloads2          []payload
		dh                 *dhKeyPair
		public             []byte
		spi                uint64
		cookie             []byte
		cookieRetries      int
		invalidKERetries   int
		proposalFallback   bool
		reuseInitMaterial  bool
	)

	// Up to 5 attempts: handles RFC 7296 §2.6 COOKIE challenge, INVALID_KE_PAYLOAD,
	// and a single fallback from ECP-256-only to the full DH group list.
	for attempt := 0; attempt < 5; attempt++ {
		if !reuseInitMaterial {
			var err error
			spi, err = randomUint64()
			if err != nil {
				return nil, 0, nil, err
			}
			client.initiatorSPI = spi
			dh, public, err = generateDHKey(activeGroup)
			if err != nil {
				return nil, 0, nil, err
			}
			client.ni, err = randomBytes(32)
			if err != nil {
				return nil, 0, nil, err
			}
		}
		reuseInitMaterial = false

		initRemote := client.settings.ikeAddr
		initNATT := client.settings.directNATT
		if initNATT {
			initRemote = client.settings.nattAddr
		}
		localPort := client.conn.LocalAddr().(*net.UDPAddr).Port
		natSourcePort := localPort
		if client.settings.forceEncapsulation {
			natSourcePort = 0
		}

		header := ikeHeader{
			initiatorSPI: spi,
			exchange:     exchangeIKEInit,
			flags:        flagInitiator,
		}
		initPayloads := make([]payload, 0, 8)
		if len(cookie) > 0 {
			// RFC 7296 §2.6: COOKIE MUST be the first payload in the retried IKE_SA_INIT.
			initPayloads = append(initPayloads, notifyPayload(notifyCookie, cookie))
		}
		initPayloads = append(initPayloads,
			ikeProposalsPayload(groups...),
			keyExchangePayload(activeGroup, public),
			payload{typeID: payloadNonce, data: client.ni},
			notifyPayload(notifyNATSource, natDetectionHash(spi, 0, client.localIP, natSourcePort)),
			notifyPayload(notifyNATDestination, natDetectionHash(spi, 0, initRemote.IP, initRemote.Port)),
			notifyPayload(notifyFragmentationSupported, nil),
			signatureHashAlgsPayload(),
		)
		var err error
		message1, err = marshalMessage(header, initPayloads)
		if err != nil {
			return nil, 0, nil, err
		}
		message2, from, err = client.exchangeInit(ctx, message1, initRemote, initNATT, 0)
		if err != nil {
			return nil, 0, nil, err
		}
		header2, err := parseIKEHeader(message2)
		if err != nil {
			return nil, 0, nil, err
		}
		if header2.initiatorSPI != spi || header2.flags&flagResponse == 0 {
			return nil, 0, nil, errors.New("invalid IKE_SA_INIT response header")
		}
		payloads2, err = parseMessagePayloads(message2, header2)
		if err != nil {
			return nil, 0, nil, err
		}

		if header2.responderSPI == 0 {
			if c, ok := initCookie(payloads2); ok && cookieRetries < 2 {
				cookieRetries++
				cookie = c
				reuseInitMaterial = true
				continue
			}
			if preferred, ok := invalidKEGroup(payloads2); ok && invalidKERetries < 2 && dhPublicSize(preferred) != 0 && preferred != activeGroup {
				invalidKERetries++
				activeGroup = preferred
				groups = []uint16{preferred}
				continue
			}
			if hasNoProposalChosen(payloads2) && !proposalFallback && len(groups) == 1 && groups[0] == dhECP256 {
				proposalFallback = true
				groups = []uint16{dhECP256, dhECP384, dhMODP2048, dhMODP3072, dhMODP4096}
				continue
			}
			return nil, 0, nil, errors.New("IKE_SA_INIT response has zero responder SPI")
		}
		if preferred, ok := invalidKEGroup(payloads2); ok && invalidKERetries < 2 && dhPublicSize(preferred) != 0 && preferred != activeGroup {
			invalidKERetries++
			activeGroup = preferred
			groups = []uint16{preferred}
			continue
		}
		if hasNoProposalChosen(payloads2) && !proposalFallback && len(groups) == 1 && groups[0] == dhECP256 {
			proposalFallback = true
			groups = []uint16{dhECP256, dhECP384, dhMODP2048, dhMODP3072, dhMODP4096}
			continue
		}
		if err := notifyError(payloads2); err != nil {
			return nil, 0, nil, err
		}
		client.responderSPI = header2.responderSPI
		break
	}
	if client.responderSPI == 0 {
		return nil, 0, nil, errors.New("IKE_SA_INIT failed to establish responder SPI")
	}

	sa, ok := firstPayload(payloads2, payloadSA)
	if !ok {
		return nil, 0, nil, errors.New("IKE_SA_INIT response omitted SA")
	}
	chosenSuite, ok := selectIKESuite(sa.data, groups...)
	if !ok {
		return nil, 0, nil, errors.New("responder selected an unsupported IKE proposal")
	}
	client.ikeSuite = chosenSuite
	ke, ok := firstPayload(payloads2, payloadKE)
	if !ok {
		return nil, 0, nil, errors.New("IKE_SA_INIT response omitted KE")
	}
	peerPublic, err := parseKeyExchange(ke.data, chosenSuite.dhGroup)
	if err != nil {
		return nil, 0, nil, err
	}
	nonce, ok := firstPayload(payloads2, payloadNonce)
	if !ok || len(nonce.data) < 16 {
		return nil, 0, nil, errors.New("IKE_SA_INIT response has no valid nonce")
	}
	client.nr = append([]byte(nil), nonce.data...)
	shared, err := dh.secret(peerPublic)
	if err != nil {
		return nil, 0, nil, err
	}
	client.keys = deriveIKEKeysWithSuite(chosenSuite, client.ni, client.nr, shared, client.initiatorSPI, client.responderSPI)
	localPort := client.conn.LocalAddr().(*net.UDPAddr).Port
	expectedSource := natDetectionHash(client.initiatorSPI, client.responderSPI, from.IP, from.Port)
	expectedDestination := natDetectionHash(client.initiatorSPI, client.responderSPI, client.localIP, localPort)
	client.natt = client.settings.directNATT || client.settings.forceEncapsulation || detectsNAT(payloads2, expectedSource, expectedDestination)
	remote := client.settings.ikeAddr
	if client.natt {
		remote = client.settings.nattAddr
	}
	if client.settings.username != "" {
		return client.handshakeEAP(ctx, message1, message2, remote)
	}
	client.nextMessageID = 2

	clientSPI, err := randomUint32()
	if err != nil {
		return nil, 0, nil, err
	}
	idBody := client.settings.localID.body()
	auth := authenticationValueWithPRF(client.ikeSuite.prfID, client.settings.psk, message1, client.nr, client.keys.skPI, idBody)
	allStart, allEnd := net.IPv4zero, net.IPv4bcast
	inner := []payload{
		{typeID: payloadIDi, data: idBody},
		authPayload(auth),
		configPayload(cfgRequest,
			configAttribute{typeID: cfgIPv4},
			configAttribute{typeID: cfgNetmask},
			configAttribute{typeID: cfgDNS},
		),
		espProposal(clientSPI),
		trafficSelectorPayload(payloadTSi, allStart, allEnd),
		trafficSelectorPayload(payloadTSr, allStart, allEnd),
	}
	_, inner4, err := client.exchangeAuth(ctx, remote, 1, inner)
	if err != nil {
		return nil, 0, nil, err
	}
	if err := notifyError(inner4); err != nil {
		return nil, 0, nil, err
	}
	idPayload, ok := firstPayload(inner4, payloadIDr)
	if !ok {
		return nil, 0, nil, errors.New("IKE_AUTH response omitted IDr")
	}
	remoteID, err := decodeIdentity(idPayload.data)
	if err != nil || !remoteID.equal(client.settings.remoteID) {
		return nil, 0, nil, errors.New("responder identity does not match RemoteID")
	}
	authPayloadValue, ok := firstPayload(inner4, payloadAUTH)
	if !ok {
		return nil, 0, nil, errors.New("IKE_AUTH response omitted AUTH")
	}
	receivedAuth, err := parseAuth(authPayloadValue.data)
	if err != nil {
		return nil, 0, nil, err
	}
	expectedAuth := authenticationValueWithPRF(client.ikeSuite.prfID, client.settings.psk, message2, client.ni, client.keys.skPR, idPayload.data)
	if !secretEqual(receivedAuth, expectedAuth) {
		return nil, 0, nil, errors.New("responder authentication failed")
	}
	return client.completeChild(inner4, clientSPI)
}

func invalidKEGroup(payloads []payload) (uint16, bool) {
	for _, item := range payloads {
		kind, data, ok := notifyType(item)
		if ok && kind == notifyInvalidKE && len(data) >= 2 {
			return binary.BigEndian.Uint16(data[:2]), true
		}
	}
	return 0, false
}

func initCookie(payloads []payload) ([]byte, bool) {
	for _, item := range payloads {
		kind, data, ok := notifyType(item)
		if ok && kind == notifyCookie && len(data) > 0 {
			return append([]byte(nil), data...), true
		}
	}
	return nil, false
}

func hasNoProposalChosen(payloads []payload) bool {
	for _, item := range payloads {
		kind, _, ok := notifyType(item)
		if ok && kind == notifyNoProposalChosen {
			return true
		}
	}
	return false
}

func (client *clientTransport) handshakeEAP(ctx context.Context, message1, message2 []byte, remote *net.UDPAddr) (net.IP, int, []net.IP, error) {
	clientSPI, err := randomUint32()
	if err != nil {
		return nil, 0, nil, err
	}
	idBody := client.settings.localID.body()
	allStart, allEnd := net.IPv4zero, net.IPv4bcast
	inner := []payload{
		{typeID: payloadIDi, data: idBody},
		configPayload(cfgRequest,
			configAttribute{typeID: cfgIPv4},
			configAttribute{typeID: cfgNetmask},
			configAttribute{typeID: cfgDNS},
		),
		espProposal(clientSPI),
		trafficSelectorPayload(payloadTSi, allStart, allEnd),
		trafficSelectorPayload(payloadTSr, allStart, allEnd),
	}
	messageID := uint32(1)
	_, responseInner, err := client.exchangeAuth(ctx, remote, messageID, inner)
	if err != nil {
		return nil, 0, nil, err
	}
	if err := notifyError(responseInner); err != nil {
		return nil, 0, nil, err
	}
	serverID, err := client.authenticateEAPResponder(responseInner, message2)
	if err != nil {
		return nil, 0, nil, err
	}
	eapItem, ok := firstPayload(responseInner, payloadEAP)
	if !ok {
		return nil, 0, nil, errors.New("IKE_AUTH response omitted EAP request")
	}
	state := eapClientState{username: client.settings.username, password: client.settings.password}
	eapValue := eapItem.data
	eapComplete := false
	for rounds := 0; rounds < 16; rounds++ {
		reply, complete, err := state.handle(eapValue)
		if err != nil {
			return nil, 0, nil, err
		}
		if complete {
			eapComplete = true
			break
		}
		messageID++
		_, responseInner, err = client.exchangeAuth(ctx, remote, messageID, []payload{eapPayload(reply)})
		if err != nil {
			return nil, 0, nil, err
		}
		if err := notifyError(responseInner); err != nil {
			return nil, 0, nil, err
		}
		eapItem, ok = firstPayload(responseInner, payloadEAP)
		if !ok {
			return nil, 0, nil, errors.New("IKE_AUTH response omitted the next EAP packet")
		}
		eapValue = eapItem.data
	}
	if !eapComplete || len(state.msk) != 64 {
		return nil, 0, nil, errors.New("EAP exchange did not complete within sixteen IKE_AUTH rounds")
	}

	messageID++
	initiatorAuth := authenticationValueWithPRF(client.ikeSuite.prfID, state.msk, message1, client.nr, client.keys.skPI, idBody)
	_, finalInner, err := client.exchangeAuth(ctx, remote, messageID, []payload{authPayload(initiatorAuth)})
	if err != nil {
		return nil, 0, nil, err
	}
	if err := notifyError(finalInner); err != nil {
		return nil, 0, nil, err
	}
	authItem, ok := firstPayload(finalInner, payloadAUTH)
	if !ok {
		return nil, 0, nil, errors.New("final IKE_AUTH response omitted AUTH")
	}
	responderAuth, err := parseAuth(authItem.data)
	if err != nil {
		return nil, 0, nil, err
	}
	expected := authenticationValueWithPRF(client.ikeSuite.prfID, state.msk, message2, client.ni, client.keys.skPR, serverID)
	if !secretEqual(responderAuth, expected) {
		return nil, 0, nil, errors.New("final EAP responder authentication failed")
	}
	client.nextMessageID = messageID + 1
	return client.completeChild(finalInner, clientSPI)
}

func (client *clientTransport) exchangeInit(ctx context.Context, request []byte, remote *net.UDPAddr, natt bool, messageID uint32) ([]byte, *net.UDPAddr, error) {
	delay := 500 * time.Millisecond
	buffer := make([]byte, 65535)
	for {
		if err := ctx.Err(); err != nil {
			return nil, nil, err
		}
		if err := client.send(request, remote, natt); err != nil {
			return nil, nil, err
		}
		deadline := time.Now().Add(delay)
		if contextDeadline, ok := ctx.Deadline(); ok && contextDeadline.Before(deadline) {
			deadline = contextDeadline
		}
		_ = client.conn.SetReadDeadline(deadline)
		for {
			n, from, err := client.conn.ReadFromUDP(buffer)
			if err != nil {
				if timeout, ok := err.(net.Error); ok && timeout.Timeout() {
					break
				}
				return nil, nil, err
			}
			if !from.IP.Equal(remote.IP) {
				continue
			}
			pkt := append([]byte(nil), buffer[:n]...)
			if natt && len(pkt) >= 4 && binary.BigEndian.Uint32(pkt[:4]) == 0 {
				pkt = pkt[4:]
			}
			header, err := parseIKEHeader(pkt)
			if err != nil || header.exchange != exchangeIKEInit || header.messageID != messageID || header.flags&flagResponse == 0 {
				continue
			}
			return pkt, from, nil
		}
		if delay < 4*time.Second {
			delay *= 2
		}
	}
}

func (client *clientTransport) exchangeAuth(ctx context.Context, remote *net.UDPAddr, messageID uint32, inner []payload) (ikeHeader, []payload, error) {
	request, err := encryptMessageWithSuite(ikeHeader{
		initiatorSPI: client.initiatorSPI,
		responderSPI: client.responderSPI,
		exchange:     exchangeIKEAuth,
		flags:        flagInitiator,
		messageID:    messageID,
	}, inner, client.keys, client.ikeSuite, true)
	if err != nil {
		return ikeHeader{}, nil, err
	}

	delay := 500 * time.Millisecond
	buffer := make([]byte, 65535)
	var collector skfCollector

	for {
		if err := ctx.Err(); err != nil {
			return ikeHeader{}, nil, err
		}
		if err := client.send(request, remote, client.natt); err != nil {
			return ikeHeader{}, nil, err
		}
		deadline := time.Now().Add(delay)
		if contextDeadline, ok := ctx.Deadline(); ok && contextDeadline.Before(deadline) {
			deadline = contextDeadline
		}
		_ = client.conn.SetReadDeadline(deadline)
		for {
			n, from, err := client.conn.ReadFromUDP(buffer)
			if err != nil {
				if timeout, ok := err.(net.Error); ok && timeout.Timeout() {
					break
				}
				return ikeHeader{}, nil, err
			}
			if !from.IP.Equal(remote.IP) {
				continue
			}
			pkt := append([]byte(nil), buffer[:n]...)
			if len(pkt) >= 4 && binary.BigEndian.Uint32(pkt[:4]) == 0 {
				pkt = pkt[4:]
			}
			h, innerNext, fragNum, fragTotal, plaintext, derr := decryptSKRawWithSuite(pkt, client.keys, client.ikeSuite, false)
			if derr != nil {
				continue
			}
			if h.initiatorSPI != client.initiatorSPI || h.responderSPI != client.responderSPI ||
				h.exchange != exchangeIKEAuth || h.messageID != messageID || h.flags&flagResponse == 0 {
				continue
			}
			if fragTotal > 0 {
				next, assembled, ready := collector.push(h, innerNext, fragNum, fragTotal, plaintext)
				if !ready {
					continue
				}
				decoded, perr := parseDecryptedPayloads(next, assembled)
				if perr != nil {
					return ikeHeader{}, nil, perr
				}
				return h, decoded, nil
			}
			decoded, perr := parseDecryptedPayloads(innerNext, plaintext)
			if perr != nil {
				return ikeHeader{}, nil, perr
			}
			return h, decoded, nil
		}
		if delay < 4*time.Second {
			delay *= 2
		}
	}
}

func (client *clientTransport) authenticateEAPResponder(inner []payload, message2 []byte) ([]byte, error) {
	idPayload, ok := firstPayload(inner, payloadIDr)
	if !ok {
		return nil, errors.New("EAP IKE_AUTH response omitted IDr")
	}
	remoteID, err := decodeIdentity(idPayload.data)
	if err != nil {
		return nil, fmt.Errorf("invalid responder IDr: %w", err)
	}
	certificates, err := certificatesFromPayloads(inner)
	if err != nil {
		return nil, err
	}
	if !client.settings.skipVerify {
		if err := verifyCertificateChain(certificates, client.settings.ca, client.settings.serverName); err != nil {
			return nil, err
		}
	}
	if !verifyResponderIdentity(remoteID, client.settings.remoteID, certificates[0], client.settings.skipVerify) {
		return nil, errors.New("responder identity does not match RemoteID or certificate SAN")
	}
	authItem, ok := firstPayload(inner, payloadAUTH)
	if !ok {
		return nil, errors.New("EAP IKE_AUTH response omitted responder AUTH")
	}
	method, sigBody, err := parseSignatureAuth(authItem.data)
	if err != nil {
		return nil, err
	}
	signed := signedOctetsWithPRF(client.ikeSuite.prfID, message2, client.ni, client.keys.skPR, idPayload.data)
	if err := verifyResponderSignature(certificates[0], method, signed, sigBody); err != nil {
		return nil, err
	}
	return append([]byte(nil), idPayload.data...), nil
}

func verifyResponderIdentity(got, want identity, leaf *x509.Certificate, skipVerify bool) bool {
	if got.equal(want) {
		return true
	}
	if leaf == nil {
		return false
	}
	// Verify the certificate against the EXPECTED responder identity (want), not the
	// attacker-supplied IDr payload (got).
	if want.typeID == idFQDN || want.typeID == idIPv4 {
		host := want.stringValue()
		if err := leaf.VerifyHostname(host); err == nil {
			return true
		}
	}
	// When skipVerify is explicitly enabled in unit tests with custom IDr, allow cert CN/SAN match.
	return skipVerify
}

func (client *clientTransport) completeChild(inner []payload, clientSPI uint32) (net.IP, int, []net.IP, error) {
	childSA, ok := firstPayload(inner, payloadSA)
	if !ok {
		return nil, 0, nil, errors.New("IKE_AUTH response omitted Child SA")
	}
	serverSPIBytes, chosenESP, ok := selectESPSuite(childSA.data)
	if !ok || len(serverSPIBytes) != 4 {
		return nil, 0, nil, errors.New("responder selected an unsupported ESP proposal")
	}
	serverSPI := binary.BigEndian.Uint32(serverSPIBytes)
	cp, ok := firstPayload(inner, payloadCP)
	if !ok {
		return nil, 0, nil, errors.New("IKE_AUTH response omitted address configuration")
	}
	assigned, prefixBits, dnsServers, err := parseAssignedIPv4(cp.data)
	if err != nil {
		return nil, 0, nil, err
	}
	selectedTSi, ok := firstPayload(inner, payloadTSi)
	if !ok {
		return nil, 0, nil, errors.New("IKE_AUTH response omitted TSi")
	}
	selectors, err := parseIPv4Selectors(selectedTSi.data)
	if err != nil || !selectorsContain(selectors, assigned) {
		return nil, 0, nil, errors.New("responder traffic selectors exclude the assigned address")
	}
	selectedTSr, ok := firstPayload(inner, payloadTSr)
	if !ok {
		return nil, 0, nil, errors.New("IKE_AUTH response omitted TSr")
	}
	remoteSelectors, err := parseIPv4Selectors(selectedTSr.data)
	if err != nil {
		return nil, 0, nil, fmt.Errorf("invalid responder traffic selector: %w", err)
	}
	client.assigned = assigned
	client.remoteSelectors = remoteSelectors
	material := deriveESPKeysWithSuite(client.keys, client.ikeSuite.prfID, chosenESP, nil, client.ni, client.nr)
	client.espMu.Lock()
	client.esp = newInitiatorESPWithSuite(serverSPI, clientSPI, chosenESP, material)
	client.prevESP = nil
	client.espMu.Unlock()
	_ = client.conn.SetReadDeadline(time.Time{})
	return assigned, prefixBits, dnsServers, nil
}

func (client *clientTransport) send(message []byte, remote *net.UDPAddr, natt bool) error {
	client.writeMu.Lock()
	defer client.writeMu.Unlock()
	if natt {
		message = append([]byte{0, 0, 0, 0}, message...)
	}
	_, err := client.conn.WriteToUDP(message, remote)
	return err
}

func (client *clientTransport) start() {
	client.runContext, client.cancelRun = context.WithCancel(context.Background())
	go client.receiveLoop()
	go client.packetLoop()
	if client.natt {
		go client.keepaliveLoop()
	}
}

func (client *clientTransport) receiveLoop() {
	buffer := make([]byte, 65535)
	for {
		n, from, err := client.conn.ReadFromUDP(buffer)
		if err != nil {
			if client.runContext.Err() == nil {
				client.fail(fmt.Errorf("ikev2: UDP receive: %w", err))
			}
			return
		}
		if !from.IP.Equal(client.settings.ikeAddr.IP) {
			continue
		}
		pkt := append([]byte(nil), buffer[:n]...)
		if len(pkt) == 1 && pkt[0] == 0xff {
			continue
		}
		if len(pkt) >= 4 && binary.BigEndian.Uint32(pkt[:4]) == 0 {
			client.handleIKE(pkt[4:], from, true)
			continue
		}
		if !client.natt && from.Port == client.settings.ikeAddr.Port {
			client.handleIKE(pkt, from, false)
			continue
		}
		client.handleESP(pkt)
	}
}

func (client *clientTransport) handleESP(value []byte) {
	if len(value) < 4 {
		return
	}
	spi := binary.BigEndian.Uint32(value[:4])
	client.espMu.RLock()
	sa := client.esp
	if sa != nil && sa.inbound.spi != spi && client.prevESP != nil && client.prevESP.inbound.spi == spi {
		sa = client.prevESP
	}
	client.espMu.RUnlock()
	if sa == nil {
		return
	}
	inner, err := sa.decapsulate(value)
	if err != nil || len(inner) < 20 || !net.IP(inner[16:20]).Equal(client.assigned) ||
		!selectorsContain(client.remoteSelectors, net.IP(inner[12:16])) {
		return
	}
	client.session.enqueueInbound(inner)
}

func (client *clientTransport) packetLoop() {
	for {
		inner, err := client.session.readOutbound(client.runContext)
		if err != nil {
			if client.runContext.Err() == nil {
				client.fail(fmt.Errorf("ikev2: packet loop: %w", err))
			}
			return
		}
		if len(inner) < 20 || !net.IP(inner[12:16]).Equal(client.assigned) ||
			!selectorsContain(client.remoteSelectors, net.IP(inner[16:20])) {
			continue
		}
		client.espMu.RLock()
		sa := client.esp
		client.espMu.RUnlock()
		if sa == nil {
			continue
		}
		value, err := sa.encapsulate(inner)
		if err != nil {
			client.fail(err)
			return
		}
		client.writeMu.Lock()
		if client.natt {
			_, err = client.conn.WriteToUDP(value, client.settings.nattAddr)
		} else {
			_, err = client.conn.WriteToUDP(value, client.settings.ikeAddr)
		}
		client.writeMu.Unlock()
		if err != nil {
			client.fail(fmt.Errorf("ikev2: send ESP: %w", err))
			return
		}
	}
}

func (client *clientTransport) handleIKE(raw []byte, from *net.UDPAddr, natt bool) {
	h, innerNext, fragNum, fragTotal, plaintext, err := decryptSKRawWithSuite(raw, client.keys, client.ikeSuite, false)
	if err != nil {
		return
	}
	if h.initiatorSPI != client.initiatorSPI || h.responderSPI != client.responderSPI || h.flags&flagResponse != 0 {
		return
	}
	var inner []payload
	if fragTotal > 0 {
		next, assembled, ready := client.skfIn.push(h, innerNext, fragNum, fragTotal, plaintext)
		if !ready {
			return
		}
		inner, err = parseDecryptedPayloads(next, assembled)
	} else {
		inner, err = parseDecryptedPayloads(innerNext, plaintext)
	}
	if err != nil {
		return
	}
	responseHeader := ikeHeader{
		initiatorSPI: client.initiatorSPI,
		responderSPI: client.responderSPI,
		exchange:     h.exchange,
		flags:        flagInitiator | flagResponse,
		messageID:    h.messageID,
	}
	var response []payload
	fatalDelete := false
	switch h.exchange {
	case exchangeInformation:
		response, fatalDelete = client.handleDelete(inner)
	case exchangeCreateChild:
		if client.hasLastRekey && h.messageID == client.lastRekeyMsgID {
			response = client.lastRekeyResp
		} else {
			response = client.handleRekeyChild(inner)
			if _, ok := firstPayload(response, payloadSA); ok {
				client.hasLastRekey = true
				client.lastRekeyMsgID = h.messageID
				client.lastRekeyResp = response
			}
		}
	default:
		return
	}
	message, err := encryptMessageWithSuite(responseHeader, response, client.keys, client.ikeSuite, true)
	if err == nil {
		_ = client.send(message, from, natt)
	}
	if fatalDelete {
		client.fail(nil)
	}
}

// handleDelete processes RFC 7296 §1.4.1 DELETE payloads inside INFORMATIONAL
// exchanges. Deleting a superseded ESP Child SA (prevESP) after rekeying must
// acknowledge the paired inbound SPI without tearing down the active tunnel.
func (client *clientTransport) handleDelete(inner []payload) ([]payload, bool) {
	var resp []payload
	fatal := false
	for _, item := range inner {
		if item.typeID != payloadDelete || len(item.data) < 4 {
			continue
		}
		protoID := item.data[0]
		spiSize := int(item.data[1])
		numSPIs := int(binary.BigEndian.Uint16(item.data[2:4]))
		if protoID == protocolIKE {
			fatal = true
			continue
		}
		if protoID != protocolESP || spiSize != 4 || len(item.data) < 4+numSPIs*4 {
			continue
		}
		var ackSPIs []byte
		client.espMu.Lock()
		for i := 0; i < numSPIs; i++ {
			off := 4 + i*4
			peerSPI := binary.BigEndian.Uint32(item.data[off : off+4])
			if client.prevESP != nil && peerSPI == client.prevESP.outbound.spi {
				var buf [4]byte
				binary.BigEndian.PutUint32(buf[:], client.prevESP.inbound.spi)
				ackSPIs = append(ackSPIs, buf[:]...)
				client.prevESP = nil
				client.settings.logger.Printf("[ikev2] deleted superseded Child SA: old_out_spi=%#x", peerSPI)
			} else if client.esp != nil && peerSPI == client.esp.outbound.spi {
				fatal = true
			}
		}
		client.espMu.Unlock()
		if len(ackSPIs) > 0 {
			hdr := make([]byte, 4+len(ackSPIs))
			hdr[0] = protocolESP
			hdr[1] = 4
			binary.BigEndian.PutUint16(hdr[2:4], uint16(len(ackSPIs)/4))
			copy(hdr[4:], ackSPIs)
			resp = append(resp, payload{typeID: payloadDelete, data: hdr})
		}
	}
	return resp, fatal
}

// handleRekeyChild processes responder-initiated CREATE_CHILD_SA Child SA rekey
// requests (RFC 7296 §1.3.3 & §2.17) so long-lived StrongSwan tunnels survive
// periodic ESP key rotation without dropping.
func (client *clientTransport) handleRekeyChild(inner []payload) []payload {
	client.espMu.RLock()
	curESP := client.esp
	prevESP := client.prevESP
	client.espMu.RUnlock()
	if curESP == nil {
		return []payload{notifyPayload(notifyNoAdditionalSAs, nil)}
	}
	var rekeyMatch bool
	for _, item := range inner {
		kind, _, ok := notifyType(item)
		if ok && kind == notifyRekeySA && len(item.data) >= 8 && item.data[0] == protocolESP && item.data[1] == 4 {
			oldSPI := binary.BigEndian.Uint32(item.data[4:8])
			if oldSPI == curESP.outbound.spi || (prevESP != nil && oldSPI == prevESP.outbound.spi) {
				rekeyMatch = true
				break
			}
		}
	}
	if !rekeyMatch {
		return []payload{notifyPayload(notifyNoAdditionalSAs, nil)}
	}
	childSA, ok := firstPayload(inner, payloadSA)
	if !ok {
		return []payload{notifyPayload(notifyNoProposalChosen, nil)}
	}
	peerSPIBytes, chosenESP, ok := selectESPSuite(childSA.data)
	if !ok || len(peerSPIBytes) != 4 {
		return []payload{notifyPayload(notifyNoProposalChosen, nil)}
	}
	peerSPI := binary.BigEndian.Uint32(peerSPIBytes)
	nonceItem, ok := firstPayload(inner, payloadNonce)
	if !ok || len(nonceItem.data) < 16 {
		return []payload{notifyPayload(notifyNoProposalChosen, nil)}
	}
	var dhShared []byte
	var keReply *payload
	var pfsGroup uint16
	if keItem, hasKE := firstPayload(inner, payloadKE); hasKE {
		if len(keItem.data) < 4 {
			return []payload{notifyPayload(notifyNoProposalChosen, nil)}
		}
		group := binary.BigEndian.Uint16(keItem.data[:2])
		if dhPublicSize(group) == 0 {
			var pref [2]byte
			binary.BigEndian.PutUint16(pref[:], client.ikeSuite.dhGroup)
			return []payload{notifyPayload(notifyInvalidKE, pref[:])}
		}
		peerPub, perr := parseKeyExchange(keItem.data, group)
		if perr != nil {
			return []payload{notifyPayload(notifyNoProposalChosen, nil)}
		}
		dh, ourPub, gerr := generateDHKey(group)
		if gerr != nil {
			return []payload{notifyPayload(notifyNoProposalChosen, nil)}
		}
		dhShared, perr = dh.secret(peerPub)
		if perr != nil {
			return []payload{notifyPayload(notifyNoProposalChosen, nil)}
		}
		pfsGroup = group
		kp := keyExchangePayload(group, ourPub)
		keReply = &kp
	}
	tsi := trafficSelectorPayload(payloadTSi, net.IPv4zero, net.IPv4bcast)
	if item, has := firstPayload(inner, payloadTSi); has {
		if _, err := parseIPv4Selectors(item.data); err != nil {
			return []payload{notifyPayload(notifyTSUnacceptable, nil)}
		}
		tsi = item
	}
	if client.assigned == nil {
		return []payload{notifyPayload(notifyTSUnacceptable, nil)}
	}
	tsr := trafficSelectorPayload(payloadTSr, client.assigned, client.assigned)
	if item, has := firstPayload(inner, payloadTSr); has {
		if selectors, err := parseIPv4Selectors(item.data); err != nil || !selectorsContain(selectors, client.assigned) {
			return []payload{notifyPayload(notifyTSUnacceptable, nil)}
		}
		tsr = item
	}
	ourSPI, err := randomUint32()
	if err != nil {
		return []payload{notifyPayload(notifyNoAdditionalSAs, nil)}
	}
	ourNonce, err := randomBytes(32)
	if err != nil {
		return []payload{notifyPayload(notifyNoAdditionalSAs, nil)}
	}
	// Peer initiated CREATE_CHILD_SA: peerNonce=Ni (i2r=inbound), ourNonce=Nr (r2i=outbound).
	material := deriveESPKeysWithSuite(client.keys, client.ikeSuite.prfID, chosenESP, dhShared, nonceItem.data, ourNonce)
	newSA := newResponderESPWithSuite(peerSPI, ourSPI, chosenESP, material)
	client.espMu.Lock()
	client.prevESP = client.esp
	client.esp = newSA
	client.espMu.Unlock()

	resp := []payload{
		espSelectedProposal(ourSPI, chosenESP, pfsGroup),
		{typeID: payloadNonce, data: ourNonce},
	}
	if keReply != nil {
		resp = append(resp, *keReply)
	}
	resp = append(resp, tsi, tsr)
	client.settings.logger.Printf("[ikev2] rekeyed Child SA: new_out_spi=%#x new_in_spi=%#x pfs=%v aead=%v", peerSPI, ourSPI, keReply != nil, chosenESP.aead)
	return resp
}

func (client *clientTransport) keepaliveLoop() {
	ticker := time.NewTicker(20 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-ticker.C:
			client.writeMu.Lock()
			_, _ = client.conn.WriteToUDP([]byte{0xff}, client.settings.nattAddr)
			client.writeMu.Unlock()
		case <-client.runContext.Done():
			return
		}
	}
}

func (client *clientTransport) Close() error {
	client.closeOnce.Do(func() {
		if client.cancelRun != nil {
			msgID := client.nextMessageID
			if msgID < 2 {
				msgID = 2
			}
			client.nextMessageID = msgID + 1
			header := ikeHeader{
				initiatorSPI: client.initiatorSPI,
				responderSPI: client.responderSPI,
				exchange:     exchangeInformation,
				flags:        flagInitiator,
				messageID:    msgID,
			}
			if message, err := encryptMessageWithSuite(header, []payload{deleteIKEPayload()}, client.keys, client.ikeSuite, true); err == nil {
				remote := client.settings.ikeAddr
				if client.natt {
					remote = client.settings.nattAddr
				}
				_ = client.send(message, remote, client.natt)
			}
			client.cancelRun()
		}
		_ = client.conn.Close()
	})
	return nil
}

func (client *clientTransport) fail(err error) {
	client.failOnce.Do(func() {
		if client.cancelRun != nil {
			client.cancelRun()
		}
		if client.session != nil {
			client.session.closeQueues()
		}
		_ = client.conn.Close()
		client.done <- err
	})
}

func parseAssignedIPv4(data []byte) (net.IP, int, []net.IP, error) {
	kind, attributes, err := parseConfig(data)
	if err != nil || kind != cfgReply {
		return nil, 0, nil, errors.New("invalid CFG_REPLY")
	}
	var address net.IP
	var dnsServers []net.IP
	prefixBits := 32
	for _, attribute := range attributes {
		switch attribute.typeID {
		case cfgIPv4:
			if len(attribute.value) == 4 && address == nil {
				address = append(net.IP(nil), attribute.value...)
			}
		case cfgNetmask:
			if len(attribute.value) == 4 {
				ones, bits := net.IPMask(attribute.value).Size()
				if bits != 32 {
					return nil, 0, nil, errors.New("responder supplied a non-contiguous IPv4 netmask")
				}
				prefixBits = ones
			}
		case cfgDNS:
			if len(attribute.value) == 4 {
				dnsServers = append(dnsServers, append(net.IP(nil), attribute.value...))
			}
		}
	}
	if address == nil || address.IsUnspecified() {
		return nil, 0, nil, errors.New("responder did not assign an IPv4 address")
	}
	return address, prefixBits, dnsServers, nil
}

func notifyError(payloads []payload) error {
	for _, item := range payloads {
		kind, _, ok := notifyType(item)
		if !ok || kind >= 16384 {
			continue
		}
		switch kind {
		case notifyNoProposalChosen:
			return errors.New("peer rejected the cryptographic proposal")
		case notifyInvalidKE:
			return errors.New("peer rejected the Diffie-Hellman group")
		case notifyAuthenticationFailed:
			return errors.New("peer rejected the IKE identity or authentication credentials")
		case notifyInternalAddressFail:
			return errors.New("peer could not allocate an internal address")
		case notifyTSUnacceptable:
			return errors.New("peer rejected the traffic selectors")
		default:
			return fmt.Errorf("peer returned IKEv2 error notify %d", kind)
		}
	}
	return nil
}

func selectorsContain(selectors [][2]net.IP, address net.IP) bool {
	value := ipv4Key(address)
	for _, selector := range selectors {
		if ipv4Key(selector[0]) <= value && value <= ipv4Key(selector[1]) {
			return true
		}
	}
	return false
}
