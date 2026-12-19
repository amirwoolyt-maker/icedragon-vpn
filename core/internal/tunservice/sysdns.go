package tunservice

import (
	"fmt"
	"net/netip"
	"strings"

	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/logx"
	"github.com/amirwoolyt-maker/icedragon-vpn/core/internal/tunapi"
)

func normalizeDNSIPs(raw []string) ([]string, error) {
	if len(raw) == 0 {
		return nil, fmt.Errorf("at least one DNS server IP is required")
	}
	seen := make(map[string]bool, len(raw))
	out := make([]string, 0, len(raw))
	for _, entry := range raw {
		entry = strings.TrimSpace(entry)
		if entry == "" {
			continue
		}
		addr, err := netip.ParseAddr(entry)
		if err != nil {
			return nil, fmt.Errorf("invalid DNS IP %q: %w", entry, err)
		}
		canon := addr.Unmap().String()
		if !seen[canon] {
			seen[canon] = true
			out = append(out, canon)
		}
		if len(out) >= 4 {
			break
		}
	}
	if len(out) == 0 {
		return nil, fmt.Errorf("at least one DNS server IP is required")
	}
	return out, nil
}

func (s *Server) setSystemDNS(c *tunapi.Conn, raw []string) tunapi.Message {
	servers, err := normalizeDNSIPs(raw)
	if err != nil {
		return tunapi.Errorf(tunapi.CodeBadRequest, "%s", err.Error())
	}

	s.dnsMu.Lock()
	defer s.dnsMu.Unlock()

	s.mu.Lock()
	if s.closing {
		s.mu.Unlock()
		return tunapi.Errorf(tunapi.CodeBusy, "the service is stopping")
	}
	if s.session != nil {
		s.mu.Unlock()
		return tunapi.Errorf(tunapi.CodeBusy, "TUN session already controls DNS")
	}
	if s.dnsOwner != nil && s.dnsOwner != c {
		s.mu.Unlock()
		return tunapi.Errorf(tunapi.CodeBusy, "another client already owns system DNS")
	}
	s.dnsOwner = c
	applyFn := s.applySysDNS
	s.mu.Unlock()

	if applyFn == nil {
		applyFn = applyOSSystemDNS
	}
	if err := applyFn(servers); err != nil {
		s.mu.Lock()
		if s.dnsOwner == c {
			s.dnsOwner = nil
		}
		s.mu.Unlock()
		logx.Warn("applying OS system DNS failed: %s", logx.Err(err))
		return tunapi.Errorf(tunapi.CodeDNSFailed, "apply OS DNS: %s", err.Error())
	}
	logx.Info("OS system DNS applied servers=%v", servers)
	return tunapi.Message{Type: tunapi.TypeDNSSet, DNSServers: servers}
}

func (s *Server) clearSystemDNS(c *tunapi.Conn) tunapi.Message {
	s.dnsMu.Lock()
	defer s.dnsMu.Unlock()

	s.mu.Lock()
	owned := s.dnsOwner != nil && (c == nil || s.dnsOwner == c)
	if !owned {
		hasOther := s.dnsOwner != nil
		s.mu.Unlock()
		if hasOther {
			return tunapi.Errorf(tunapi.CodeBusy, "system DNS is owned by another client")
		}
		return tunapi.Message{Type: tunapi.TypeDNSCleared}
	}
	s.dnsOwner = nil
	clearFn := s.clearSysDNS
	s.mu.Unlock()

	if clearFn == nil {
		clearFn = clearOSSystemDNS
	}
	if err := clearFn(); err != nil {
		logx.Warn("restoring OS system DNS failed: %s", logx.Err(err))
		return tunapi.Errorf(tunapi.CodeDNSFailed, "restore OS DNS: %s", err.Error())
	}
	logx.Info("OS system DNS restored")
	return tunapi.Message{Type: tunapi.TypeDNSCleared}
}

func (s *Server) releaseSystemDNS(c *tunapi.Conn) {
	s.dnsMu.Lock()
	defer s.dnsMu.Unlock()

	s.mu.Lock()
	owned := s.dnsOwner == c
	if !owned {
		s.mu.Unlock()
		return
	}
	s.dnsOwner = nil
	clearFn := s.clearSysDNS
	s.mu.Unlock()

	if clearFn == nil {
		clearFn = clearOSSystemDNS
	}
	if err := clearFn(); err != nil {
		logx.Warn("cleaning up OS system DNS on disconnect failed: %s", logx.Err(err))
	} else {
		logx.Info("OS system DNS restored after client disconnect")
	}
}

func (s *Server) releaseAllSystemDNS() {
	s.dnsMu.Lock()
	defer s.dnsMu.Unlock()

	s.mu.Lock()
	owned := s.dnsOwner != nil
	s.dnsOwner = nil
	clearFn := s.clearSysDNS
	s.mu.Unlock()
	if !owned {
		return
	}
	if clearFn == nil {
		clearFn = clearOSSystemDNS
	}
	if err := clearFn(); err != nil {
		logx.Warn("cleaning up OS system DNS on shutdown failed: %s", logx.Err(err))
	} else {
		logx.Info("OS system DNS restored on shutdown")
	}
}
