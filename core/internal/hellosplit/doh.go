package hellosplit

import (
	"context"
	"crypto/tls"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/egress"
)

type dohEndpoint struct {
	ip  string
	sni string
	url string
}

var defaultDOHEndpoints = []dohEndpoint{
	{ip: "1.1.1.1", sni: "cloudflare-dns.com", url: "https://cloudflare-dns.com/dns-query"},
	{ip: "8.8.8.8", sni: "dns.google", url: "https://dns.google/resolve"},
	{ip: "9.9.9.9", sni: "dns.quad9.net", url: "https://dns.quad9.net:5053/dns-query"},
}

// LookupA resolves IPv4 A records for host via encrypted DNS-over-HTTPS
// bootstrap resolvers so blocked domains still resolve when ISP DNS fails or
// poisons answers. Uses egress.ClientDialer to stay outside active TUN adapters.
func LookupA(ctx context.Context, host string) ([]string, error) {
	host = strings.TrimSpace(host)
	if host == "" {
		return nil, errors.New("hellosplit: empty host")
	}
	if ip := net.ParseIP(host); ip != nil {
		return []string{ip.String()}, nil
	}

	var lastErr error
	for _, ep := range defaultDOHEndpoints {
		if ctx.Err() != nil {
			break
		}
		qCtx, cancel := context.WithTimeout(ctx, 4*time.Second)
		c := &http.Client{
			Timeout: 4 * time.Second,
			Transport: &http.Transport{
				DialTLSContext: func(dctx context.Context, _, _ string) (net.Conn, error) {
					raw, err := egress.ClientDialer(3*time.Second).DialContext(dctx, "tcp", net.JoinHostPort(ep.ip, "443"))
					if err != nil {
						return nil, err
					}
					tc := tls.Client(raw, &tls.Config{ServerName: ep.sni, MinVersion: tls.VersionTLS12})
					if err := tc.HandshakeContext(dctx); err != nil {
						_ = raw.Close()
						return nil, err
					}
					return tc, nil
				},
			},
		}
		req, err := http.NewRequestWithContext(qCtx, http.MethodGet, fmt.Sprintf("%s?name=%s&type=A", ep.url, url.QueryEscape(host)), nil)
		if err != nil {
			c.CloseIdleConnections()
			cancel()
			lastErr = err
			continue
		}
		req.Header.Set("Accept", "application/dns-json")
		resp, err := c.Do(req)
		if err != nil {
			c.CloseIdleConnections()
			cancel()
			lastErr = err
			continue
		}
		if resp.StatusCode != http.StatusOK {
			_ = resp.Body.Close()
			c.CloseIdleConnections()
			cancel()
			lastErr = fmt.Errorf("hellosplit: DoH HTTP %d", resp.StatusCode)
			continue
		}
		var doc struct {
			Answer []struct {
				Type int    `json:"type"`
				Data string `json:"data"`
			} `json:"Answer"`
		}
		decErr := json.NewDecoder(resp.Body).Decode(&doc)
		_ = resp.Body.Close()
		cancel()
		if decErr != nil {
			lastErr = decErr
			continue
		}
		var ips []string
		for _, a := range doc.Answer {
			if a.Type == 1 && net.ParseIP(strings.TrimSpace(a.Data)) != nil {
				ips = append(ips, strings.TrimSpace(a.Data))
			}
		}
		if len(ips) > 0 {
			return ips, nil
		}
		lastErr = fmt.Errorf("hellosplit: no A record from %s for %s", ep.sni, host)
	}
	if lastErr == nil {
		lastErr = errors.New("hellosplit: DoH lookup failed")
	}
	return nil, lastErr
}

// DialTLSWithSplit connects to connectAddr, wraps with ClientHello SNI
// splitting, and completes a verified TLS handshake for serverName outside TUN.
func DialTLSWithSplit(ctx context.Context, connectAddr, serverName string) (net.Conn, error) {
	raw, err := egress.ClientDialer(5*time.Second).DialContext(ctx, "tcp", connectAddr)
	if err != nil {
		return nil, err
	}
	tc := tls.Client(WrapWithMode(raw, SNI), &tls.Config{
		ServerName: serverName,
		MinVersion: tls.VersionTLS12,
	})
	if err := tc.HandshakeContext(ctx); err != nil {
		_ = raw.Close()
		return nil, err
	}
	return tc, nil
}
