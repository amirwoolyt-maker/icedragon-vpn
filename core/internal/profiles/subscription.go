package profiles

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

const maxSubscriptionBytes = 8 * 1024 * 1024 // 8 MiB safety cap

// FetchSubscription downloads a remote subscription URL (base64, URI lines,
// or sing-box JSON) and returns parsed profiles tagged with the subscription ID.
func FetchSubscription(ctx context.Context, client *http.Client, rawURL string) ([]Profile, Subscription, error) {
	u, err := url.Parse(strings.TrimSpace(rawURL))
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		return nil, Subscription{}, errors.New("profiles: subscription URL must be valid http(s)")
	}
	if client == nil {
		client = &http.Client{Timeout: 15 * time.Second}
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u.String(), nil)
	if err != nil {
		return nil, Subscription{}, err
	}
	req.Header.Set("User-Agent", "HiddifyNext/2.0 sing-box/1.14")
	req.Header.Set("Accept", "*/*")

	resp, err := client.Do(req)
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
