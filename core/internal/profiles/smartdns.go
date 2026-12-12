package profiles

// SmartDNSPreset defines a preconfigured privacy or bypass DNS profile.
type SmartDNSPreset struct {
	ID          string   `json:"id"`
	Name        string   `json:"name"`
	Description string   `json:"description"`
	DoHURLs     []string `json:"doh_urls"`
	UDPServers  []string `json:"udp_servers"`
	Category    string   `json:"category"` // privacy | ai | gaming | sanction_bypass
}

// BuiltinSmartDNSPresets returns curated DNS options matching local bypass
// and SmartDNS needs without storing user credentials or remote fetch dependencies.
func BuiltinSmartDNSPresets() []SmartDNSPreset {
	return []SmartDNSPreset{
		{
			ID:          "cloudflare",
			Name:        "Cloudflare Privacy",
			Description: "Standard low-latency Anycast DoH (1.1.1.1)",
			DoHURLs:     []string{"https://cloudflare-dns.com/dns-query", "https://1.1.1.1/dns-query"},
			UDPServers:  []string{"1.1.1.1", "1.0.0.1"},
			Category:    "privacy",
		},
		{
			ID:          "quad9",
			Name:        "Quad9 Security",
			Description: "Threat-blocking privacy DNS without logging (9.9.9.9)",
			DoHURLs:     []string{"https://dns.quad9.net/dns-query"},
			UDPServers:  []string{"9.9.9.9", "149.112.112.112"},
			Category:    "privacy",
		},
		{
			ID:          "adguard",
			Name:        "AdGuard Ad-Block",
			Description: "System-wide ad and tracker blocking via DNS",
			DoHURLs:     []string{"https://dns.adguard-dns.com/dns-query"},
			UDPServers:  []string{"94.140.14.14", "94.140.15.15"},
			Category:    "privacy",
		},
		{
			ID:          "comss_ai",
			Name:        "SmartDNS AI Unlock (Comss)",
			Description: "SmartDNS optimized for ChatGPT, Claude, Gemini and developer services",
			DoHURLs:     []string{"https://dns.comss.one/dns-query"},
			UDPServers:  []string{"83.220.169.155", "195.133.25.16"},
			Category:    "ai",
		},
		{
			ID:          "shecan",
			Name:        "Shecan (Sanction Bypass)",
			Description: "SmartDNS for developer/gaming sanction bypass in Iran",
			DoHURLs:     []string{"https://free.shecan.ir/dns-query"},
			UDPServers:  []string{"178.22.122.100", "185.51.200.2"},
			Category:    "sanction_bypass",
		},
		{
			ID:          "dns403",
			Name:        "403.online (Sanction Bypass)",
			Description: "Sanction-bypass DNS for games, repositories, and cloud services",
			DoHURLs:     []string{"https://dns.403.online/dns-query"},
			UDPServers:  []string{"10.202.10.202", "10.202.10.102"},
			Category:    "sanction_bypass",
		},
		{
			ID:          "google",
			Name:        "Google Public DNS",
			Description: "Global Anycast DoH resolver (8.8.8.8)",
			DoHURLs:     []string{"https://dns.google/dns-query"},
			UDPServers:  []string{"8.8.8.8", "8.8.4.4"},
			Category:    "privacy",
		},
	}
}
