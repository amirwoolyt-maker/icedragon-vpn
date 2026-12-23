package ikev2

import (
	"crypto"
	"crypto/ecdsa"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha1" //nolint:gosec // RFC 7296 RSA auth method 1 requires SHA-1.
	"crypto/sha256"
	"crypto/sha512"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/asn1"
	"encoding/pem"
	"errors"
	"fmt"
	"hash"
	"strings"
)

var (
	oidSHA256WithRSA   = asn1.ObjectIdentifier{1, 2, 840, 113549, 1, 1, 11}
	oidSHA384WithRSA   = asn1.ObjectIdentifier{1, 2, 840, 113549, 1, 1, 12}
	oidSHA512WithRSA   = asn1.ObjectIdentifier{1, 2, 840, 113549, 1, 1, 13}
	oidSHA1WithRSA     = asn1.ObjectIdentifier{1, 2, 840, 113549, 1, 1, 5}
	oidRSAPSS          = asn1.ObjectIdentifier{1, 2, 840, 113549, 1, 1, 10}
	oidECDSAWithSHA256 = asn1.ObjectIdentifier{1, 2, 840, 10045, 4, 3, 2}
	oidECDSAWithSHA384 = asn1.ObjectIdentifier{1, 2, 840, 10045, 4, 3, 3}
	oidECDSAWithSHA512 = asn1.ObjectIdentifier{1, 2, 840, 10045, 4, 3, 4}
	oidSHA1Hash        = asn1.ObjectIdentifier{1, 3, 14, 3, 2, 26}
	oidSHA256Hash      = asn1.ObjectIdentifier{2, 16, 840, 1, 101, 3, 4, 2, 1}
	oidSHA384Hash      = asn1.ObjectIdentifier{2, 16, 840, 1, 101, 3, 4, 2, 2}
	oidSHA512Hash      = asn1.ObjectIdentifier{2, 16, 840, 1, 101, 3, 4, 2, 3}
)

type pssParameters struct {
	HashAlgorithm    pkix.AlgorithmIdentifier `asn1:"explicit,tag:0,optional"`
	MaskGenAlgorithm pkix.AlgorithmIdentifier `asn1:"explicit,tag:1,optional"`
	SaltLength       int                      `asn1:"explicit,tag:2,optional"`
	TrailerField     int                      `asn1:"explicit,tag:3,optional"`
}

func parseCertificates(value []byte) ([]*x509.Certificate, error) {
	var certificates []*x509.Certificate
	rest := value
	for {
		block, remaining := pem.Decode(rest)
		if block == nil {
			break
		}
		rest = remaining
		if block.Type != "CERTIFICATE" {
			continue
		}
		certificate, err := x509.ParseCertificate(block.Bytes)
		if err != nil {
			return nil, err
		}
		certificates = append(certificates, certificate)
	}
	if len(certificates) == 0 {
		parsed, err := x509.ParseCertificates(value)
		if err != nil {
			return nil, errors.New("no valid X.509 certificates found")
		}
		certificates = parsed
	}
	return certificates, nil
}

func parseRSAPrivateKey(value []byte) (*rsa.PrivateKey, error) {
	block, _ := pem.Decode(value)
	if block == nil {
		return nil, errors.New("no PEM private key found")
	}
	if key, err := x509.ParsePKCS1PrivateKey(block.Bytes); err == nil {
		return key, nil
	}
	parsed, err := x509.ParsePKCS8PrivateKey(block.Bytes)
	if err != nil {
		return nil, errors.New("private key is neither PKCS#1 nor PKCS#8")
	}
	key, ok := parsed.(*rsa.PrivateKey)
	if !ok {
		return nil, errors.New("private key is not RSA")
	}
	return key, nil
}

func signRSAAuthentication(key *rsa.PrivateKey, signed []byte) ([]byte, error) {
	digest := sha1.Sum(signed)
	return rsa.SignPKCS1v15(rand.Reader, key, crypto.SHA1, digest[:])
}

// signDigitalSignatureAuth produces an RFC 7427 method-14 RSA-SHA256 AUTH payload body (used in tests).
func signDigitalSignatureAuth(key *rsa.PrivateKey, signed []byte) ([]byte, error) {
	algBytes, err := asn1.Marshal(pkix.AlgorithmIdentifier{
		Algorithm:  oidSHA256WithRSA,
		Parameters: asn1.NullRawValue,
	})
	if err != nil {
		return nil, err
	}
	if len(algBytes) > 255 {
		return nil, errors.New("algorithm identifier too long")
	}
	digest := sha256.Sum256(signed)
	sig, err := rsa.SignPKCS1v15(rand.Reader, key, crypto.SHA256, digest[:])
	if err != nil {
		return nil, err
	}
	out := make([]byte, 0, 1+len(algBytes)+len(sig))
	out = append(out, byte(len(algBytes)))
	out = append(out, algBytes...)
	out = append(out, sig...)
	return out, nil
}

func digitalAuthPayload(value []byte) payload {
	return payload{typeID: payloadAUTH, data: append([]byte{authDigitalSignature, 0, 0, 0}, value...)}
}

func verifyResponderSignature(certificate *x509.Certificate, method uint8, signed, body []byte) error {
	if method == authRSASignature {
		publicKey, ok := certificate.PublicKey.(*rsa.PublicKey)
		if !ok {
			return errors.New("responder certificate does not contain an RSA key")
		}
		digest := sha1.Sum(signed)
		if err := rsa.VerifyPKCS1v15(publicKey, crypto.SHA1, digest[:], body); err != nil {
			return errors.New("responder IKE AUTH RSA signature is invalid")
		}
		return nil
	}
	if method != authDigitalSignature {
		return fmt.Errorf("unsupported responder authentication method %d", method)
	}
	// RFC 7427 §3: 1-octet ASN.1 AlgorithmIdentifier length + DER AlgorithmIdentifier + signature bytes.
	if len(body) < 3 {
		return errors.New("truncated RFC 7427 digital signature payload")
	}
	algLen := int(body[0])
	if algLen == 0 || len(body) < 1+algLen+1 {
		return errors.New("invalid RFC 7427 algorithm identifier length")
	}
	var alg pkix.AlgorithmIdentifier
	rest, err := asn1.Unmarshal(body[1:1+algLen], &alg)
	if err != nil || len(rest) != 0 {
		return fmt.Errorf("invalid RFC 7427 algorithm identifier: %w", err)
	}
	sig := body[1+algLen:]

	digestHash := func(alg crypto.Hash, b []byte) []byte {
		var h hash.Hash
		switch alg {
		case crypto.SHA1:
			h = sha1.New()
		case crypto.SHA256:
			h = sha256.New()
		case crypto.SHA384:
			h = sha512.New384()
		case crypto.SHA512:
			h = sha512.New()
		default:
			return nil
		}
		_, _ = h.Write(b)
		return h.Sum(nil)
	}

	switch {
	case alg.Algorithm.Equal(oidSHA1WithRSA):
		pub, ok := certificate.PublicKey.(*rsa.PublicKey)
		if !ok {
			return errors.New("RFC 7427 RSA-SHA1 used without RSA certificate")
		}
		if err := rsa.VerifyPKCS1v15(pub, crypto.SHA1, digestHash(crypto.SHA1, signed), sig); err != nil {
			return errors.New("responder IKE AUTH RSA-SHA1 signature is invalid")
		}
		return nil
	case alg.Algorithm.Equal(oidSHA256WithRSA):
		pub, ok := certificate.PublicKey.(*rsa.PublicKey)
		if !ok {
			return errors.New("RFC 7427 RSA-SHA256 used without RSA certificate")
		}
		if err := rsa.VerifyPKCS1v15(pub, crypto.SHA256, digestHash(crypto.SHA256, signed), sig); err != nil {
			return errors.New("responder IKE AUTH RSA-SHA256 signature is invalid")
		}
		return nil
	case alg.Algorithm.Equal(oidSHA384WithRSA):
		pub, ok := certificate.PublicKey.(*rsa.PublicKey)
		if !ok {
			return errors.New("RFC 7427 RSA-SHA384 used without RSA certificate")
		}
		if err := rsa.VerifyPKCS1v15(pub, crypto.SHA384, digestHash(crypto.SHA384, signed), sig); err != nil {
			return errors.New("responder IKE AUTH RSA-SHA384 signature is invalid")
		}
		return nil
	case alg.Algorithm.Equal(oidSHA512WithRSA):
		pub, ok := certificate.PublicKey.(*rsa.PublicKey)
		if !ok {
			return errors.New("RFC 7427 RSA-SHA512 used without RSA certificate")
		}
		if err := rsa.VerifyPKCS1v15(pub, crypto.SHA512, digestHash(crypto.SHA512, signed), sig); err != nil {
			return errors.New("responder IKE AUTH RSA-SHA512 signature is invalid")
		}
		return nil
	case alg.Algorithm.Equal(oidRSAPSS):
		pub, ok := certificate.PublicKey.(*rsa.PublicKey)
		if !ok {
			return errors.New("RFC 7427 RSA-PSS used without RSA certificate")
		}
		var params pssParameters
		if len(alg.Parameters.FullBytes) > 0 {
			rest, perr := asn1.Unmarshal(alg.Parameters.FullBytes, &params)
			if perr != nil || len(rest) != 0 {
				return errors.New("invalid RFC 7427 RSA-PSS parameters")
			}
		}
		// Per RFC 8017 §A.2.3, omitted hashAlgorithm defaults to SHA-1.
		ch := crypto.SHA1
		switch {
		case len(params.HashAlgorithm.Algorithm) == 0 || params.HashAlgorithm.Algorithm.Equal(oidSHA1Hash):
			ch = crypto.SHA1
		case params.HashAlgorithm.Algorithm.Equal(oidSHA256Hash):
			ch = crypto.SHA256
		case params.HashAlgorithm.Algorithm.Equal(oidSHA384Hash):
			ch = crypto.SHA384
		case params.HashAlgorithm.Algorithm.Equal(oidSHA512Hash):
			ch = crypto.SHA512
		default:
			return fmt.Errorf("unsupported RFC 7427 RSA-PSS hash OID %s", params.HashAlgorithm.Algorithm)
		}
		if err := rsa.VerifyPSS(pub, ch, digestHash(ch, signed), sig, nil); err != nil {
			return errors.New("responder IKE AUTH RSA-PSS signature is invalid")
		}
		return nil
	case alg.Algorithm.Equal(oidECDSAWithSHA256):
		pub, ok := certificate.PublicKey.(*ecdsa.PublicKey)
		if !ok {
			return errors.New("RFC 7427 ECDSA-SHA256 used without ECDSA certificate")
		}
		if !ecdsa.VerifyASN1(pub, digestHash(crypto.SHA256, signed), sig) {
			return errors.New("responder IKE AUTH ECDSA-SHA256 signature is invalid")
		}
		return nil
	case alg.Algorithm.Equal(oidECDSAWithSHA384):
		pub, ok := certificate.PublicKey.(*ecdsa.PublicKey)
		if !ok {
			return errors.New("RFC 7427 ECDSA-SHA384 used without ECDSA certificate")
		}
		if !ecdsa.VerifyASN1(pub, digestHash(crypto.SHA384, signed), sig) {
			return errors.New("responder IKE AUTH ECDSA-SHA384 signature is invalid")
		}
		return nil
	case alg.Algorithm.Equal(oidECDSAWithSHA512):
		pub, ok := certificate.PublicKey.(*ecdsa.PublicKey)
		if !ok {
			return errors.New("RFC 7427 ECDSA-SHA512 used without ECDSA certificate")
		}
		if !ecdsa.VerifyASN1(pub, digestHash(crypto.SHA512, signed), sig) {
			return errors.New("responder IKE AUTH ECDSA-SHA512 signature is invalid")
		}
		return nil
	default:
		return fmt.Errorf("unsupported RFC 7427 signature OID %s", alg.Algorithm)
	}
}

func certificatesFromPayloads(payloads []payload) ([]*x509.Certificate, error) {
	var certificates []*x509.Certificate
	for _, item := range payloads {
		if item.typeID != payloadCERT {
			continue
		}
		if len(item.data) < 2 || item.data[0] != 4 {
			return nil, errors.New("unsupported responder certificate encoding")
		}
		certificate, err := x509.ParseCertificate(item.data[1:])
		if err != nil {
			return nil, fmt.Errorf("invalid responder certificate: %w", err)
		}
		certificates = append(certificates, certificate)
	}
	if len(certificates) == 0 {
		return nil, errors.New("IKE_AUTH response omitted responder certificate")
	}
	return certificates, nil
}

func verifyCertificateChain(certificates []*x509.Certificate, roots *x509.CertPool, serverName string) error {
	intermediates := x509.NewCertPool()
	for _, certificate := range certificates[1:] {
		intermediates.AddCert(certificate)
	}
	_, err := certificates[0].Verify(x509.VerifyOptions{
		Roots:         roots,
		Intermediates: intermediates,
		DNSName:       serverName,
		KeyUsages:     []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
	})
	if err != nil {
		var hostErr x509.HostnameError
		if errors.As(err, &hostErr) {
			var sample []string
			for _, name := range hostErr.Certificate.DNSNames {
				if strings.HasSuffix(strings.ToLower(name), ".windscribe.com") {
					sample = append(sample, name)
					if len(sample) >= 2 {
						break
					}
				}
			}
			if len(sample) == 0 && len(hostErr.Certificate.DNSNames) > 0 {
				limit := len(hostErr.Certificate.DNSNames)
				if limit > 2 {
					limit = 2
				}
				sample = append(sample, hostErr.Certificate.DNSNames[:limit]...)
			}
			if len(sample) > 0 {
				return fmt.Errorf("responder certificate verification failed: hostname %q does not match certificate (expected e.g. %s)", hostErr.Host, strings.Join(sample, ", "))
			}
			return fmt.Errorf("responder certificate verification failed: hostname %q does not match certificate", hostErr.Host)
		}
		return fmt.Errorf("responder certificate verification failed: %w", err)
	}
	return nil
}
