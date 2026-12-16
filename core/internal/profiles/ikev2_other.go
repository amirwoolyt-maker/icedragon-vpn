//go:build !windows && with_gvisor

package profiles

import "context"

func startIKEv2Engine(ctx context.Context, p Profile, opts EngineOptions) (*Engine, error) {
	return startUserspaceIKEv2Engine(ctx, p, opts)
}
