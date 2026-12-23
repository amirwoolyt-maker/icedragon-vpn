//go:build windows

package profiles

import (
	"context"
	"fmt"
	"net"
	"os/exec"
	"strings"
	"syscall"
	"time"
	"unsafe"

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

type rasDialParams struct {
	Size              uint32
	EntryName         [257]uint16
	PhoneNumber       [129]uint16
	CallbackNumber    [129]uint16
	Username          [257]uint16
	Password          [257]uint16
	Domain            [16]uint16
	SubEntry          uint32
	CallbackID        uintptr
	InterfaceIndex    uint32
	EncryptedPassword *uint16
}

var rasSetEntryDialParams = syscall.NewLazyDLL("rasapi32.dll").NewProc("RasSetEntryDialParamsW")

func copyRASString(dst []uint16, value, field string) error {
	encoded := syscall.StringToUTF16(value)
	if len(encoded) > len(dst) {
		return fmt.Errorf("profiles: Windows RAS %s exceeds %d UTF-16 code units", field, len(dst)-1)
	}
	copy(dst, encoded) // StringToUTF16 includes its trailing NUL.
	return nil
}

// setWindowsRASEntryDialParams provides EAP-MSCHAPv2 credentials directly to
// Windows RAS without exposing the password in the PowerShell or rasdial
// command line. `rasdial name username password` alone does not initialize
// the EAP credentials on recent Windows builds (error 703). Windscribe's
// Windows client calls RasSetEntryDialParams before dialing the entry.
func setWindowsRASEntryDialParams(entry, username, password string) error {
	params := rasDialParams{Size: uint32(unsafe.Sizeof(rasDialParams{}))}
	for _, field := range []struct {
		dst   []uint16
		value string
		name  string
	}{
		{params.EntryName[:], entry, "entry name"},
		{params.Username[:], username, "username"},
		{params.Password[:], password, "password"},
	} {
		if err := copyRASString(field.dst, field.value, field.name); err != nil {
			return err
		}
	}
	if err := rasSetEntryDialParams.Find(); err != nil {
		return fmt.Errorf("profiles: load Windows RAS credentials API: %w", err)
	}
	r1, _, _ := rasSetEntryDialParams.Call(0, uintptr(unsafe.Pointer(&params)), 0)
	if r1 != 0 {
		return fmt.Errorf("profiles: RasSetEntryDialParams failed with RAS error %d", uint32(r1))
	}
	return nil
}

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
	if strings.TrimSpace(p.IKEv2.Username) == "" || strings.TrimSpace(p.IKEv2.Password) == "" {
		return nil, fmt.Errorf("profiles: missing Windscribe IKEv2 credentials")
	}
	cleanupScript := fmt.Sprintf(`
$ErrorActionPreference = 'SilentlyContinue'
Remove-VpnConnection -Name %s -Force
`, psQuote(windowsIKEv2ConnName))
	script := fmt.Sprintf(`
$ErrorActionPreference = 'Stop'
$name = %s
$srv = %s
$xmlText = @'
%s
'@
$existing = Get-VpnConnection -Name $name -ErrorAction SilentlyContinue
if ($existing) { Remove-VpnConnection -Name $name -Force }
$xmlDoc = [xml]$xmlText
Add-VpnConnection -Name $name -ServerAddress $srv -TunnelType IKEv2 -AuthenticationMethod Eap -EncryptionLevel Required -EapConfigXmlStream $xmlDoc -RememberCredential -AllUserConnection:$false -Force | Out-Null
`, psQuote(windowsIKEv2ConnName), psQuote(host), eapMSCHAPv2XML)

	hideCmd := func(c *exec.Cmd) *exec.Cmd {
		c.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
		return c
	}

	cleanup := func() {
		_ = hideCmd(exec.Command("rasdial", windowsIKEv2ConnName, "/DISCONNECT")).Run()
		_ = hideCmd(exec.Command("powershell", "-NoProfile", "-NonInteractive", "-Command", cleanupScript)).Run()
	}

	dialCtx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()

	// Disconnect any stale previous session cleanly first.
	_ = hideCmd(exec.CommandContext(dialCtx, "rasdial", windowsIKEv2ConnName, "/DISCONNECT")).Run()

	cmd := hideCmd(exec.CommandContext(dialCtx, "powershell", "-NoProfile", "-NonInteractive", "-Command", script))
	if out, err := cmd.CombinedOutput(); err != nil {
		cleanup()
		return nil, fmt.Errorf("profiles: Windows IKEv2 setup failed (%v: %s) — switch Windscribe protocol to WireGuard or OpenVPN if IKEv2 is restricted", err, strings.TrimSpace(string(out)))
	}
	if err := setWindowsRASEntryDialParams(windowsIKEv2ConnName, p.IKEv2.Username, p.IKEv2.Password); err != nil {
		cleanup()
		return nil, fmt.Errorf("profiles: Windows IKEv2 EAP credential setup failed: %w", err)
	}

	dialOut, err := hideCmd(exec.CommandContext(dialCtx, "rasdial", windowsIKEv2ConnName)).CombinedOutput()
	if err != nil {
		cleanup()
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
			cleanup()
			return nil
		},
	}, nil
}
