//go:build windows

package tunservice

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/netip"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"unsafe"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/logx"
)

type winInterfaceDNS struct {
	FriendlyName string   `json:"friendly_name"`
	GUID         string   `json:"guid"`
	WasDHCP      bool     `json:"was_dhcp"`
	Servers      []string `json:"servers,omitempty"`
	WasDHCPv6    bool     `json:"was_dhcp_v6"`
	ServersV6    []string `json:"servers_v6,omitempty"`
	AppliedV6    bool     `json:"applied_v6,omitempty"`
}

func sysDNSBackupPath() string {
	base := os.Getenv("ProgramData")
	if strings.TrimSpace(base) == "" {
		base = os.TempDir()
	}
	return filepath.Join(base, "IceDragon VPN", "sysdns-backup.json")
}

func activeWindowsAdapters() ([]winInterfaceDNS, error) {
	var size uint32 = 16 * 1024
	buf := make([]byte, size)
	flags := uint32(windows.GAA_FLAG_SKIP_ANYCAST | windows.GAA_FLAG_SKIP_MULTICAST | windows.GAA_FLAG_SKIP_UNICAST)
	for {
		aa := (*windows.IpAdapterAddresses)(unsafe.Pointer(&buf[0]))
		err := windows.GetAdaptersAddresses(windows.AF_UNSPEC, flags, 0, aa, &size)
		if err == nil {
			break
		}
		if !errors.Is(err, windows.ERROR_BUFFER_OVERFLOW) {
			return nil, fmt.Errorf("GetAdaptersAddresses: %w", err)
		}
		if size == 0 {
			return nil, errors.New("GetAdaptersAddresses returned zero buffer size")
		}
		buf = make([]byte, size)
	}

	var out []winInterfaceDNS
	for aa := (*windows.IpAdapterAddresses)(unsafe.Pointer(&buf[0])); aa != nil; aa = aa.Next {
		if aa.OperStatus != windows.IfOperStatusUp {
			continue
		}
		if aa.IfType == windows.IF_TYPE_SOFTWARE_LOOPBACK {
			continue
		}
		friendly := windows.UTF16PtrToString(aa.FriendlyName)
		if friendly == "" {
			continue
		}
		lower := strings.ToLower(friendly)
		if strings.Contains(lower, "icedragon") || strings.Contains(lower, "wintun") || strings.Contains(lower, "loopback") {
			continue
		}
		guid := ""
		if aa.AdapterName != nil {
			guid = strings.TrimSpace(windows.BytePtrToString(aa.AdapterName))
		}
		wasDHCP, prevServers := readWindowsAdapterStaticDNS(guid, "Tcpip")
		wasDHCPv6, prevServersV6 := readWindowsAdapterStaticDNS(guid, "Tcpip6")
		out = append(out, winInterfaceDNS{
			FriendlyName: friendly,
			GUID:         guid,
			WasDHCP:      wasDHCP,
			Servers:      prevServers,
			WasDHCPv6:    wasDHCPv6,
			ServersV6:    prevServersV6,
		})
	}
	if len(out) == 0 {
		return nil, errors.New("no active network adapters found")
	}
	return out, nil
}

func readWindowsAdapterStaticDNS(guid, stack string) (wasDHCP bool, servers []string) {
	if guid == "" {
		return true, nil
	}
	keyPath := `SYSTEM\CurrentControlSet\Services\` + stack + `\Parameters\Interfaces\` + guid
	k, err := registry.OpenKey(registry.LOCAL_MACHINE, keyPath, registry.QUERY_VALUE)
	if err != nil {
		return true, nil
	}
	defer k.Close()

	val, _, err := k.GetStringValue("NameServer")
	if err != nil || strings.TrimSpace(val) == "" {
		return true, nil
	}
	for _, field := range strings.FieldsFunc(val, func(r rune) bool { return r == ',' || r == ' ' }) {
		field = strings.TrimSpace(field)
		if field != "" {
			servers = append(servers, field)
		}
	}
	if len(servers) == 0 {
		return true, nil
	}
	return false, servers
}

func runNetsh(args ...string) error {
	cmd := exec.Command("netsh", args...)
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	out, err := cmd.CombinedOutput()
	if err != nil {
		return fmt.Errorf("netsh %v: %w (%s)", args, err, strings.TrimSpace(string(out)))
	}
	return nil
}

func runFlushDNS() {
	cmd := exec.Command("ipconfig", "/flushdns")
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	_ = cmd.Run()
}

func applyOSSystemDNS(servers []string) error {
	var v4, v6 []string
	for _, s := range servers {
		if addr, err := netip.ParseAddr(s); err == nil {
			if addr.Is4() {
				v4 = append(v4, addr.String())
			} else if addr.Is6() {
				v6 = append(v6, addr.String())
			}
		}
	}
	if len(v4) == 0 && len(v6) == 0 {
		return errors.New("no valid IPv4 or IPv6 DNS server provided for Windows interface configuration")
	}

	backupFile := sysDNSBackupPath()
	// Capture original DNS configuration only if there isn't already a backup
	// from the active session (preserving true pre-VPN defaults on switch).
	if _, err := os.Stat(backupFile); errors.Is(err, os.ErrNotExist) {
		adapters, err := activeWindowsAdapters()
		if err != nil {
			return err
		}
		if err := os.MkdirAll(filepath.Dir(backupFile), 0o755); err != nil {
			return err
		}
		raw, err := json.MarshalIndent(adapters, "", "  ")
		if err != nil {
			return err
		}
		if err := replaceFile(backupFile, raw, 0o600); err != nil {
			return err
		}
	}

	raw, err := os.ReadFile(backupFile)
	if err != nil {
		return err
	}
	var adapters []winInterfaceDNS
	if err := json.Unmarshal(raw, &adapters); err != nil {
		return err
	}

	var applied int
	var firstErr error
	var backupUpdated bool
	for idxAd := range adapters {
		ad := &adapters[idxAd]
		okAny := false
		if len(v4) > 0 {
			if err := runNetsh("interface", "ipv4", "set", "dnsservers", "name="+ad.FriendlyName, "source=static", "address="+v4[0], "register=primary", "validate=no"); err != nil {
				if firstErr == nil {
					firstErr = err
				}
			} else {
				for i, extra := range v4[1:] {
					idx := fmt.Sprintf("index=%d", i+2)
					_ = runNetsh("interface", "ipv4", "add", "dnsservers", "name="+ad.FriendlyName, "address="+extra, idx, "validate=no")
				}
				okAny = true
			}
		}
		if len(v6) > 0 {
			// Best-effort IPv6 DNS apply: non-fatal if IPv6 is disabled on the adapter.
			if err := runNetsh("interface", "ipv6", "set", "dnsservers", "name="+ad.FriendlyName, "source=static", "address="+v6[0], "register=primary", "validate=no"); err != nil {
				if len(v4) == 0 && firstErr == nil {
					firstErr = err
				}
			} else {
				for i, extra := range v6[1:] {
					idx := fmt.Sprintf("index=%d", i+2)
					_ = runNetsh("interface", "ipv6", "add", "dnsservers", "name="+ad.FriendlyName, "address="+extra, idx, "validate=no")
				}
				if !ad.AppliedV6 {
					ad.AppliedV6 = true
					backupUpdated = true
				}
				okAny = true
			}
		}
		if okAny {
			applied++
		}
	}
	if backupUpdated {
		if updatedRaw, mErr := json.MarshalIndent(adapters, "", "  "); mErr == nil {
			_ = replaceFile(backupFile, updatedRaw, 0o600)
		}
	}
	if applied == 0 && firstErr != nil {
		return firstErr
	}
	runFlushDNS()
	return nil
}

func clearOSSystemDNS() error {
	backupFile := sysDNSBackupPath()
	raw, err := os.ReadFile(backupFile)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return nil
		}
		return err
	}
	var adapters []winInterfaceDNS
	if err := json.Unmarshal(raw, &adapters); err != nil {
		return err
	}
	var firstErr error
	for _, ad := range adapters {
		if ad.WasDHCP || len(ad.Servers) == 0 {
			if err := runNetsh("interface", "ipv4", "set", "dnsservers", "name="+ad.FriendlyName, "source=dhcp"); err != nil && firstErr == nil {
				firstErr = err
			}
		} else {
			if err := runNetsh("interface", "ipv4", "set", "dnsservers", "name="+ad.FriendlyName, "source=static", "address="+ad.Servers[0], "register=primary", "validate=no"); err != nil {
				if firstErr == nil {
					firstErr = err
				}
			} else {
				for i, extra := range ad.Servers[1:] {
					idx := fmt.Sprintf("index=%d", i+2)
					_ = runNetsh("interface", "ipv4", "add", "dnsservers", "name="+ad.FriendlyName, "address="+extra, idx, "validate=no")
				}
			}
		}
		if ad.AppliedV6 {
			if ad.WasDHCPv6 || len(ad.ServersV6) == 0 {
				if err := runNetsh("interface", "ipv6", "set", "dnsservers", "name="+ad.FriendlyName, "source=dhcp"); err != nil {
					logx.Warn("non-fatal restore of IPv6 DHCP DNS on %s: %s", ad.FriendlyName, logx.Err(err))
				}
			} else {
				if err := runNetsh("interface", "ipv6", "set", "dnsservers", "name="+ad.FriendlyName, "source=static", "address="+ad.ServersV6[0], "register=primary", "validate=no"); err != nil {
					logx.Warn("non-fatal restore of IPv6 static DNS on %s: %s", ad.FriendlyName, logx.Err(err))
				} else {
					for i, extra := range ad.ServersV6[1:] {
						idx := fmt.Sprintf("index=%d", i+2)
						_ = runNetsh("interface", "ipv6", "add", "dnsservers", "name="+ad.FriendlyName, "address="+extra, idx, "validate=no")
					}
				}
			}
		}
	}
	runFlushDNS()
	if firstErr == nil {
		_ = os.Remove(backupFile)
	} else {
		logx.Warn("partial restore of Windows DNS: %s", logx.Err(firstErr))
	}
	return firstErr
}
