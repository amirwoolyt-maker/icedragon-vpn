//go:build darwin

package tunservice

import "errors"

func applyOSSystemDNS(servers []string) error {
	m := systemDNS()
	svcs, err := m.services()
	if err != nil {
		return err
	}
	if _, hasBackup, err := m.loadBackup(); err == nil && !hasBackup {
		backup := make(macDNSBackup, len(svcs))
		for _, svc := range svcs {
			cur, err := m.get(svc)
			if err != nil {
				return err
			}
			backup[svc] = cur
		}
		if err := m.saveBackup(backup); err != nil {
			return err
		}
	}
	var applied int
	var firstErr error
	for _, svc := range svcs {
		if err := m.set(svc, servers); err != nil {
			if firstErr == nil {
				firstErr = err
			}
			continue
		}
		applied++
	}
	if applied == 0 {
		if firstErr != nil {
			return firstErr
		}
		return errors.New("no active macOS network services found")
	}
	flushDNSCache()
	return nil
}

func clearOSSystemDNS() error {
	m := systemDNS()
	err := m.restore()
	flushDNSCache()
	return err
}
