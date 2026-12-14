package profiles

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/egress"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/hellosplit"
)

const maxSubscriptionBytes = 8 * 1024 * 1024 // 8 MiB safety cap

// FetchSubscription downloads a remote subscription URL (base64, URI lines,
// or sing-box JSON) and returns parsed profiles tagged with the subscription ID.
// When direct fetch fails due to DNS poisoning or SNI blocking (e.g. workers.dev),
// it automatically retries via DoH + TLS HelloSplit while preserving TLS verification.
func FetchSubscription(ctx context.Context, client *http.Client, rawURL string) ([]Profile, Subscription, error) {
	u, err := url.Parse(strings.TrimSpace(rawURL))
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		return nil, Subscription{}, errors.New("profiles: subscription URL must be valid http(s)")
	}
	doFetch := func(c *http.Client) (*http.Response, error) {
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, u.String(), nil)
		if err != nil {
			return nil, err
		}
		req.Header.Set("User-Agent", "HiddifyNext/2.0 sing-box/1.14")
		req.Header.Set("Accept", "*/*")
		return c.Do(req)
	}

	var resp *http.Response
	if client != nil {
		resp, err = doFetch(client)
	} else {
		directClient := &http.Client{
			Timeout:   6 * time.Second,
			Transport: &http.Transport{DialContext: egress.ClientDialer(5 * time.Second).DialContext},
		}
		resp, err = doFetch(directClient)
		if err != nil && u.Scheme == "https" && ctx.Err() == nil {
			host := u.Hostname()
			port := u.Port()
			if port == "" {
				port = "443"
			}
			if ips, derr := hellosplit.LookupA(ctx, host); derr == nil {
				for _, ip := range ips {
					if ctx.Err() != nil {
						break
					}
					targetIP := ip
					splitClient := &http.Client{
						Timeout: 9 * time.Second,
						Transport: &http.Transport{
							DialTLSContext: func(dctx context.Context, _, _ string) (net.Conn, error) {
								return hellosplit.DialTLSWithSplit(dctx, net.JoinHostPort(targetIP, port), host)
							},
						},
					}
					if r2, err2 := doFetch(splitClient); err2 == nil {
						resp, err = r2, nil
						break
					}
				}
			}
		}
	}
	if err != nil {
		return nil, Subscription{}, fmt.Errorf("profiles: fetch subscription: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, Subscription{}, fmt.Errorf("profiles: subscription returned HTTP %d", resp.StatusCode)
	}

	body, err := io.ReadAll(io.LimitReader(resp.Body, maxSubscriptionBytes))
	if err != nil {
		return nil, Subscription{}, err
	}
	list, err := ParseInput(string(body))
	if err != nil {
		return nil, Subscription{}, err
	}

	sum := sha256.Sum256([]byte(u.String()))
	subID := hex.EncodeToString(sum[:8])
	name := u.Hostname()
	if title := resp.Header.Get("Profile-Title"); title != "" {
		name = strings.TrimSpace(title)
	}
	for i := range list {
		list[i].Source = subID
	}

	sub := Subscription{
		ID:           subID,
		Name:         name,
		URL:          u.String(),
		UpdatedAt:    time.Now().Unix(),
		ProfileCount: len(list),
		AutoUpdate:   true,
		UserInfo:     resp.Header.Get("Subscription-Userinfo"),
	}
	return list, sub, nil
}
