package profiles

// SmartDNSPreset defines a preconfigured DNS profile (DoH, DoT, or UDP).
type SmartDNSPreset struct {
	ID          string   `json:"id"`
	Name        string   `json:"name"`
	Description string   `json:"description"`
	DoHURLs     []string `json:"doh_urls"`
	DoTServers  []string `json:"dot_servers,omitempty"`
	UDPServers  []string `json:"udp_servers"`
	Category    string   `json:"category"` // fast_global | privacy | ai | gaming | sanction_bypass
	Legacy      bool     `json:"legacy,omitempty"`
}

// BuiltinSmartDNSPresets returns the complete consolidated catalog of both
// legacy and modern DNS presets across Fast & Global, Privacy & AdBlock,
// AI & Streaming Unlock, Sanction Bypass, and Gaming categories.
func BuiltinSmartDNSPresets() []SmartDNSPreset {
	return []SmartDNSPreset{
		{
			ID:          "cloudflare",
			Name:        "Cloudflare DNS",
			Description: "Ultra-fast global encrypted DoH DNS without filtering",
			DoHURLs:     []string{"https://cloudflare-dns.com/dns-query", "https://1.1.1.1/dns-query"},
			UDPServers:  []string{"1.1.1.1", "1.0.0.1"},
			Category:    "fast_global",
			Legacy:      true,
		},
		{
			ID:          "cloudflare_dot",
			Name:        "Cloudflare DoT",
			Description: "Cloudflare DNS-over-TLS on port 853",
			DoTServers:  []string{"tls://1.1.1.1:853", "tls://1.0.0.1:853"},
			UDPServers:  []string{"1.1.1.1", "1.0.0.1"},
			Category:    "fast_global",
			Legacy:      true,
		},
		{
			ID:          "google",
			Name:        "Google Public DNS",
			Description: "Reliable high-uptime global Anycast DNS and DoH",
			DoHURLs:     []string{"https://dns.google/dns-query", "https://8.8.8.8/dns-query"},
			UDPServers:  []string{"8.8.8.8", "8.8.4.4"},
			Category:    "fast_global",
			Legacy:      true,
		},
		{
			ID:          "quad9",
			Name:        "Quad9 Secure",
			Description: "Encrypted DNS with automatic malware and phishing protection",
			DoHURLs:     []string{"https://dns.quad9.net/dns-query", "https://9.9.9.9/dns-query"},
			UDPServers:  []string{"9.9.9.9", "149.112.112.112"},
			Category:    "privacy",
			Legacy:      true,
		},
		{
			ID:          "opendns",
			Name:        "OpenDNS",
			Description: "Cisco Anycast DNS with phishing protection",
			DoHURLs:     []string{"https://doh.opendns.com/dns-query"},
			UDPServers:  []string{"208.67.222.222", "208.67.220.220"},
			Category:    "privacy",
			Legacy:      true,
		},
		{
			ID:          "cleanbrowsing",
			Name:        "CleanBrowsing Family",
			Description: "Family-safe DNS filtering malicious and adult domains",
			DoHURLs:     []string{"https://doh.cleanbrowsing.org/doh/family-filter/"},
			UDPServers:  []string{"185.228.168.168", "185.228.169.168"},
			Category:    "privacy",
			Legacy:      true,
		},
		{
			ID:          "adguard",
			Name:        "AdGuard DNS",
			Description: "Encrypted DoH blocking ads, trackers, and analytics",
			DoHURLs:     []string{"https://dns.adguard-dns.com/dns-query"},
			UDPServers:  []string{"94.140.14.14", "94.140.15.15"},
			Category:    "privacy",
		},
		{
			ID:          "adguard_family",
			Name:        "AdGuard Family",
			Description: "AdGuard filtering plus safe search & adult blocking",
			DoHURLs:     []string{"https://family.adguard-dns.com/dns-query"},
			UDPServers:  []string{"94.140.14.15", "94.140.15.16"},
			Category:    "privacy",
			Legacy:      true,
		},
		{
			ID:          "nextdns",
			Name:        "NextDNS",
			Description: "Low-latency customizable privacy DNS & DoH",
			DoHURLs:     []string{"https://dns.nextdns.io/dns-query"},
			UDPServers:  []string{"45.90.28.167", "45.90.30.167"},
			Category:    "privacy",
			Legacy:      true,
		},
		{
			ID:          "controld",
			Name:        "Control D Unfiltered",
			Description: "Unfiltered fast DoH DNS",
			DoHURLs:     []string{"https://freedns.controld.com/p0"},
			UDPServers:  []string{"76.76.2.0", "76.76.10.0"},
			Category:    "privacy",
			Legacy:      true,
		},
		{
			ID:          "uncensored",
			Name:        "UncensoredDNS",
			Description: "No-logging European uncensored DNS over HTTPS",
			DoHURLs:     []string{"https://anycast.uncensoreddns.org/dns-query"},
			UDPServers:  []string{"91.239.100.100", "89.233.43.71"},
			Category:    "privacy",
			Legacy:      true,
		},
		{
			ID:          "verisign",
			Name:        "Verisign Public DNS",
			Description: "Stable no-redirect public recursive DNS",
			UDPServers:  []string{"64.6.64.6", "64.6.65.6"},
			Category:    "fast_global",
			Legacy:      true,
		},
		{
			ID:          "comodo",
			Name:        "Comodo Secure DNS",
			Description: "Malware and phishing domain screening",
			UDPServers:  []string{"8.26.56.26", "8.20.247.20"},
			Category:    "privacy",
			Legacy:      true,
		},
		{
			ID:          "neustar",
			Name:        "Neustar UltraDNS",
			Description: "Enterprise Anycast public resolver",
			UDPServers:  []string{"156.154.70.1", "156.154.71.1"},
			Category:    "fast_global",
			Legacy:      true,
		},
		{
			ID:          "comss_ai",
			Name:        "Comss.one AI Unlock",
			Description: "SmartDNS for AI tools & streaming services (ChatGPT, Claude, Gemini)",
			DoHURLs:     []string{"https://dns.comss.one/dns-query"},
			UDPServers:  []string{"195.133.25.16", "92.223.109.31"},
			Category:    "ai",
		},
		{
			ID:          "shecan",
			Name:        "Shecan (Anti-Sanction)",
			Description: "Developer & Iran anti-sanction DNS proxy",
			DoHURLs:     []string{"https://free.shecan.ir/dns-query"},
			UDPServers:  []string{"178.22.122.100", "185.51.200.2"},
			Category:    "sanction_bypass",
			Legacy:      true,
		},
		{
			ID:          "begzar",
			Name:        "Begzar (Anti-Sanction)",
			Description: "Iran anti-sanction bypass DNS for developer & cloud services",
			UDPServers:  []string{"185.55.226.26", "185.55.225.25"},
			Category:    "sanction_bypass",
			Legacy:      true,
		},
		{
			ID:          "dns403",
			Name:        "403.online",
			Description: "Anti-sanction bypass DNS for repositories, Docker & cloud platforms",
			UDPServers:  []string{"10.202.10.202", "10.202.10.102"},
			Category:    "sanction_bypass",
			Legacy:      true,
		},
		{
			ID:          "electro",
			Name:        "Electro Gaming & Bypass",
			Description: "Low-jitter DNS for online games & anti-sanction routing",
			UDPServers:  []string{"78.157.42.100", "78.157.42.101"},
			Category:    "gaming",
			Legacy:      true,
		},
		{
			ID:          "radar",
			Name:        "Radar Game",
			Description: "Gaming latency & anti-sanction resolver",
			UDPServers:  []string{"10.202.10.10", "10.202.10.11"},
			Category:    "gaming",
			Legacy:      true,
		},
	}
}
