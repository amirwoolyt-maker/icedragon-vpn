//go:build !windows && !with_gvisor

package profiles

import (
	"context"
	"errors"
)

func startIKEv2Engine(_ context.Context, p Profile, _ EngineOptions) (*Engine, error) {
	if err := validateIKEv2Profile(p); err != nil {
		return nil, err
	}
	return nil, errors.New("profiles: userspace IKEv2 requires -tags with_gvisor build")
}
