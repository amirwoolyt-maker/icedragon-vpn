/// Consolidated Legacy + New SmartDNS Catalog.
///
/// Preserves EVERY existing/legacy preset (`_homeDnsPresets`, `_dnsPresets`,
/// `BuiltinSmartDNSPresets()`, web `DNS_PRESETS`) and categorizes them cleanly
/// alongside Automatic Smart DNS and Custom DNS.
enum DnsCategory {
  smart,
  fastGlobal,
  privacy,
  sanctionBypass,
  ai,
  gaming,
  custom,
}

class DnsCatalogEntry {
  const DnsCatalogEntry({
    required this.id,
    required this.name,
    required this.description,
    required this.category,
    required this.protocolLabel,
    this.dohUrls = const [],
    this.dotServers = const [],
    this.udpServers = const [],
    this.isLegacy = false,
    this.isNewSmart = false,
  });

  final String id;
  final String name;
  final String description;
  final DnsCategory category;
  final String protocolLabel; // Auto | DoH | DoT | UDP | Custom
  final List<String> dohUrls;
  final List<String> dotServers;
  final List<String> udpServers;
  final bool isLegacy;
  final bool isNewSmart;

  /// Canonical specs suitable for Core `/api/smartdns`, `/api/dns/system`, and
  /// `config.DNS.Servers`.
  List<String> get resolverSpecs => [
    ...dohUrls,
    ...dotServers,
    ...udpServers,
  ];

  /// Literal IPv4/IPv6 servers usable by Android VpnService & OS fallback.
  List<String> get fallbackIps => List<String>.unmodifiable(udpServers);
}

class DnsCatalog {
  static const DnsCatalogEntry automaticEntry = DnsCatalogEntry(
    id: 'auto',
    name: 'Automatic (Smart Probe)',
    description:
        'Parallel latency, packet-loss & anti-poisoning verification across healthy servers with failover',
    category: DnsCategory.smart,
    protocolLabel: 'Auto',
    udpServers: ['1.1.1.1', '8.8.8.8', '9.9.9.9'],
    isLegacy: true,
    isNewSmart: true,
  );

  static const DnsCatalogEntry customEntry = DnsCatalogEntry(
    id: 'custom',
    name: 'Custom DNS',
    description:
        'Enter custom IPv4, IPv6, DoH (https://...), or DoT (tls://...) addresses',
    category: DnsCategory.custom,
    protocolLabel: 'Custom',
    isLegacy: true,
  );

  /// Complete merged list combining ALL legacy and newly added providers.
  static const List<DnsCatalogEntry> builtinProviders = [
    // Fast & Global
    DnsCatalogEntry(
      id: 'cloudflare',
      name: 'Cloudflare',
      description: 'Ultra-fast global encrypted DoH DNS without filtering',
      category: DnsCategory.fastGlobal,
      protocolLabel: 'DoH',
      dohUrls: [
        'https://cloudflare-dns.com/dns-query',
        'https://1.1.1.1/dns-query',
      ],
      udpServers: ['1.1.1.1', '1.0.0.1'],
      isLegacy: true,
      isNewSmart: true,
    ),
    DnsCatalogEntry(
      id: 'cloudflare_dot',
      name: 'Cloudflare DoT',
      description: 'Cloudflare DNS-over-TLS on port 853',
      category: DnsCategory.fastGlobal,
      protocolLabel: 'DoT',
      dotServers: ['tls://1.1.1.1:853', 'tls://1.0.0.1:853'],
      udpServers: ['1.1.1.1', '1.0.0.1'],
      isLegacy: true,
    ),
    DnsCatalogEntry(
      id: 'google',
      name: 'Google DNS',
      description: 'Reliable high-uptime global Anycast DNS and DoH',
      category: DnsCategory.fastGlobal,
      protocolLabel: 'DoH',
      dohUrls: ['https://dns.google/dns-query', 'https://8.8.8.8/dns-query'],
      udpServers: ['8.8.8.8', '8.8.4.4'],
      isLegacy: true,
      isNewSmart: true,
    ),
    DnsCatalogEntry(
      id: 'verisign',
      name: 'Verisign Public DNS',
      description: 'Stable no-redirect public recursive DNS',
      category: DnsCategory.fastGlobal,
      protocolLabel: 'UDP',
      udpServers: ['64.6.64.6', '64.6.65.6'],
      isLegacy: true,
    ),
    DnsCatalogEntry(
      id: 'neustar',
      name: 'Neustar UltraDNS',
      description: 'Enterprise Anycast public resolver',
      category: DnsCategory.fastGlobal,
      protocolLabel: 'UDP',
      udpServers: ['156.154.70.1', '156.154.71.1'],
      isLegacy: true,
    ),

    // Privacy & AdBlock
    DnsCatalogEntry(
      id: 'quad9',
      name: 'Quad9',
      description: 'Encrypted DNS with automatic malware and phishing protection',
      category: DnsCategory.privacy,
      protocolLabel: 'DoH',
      dohUrls: ['https://dns.quad9.net/dns-query', 'https://9.9.9.9/dns-query'],
      udpServers: ['9.9.9.9', '149.112.112.112'],
      isLegacy: true,
      isNewSmart: true,
    ),
    DnsCatalogEntry(
      id: 'adguard',
      name: 'AdGuard DNS',
      description: 'Encrypted DoH blocking ads, trackers, and analytics',
      category: DnsCategory.privacy,
      protocolLabel: 'DoH',
      dohUrls: ['https://dns.adguard-dns.com/dns-query'],
      udpServers: ['94.140.14.14', '94.140.15.15'],
      isLegacy: true,
      isNewSmart: true,
    ),
    DnsCatalogEntry(
      id: 'adguard_family',
      name: 'AdGuard Family',
      description: 'AdGuard filtering plus safe search & adult blocking',
      category: DnsCategory.privacy,
      protocolLabel: 'DoH',
      dohUrls: ['https://family.adguard-dns.com/dns-query'],
      udpServers: ['94.140.14.15', '94.140.15.16'],
      isLegacy: true,
    ),
    DnsCatalogEntry(
      id: 'nextdns',
      name: 'NextDNS',
      description: 'Low-latency customizable privacy DNS & DoH',
      category: DnsCategory.privacy,
      protocolLabel: 'DoH',
      dohUrls: ['https://dns.nextdns.io/dns-query'],
      udpServers: ['45.90.28.167', '45.90.30.167'],
      isLegacy: true,
    ),
    DnsCatalogEntry(
      id: 'opendns',
      name: 'OpenDNS',
      description: 'Cisco Anycast DNS with phishing protection',
      category: DnsCategory.privacy,
      protocolLabel: 'DoH',
      dohUrls: ['https://doh.opendns.com/dns-query'],
      udpServers: ['208.67.222.222', '208.67.220.220'],
      isLegacy: true,
    ),
    DnsCatalogEntry(
      id: 'cleanbrowsing',
      name: 'CleanBrowsing Family',
      description: 'Family-safe DNS filtering malicious and adult domains',
      category: DnsCategory.privacy,
      protocolLabel: 'DoH',
      dohUrls: ['https://doh.cleanbrowsing.org/doh/family-filter/'],
      udpServers: ['185.228.168.168', '185.228.169.168'],
      isLegacy: true,
    ),
    DnsCatalogEntry(
      id: 'controld',
      name: 'Control D Unfiltered',
      description: 'Unfiltered fast DoH DNS',
      category: DnsCategory.privacy,
      protocolLabel: 'DoH',
      dohUrls: ['https://freedns.controld.com/p0'],
      udpServers: ['76.76.2.0', '76.76.10.0'],
      isLegacy: true,
    ),
    DnsCatalogEntry(
      id: 'uncensored',
      name: 'UncensoredDNS',
      description: 'No-logging European uncensored DNS over HTTPS',
      category: DnsCategory.privacy,
      protocolLabel: 'DoH',
      dohUrls: ['https://anycast.uncensoreddns.org/dns-query'],
      udpServers: ['91.239.100.100', '89.233.43.71'],
      isLegacy: true,
    ),
    DnsCatalogEntry(
      id: 'comodo',
      name: 'Comodo Secure DNS',
      description: 'Malware and phishing domain screening',
      category: DnsCategory.privacy,
      protocolLabel: 'UDP',
      udpServers: ['8.26.56.26', '8.20.247.20'],
      isLegacy: true,
    ),

    // AI & Streaming Unlock
    DnsCatalogEntry(
      id: 'comss_ai',
      name: 'Comss.one AI Unlock',
      description:
          'SmartDNS for AI tools & streaming services (ChatGPT, Claude, Gemini)',
      category: DnsCategory.ai,
      protocolLabel: 'DoH',
      dohUrls: ['https://dns.comss.one/dns-query'],
      udpServers: ['195.133.25.16', '92.223.109.31'],
      isNewSmart: true,
    ),

    // Sanction Bypass
    DnsCatalogEntry(
      id: 'shecan',
      name: 'Shecan (Anti-Sanction)',
      description: 'Developer & Iran anti-sanction DNS proxy',
      category: DnsCategory.sanctionBypass,
      protocolLabel: 'DoH',
      dohUrls: ['https://free.shecan.ir/dns-query'],
      udpServers: ['178.22.122.100', '185.51.200.2'],
      isLegacy: true,
      isNewSmart: true,
    ),
    DnsCatalogEntry(
      id: 'begzar',
      name: 'Begzar (Anti-Sanction)',
      description: 'Iran anti-sanction bypass DNS for developer & cloud services',
      category: DnsCategory.sanctionBypass,
      protocolLabel: 'UDP',
      udpServers: ['185.55.226.26', '185.55.225.25'],
      isLegacy: true,
    ),
    DnsCatalogEntry(
      id: 'dns403',
      name: '403.online',
      description:
          'Anti-sanction bypass DNS for repositories, Docker & cloud platforms',
      category: DnsCategory.sanctionBypass,
      protocolLabel: 'UDP',
      udpServers: ['10.202.10.202', '10.202.10.102'],
      isLegacy: true,
      isNewSmart: true,
    ),

    // Gaming & Low-Jitter
    DnsCatalogEntry(
      id: 'electro',
      name: 'Electro (Gaming & Bypass)',
      description: 'Low-jitter DNS for online games & anti-sanction routing',
      category: DnsCategory.gaming,
      protocolLabel: 'UDP',
      udpServers: ['78.157.42.100', '78.157.42.101'],
      isLegacy: true,
    ),
    DnsCatalogEntry(
      id: 'radar',
      name: 'Radar Game',
      description: 'Gaming latency & anti-sanction resolver',
      category: DnsCategory.gaming,
      protocolLabel: 'UDP',
      udpServers: ['10.202.10.10', '10.202.10.11'],
      isLegacy: true,
    ),
  ];

  static String categoryLabel(DnsCategory cat) => switch (cat) {
    DnsCategory.smart => 'Smart Automatic',
    DnsCategory.fastGlobal => 'Fast & Global',
    DnsCategory.privacy => 'Privacy & AdBlock',
    DnsCategory.sanctionBypass => 'Sanction Bypass',
    DnsCategory.ai => 'AI & Streaming',
    DnsCategory.gaming => 'Gaming',
    DnsCategory.custom => 'Custom',
  };

  static DnsCategory parseCategory(String raw) => switch (raw) {
    'fast_global' => DnsCategory.fastGlobal,
    'privacy' => DnsCategory.privacy,
    'sanction_bypass' => DnsCategory.sanctionBypass,
    'ai' => DnsCategory.ai,
    'gaming' => DnsCategory.gaming,
    'custom' => DnsCategory.custom,
    _ => DnsCategory.privacy,
  };

  static DnsCatalogEntry? findById(String id) {
    if (id == 'auto') return automaticEntry;
    if (id == 'custom') return customEntry;
    for (final p in builtinProviders) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// Finds the best matching catalog ID given legacy `homeDnsName` / servers.
  static String matchPresetId(String name, List<String> servers) {
    final low = name.trim().toLowerCase();
    if (low == 'automatic' || low.startsWith('auto')) return 'auto';
    if (low == 'custom') return 'custom';
    for (final p in builtinProviders) {
      if (p.name.toLowerCase() == low || p.id == low) return p.id;
    }
    for (final s in servers) {
      final cleaned = s.trim().toLowerCase();
      for (final p in builtinProviders) {
        if (p.resolverSpecs.any((r) => r.toLowerCase() == cleaned)) {
          return p.id;
        }
      }
    }
    return servers.isEmpty ? 'auto' : 'custom';
  }
}
