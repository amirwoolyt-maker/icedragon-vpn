package tunservice

import (
	"io"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/wfp"
)

// startFilters keeps DNS (and, for an adapter without IPv6, IPv6) inside
// the adapter, for every program but these; killSwitch adds a strict catch-all
// WFP block outside the TUN adapter, loopback, DHCP, and trusted core binaries.
func startFilters(index uint32, programs []string, blockIPv6 bool, killSwitch bool) (io.Closer, error) {
	return wfp.Start(wfp.Rules{
		Interface:  index,
		Programs:   programs,
		BlockIPv6:  blockIPv6,
		KillSwitch: killSwitch,
	})
}
