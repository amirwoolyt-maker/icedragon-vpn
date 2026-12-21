//go:build windows && !with_gvisor

package profiles

import (
	"context"
	"fmt"
	"net"
	"os/exec"
	"strings"
	"syscall"
	"time"

	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
)

const windowsIKEv2ConnName = "IceDragon-Windscribe-IKEv2"

const eapMSCHAPv2XML = `<?xml version="1.0" ?>
<EapHostConfig xmlns="http://www.microsoft.com/provisioning/EapHostConfig">
  <EapMethod>
    <Type xmlns="http://www.microsoft.com/provisioning/EapCommon">26</Type>
    <VendorId xmlns="http://www.microsoft.com/provisioning/EapCommon">0</VendorId>
    <VendorType xmlns="http://www.microsoft.com/provisioning/EapCommon">0</VendorType>
    <AuthorId xmlns="http://www.microsoft.com/provisioning/EapCommon">0</AuthorId>
  </EapMethod>
  <Config xmlns="http://www.microsoft.com/provisioning/EapHostConfig">
    <Eap xmlns="http://www.microsoft.com/provisioning/BaseEapConnectionPropertiesV1">
      <Type>26</Type>
      <EapType xmlns="http://www.microsoft.com/provisioning/MsChapV2ConnectionPropertiesV1">
        <UseWinLogonCredentials>false</UseWinLogonCredentials>
      </EapType>
    </Eap>
  </Config>
</EapHostConfig>`

type osDirectDialer struct{}

func (d *osDirectDialer) DialContext(ctx context.Context, network string, destination M.Socksaddr) (net.Conn, error) {
	return (&net.Dialer{Timeout: 12 * time.Second}).DialContext(ctx, network, destination.String())
}

func (d *osDirectDialer) ListenPacket(ctx context.Context, _ M.Socksaddr) (net.PacketConn, error) {
	return (&net.ListenConfig{}).ListenPacket(ctx, "udp", ":0")
}

var _ N.Dialer = (*osDirectDialer)(nil)

func startIKEv2Engine(ctx context.Context, p Profile, opts EngineOptions) (*Engine, error) {
	if err := validateIKEv2Profile(p); err != nil {
		return nil, err
	}
	host := strings.TrimSpace(p.IKEv2.RemoteHost)
	if host == "" {
		host = strings.TrimSpace(p.Server)
	}
	psQuote := func(s string) string {
		return "'" + strings.ReplaceAll(s, "'", "''") + "'"
	}
	script := fmt.Sprintf(`
$ErrorActionPreference = 'Stop'
$name = %s
$srv = %s
$xmlText = @'
%s
'@
$existing = Get-VpnConnection -Name $name -ErrorAction SilentlyContinue
if ($existing) { Remove-VpnConnection -Name $name -Force -ErrorAction SilentlyContinue }
$xmlDoc = [xml]$xmlText
Add-VpnConnection -Name $name -ServerAddress $srv -TunnelType IKEv2 -AuthenticationMethod Eap -EncryptionLevel Required -EapConfigXmlStream $xmlDoc -AllUserConnection:$false -Force | Out-Null
`, psQuote(windowsIKEv2ConnName), psQuote(host), eapMSCHAPv2XML)

	dialCtx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()

	hideCmd := func(c *exec.Cmd) *exec.Cmd {
		c.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
		return c
	}

	// Disconnect any stale previous session cleanly first.
	_ = hideCmd(exec.CommandContext(dialCtx, "rasdial", windowsIKEv2ConnName, "/DISCONNECT")).Run()

	cmd := hideCmd(exec.CommandContext(dialCtx, "powershell", "-NoProfile", "-NonInteractive", "-Command", script))
	if out, err := cmd.CombinedOutput(); err != nil {
		return nil, fmt.Errorf("profiles: Windows IKEv2 setup failed (%v: %s) — switch Windscribe protocol to WireGuard or OpenVPN if IKEv2 is restricted", err, strings.TrimSpace(string(out)))
	}

	dialOut, err := hideCmd(exec.CommandContext(dialCtx, "rasdial", windowsIKEv2ConnName, p.IKEv2.Username, p.IKEv2.Password)).CombinedOutput()
	if err != nil {
		_ = hideCmd(exec.Command("powershell", "-NoProfile", "-NonInteractive", "-Command", "Remove-VpnConnection -Name 'IceDragon-Windscribe-IKEv2' -Force -ErrorAction SilentlyContinue")).Run()
		return nil, fmt.Errorf("profiles: Windscribe IKEv2 (UDP 500) dial failed (%s) — switch Windscribe protocol to WireGuard (443) or OpenVPN", strings.TrimSpace(string(dialOut)))
	}

	timeout := opts.DialTimeout
	if timeout <= 0 {
		timeout = 12 * time.Second
	}
	return &Engine{
		profile: p,
		dialer:  &osDirectDialer{},
		timeout: timeout,
		closeFn: func() error {
			_ = hideCmd(exec.Command("rasdial", windowsIKEv2ConnName, "/DISCONNECT")).Run()
			_ = hideCmd(exec.Command("powershell", "-NoProfile", "-NonInteractive", "-Command", "Remove-VpnConnection -Name 'IceDragon-Windscribe-IKEv2' -Force -ErrorAction SilentlyContinue")).Run()
			return nil
		},
	}, nil
}
