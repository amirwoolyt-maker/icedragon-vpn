//go:build !windows && !darwin && !linux

package tunservice

import "errors"

func applyOSSystemDNS([]string) error {
	return errors.New("system DNS configuration is unsupported on this OS")
}

func clearOSSystemDNS() error {
	return nil
}
