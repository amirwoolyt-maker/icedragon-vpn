//go:build !with_gvisor

package profiles

import (
	"context"
	"errors"
)

func startMASQUEEngine(_ context.Context, _ Profile, _ EngineOptions) (*Engine, error) {
	return nil, errors.New("profiles: Cloudflare MASQUE HTTP/3 requires -tags with_gvisor build")
}
