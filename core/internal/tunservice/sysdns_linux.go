//go:build linux

package tunservice

import (
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"os"
	"os/exec"
	"strings"
)

const linuxDNSBackupPath = "/run/icedragon-vpn-tun-sysdns.json"

type linuxDNSBackup struct {
	ResolvConf []byte   `json:"resolv_conf,omitempty"`
	Interfaces []string `json:"interfaces,omitempty"`
	UseResolv  bool     `json:"use_resolv,omitempty"`
}

func applyOSSystemDNS(servers []string) error {
	if _, err := exec.LookPath("resolvectl"); err == nil {
		if err := exec.Command("resolvectl", "status").Run(); err == nil {
			ifaces, err := net.Interfaces()
			if err == nil {
				var active []string
				for _, iface := range ifaces {
					if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 {
						continue
					}
					if strings.Contains(strings.ToLower(iface.Name), "icedragon") {
						continue
					}
					args := append([]string{"dns", iface.Name}, servers...)
					if exec.Command("resolvectl", args...).Run() == nil {
						active = append(active, iface.Name)
					}
				}
				if len(active) > 0 {
					raw, _ := json.Marshal(linuxDNSBackup{Interfaces: active})
					_ = replaceFile(linuxDNSBackupPath, raw, 0o600)
					_ = exec.Command("resolvectl", "flush-caches").Run()
					return nil
				}
			}
		}
	}

	if _, err := os.Stat(linuxDNSBackupPath); errors.Is(err, os.ErrNotExist) {
		orig, err := os.ReadFile("/etc/resolv.conf")
		if err != nil {
			return fmt.Errorf("read /etc/resolv.conf: %w", err)
		}
		raw, err := json.Marshal(linuxDNSBackup{ResolvConf: orig, UseResolv: true})
		if err != nil {
			return err
		}
		if err := replaceFile(linuxDNSBackupPath, raw, 0o600); err != nil {
			return err
		}
	}
	var b strings.Builder
	b.WriteString("# Managed by IceDragon VPN\n")
	for _, s := range servers {
		b.WriteString("nameserver " + s + "\n")
	}
	return replaceFile("/etc/resolv.conf", []byte(b.String()), 0o644)
}

func clearOSSystemDNS() error {
	raw, err := os.ReadFile(linuxDNSBackupPath)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return nil
		}
		return err
	}
	var bk linuxDNSBackup
	if err := json.Unmarshal(raw, &bk); err != nil {
		return err
	}
	if !bk.UseResolv && len(bk.Interfaces) > 0 {
		for _, iface := range bk.Interfaces {
			_ = exec.Command("resolvectl", "revert", iface).Run()
		}
		_ = exec.Command("resolvectl", "flush-caches").Run()
		_ = os.Remove(linuxDNSBackupPath)
		return nil
	}
	if bk.UseResolv && len(bk.ResolvConf) > 0 {
		if err := replaceFile("/etc/resolv.conf", bk.ResolvConf, 0o644); err != nil {
			return err
		}
		_ = os.Remove(linuxDNSBackupPath)
	}
	return nil
}
