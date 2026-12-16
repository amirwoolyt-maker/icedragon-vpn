//go:build !windows

package profiles

import (
	"context"
	"errors"
)

func startIKEv2Engine(_ context.Context, p Profile, _ EngineOptions) (*Engine, error) {
	if err := validateIKEv2Profile(p); err != nil {
		return nil, err
	}
	return nil, errors.New("profiles: IKEv2 (UDP 500) is an OS-native IPsec protocol not implemented inside sing-box on this platform; switch Windscribe protocol to WireGuard (443) or OpenVPN above")
}
