part of 'models.dart';

/// The ProxyPass the proxy uses now (`status.pass`).
class PassInfo {
  PassInfo.fromJson(Map<String, Object?> j)
    : expiresAt = _time(j['proxy_pass_expires_at']),
      secondsUntilExpiry = _int(j['seconds_until_expiry']),
      lastError = _str(j['last_error']);

  final DateTime? expiresAt;
  final int secondsUntilExpiry;
  final String lastError;
}

/// A request the proxy refused recently: a port Mozilla's proxy does not
/// connect to (`kind` port), or a SOCKS command other than CONNECT such as
/// UDP (`kind` command).
class Notice {
  Notice.fromJson(Map<String, Object?> j)
    : kind = _str(j['kind']),
      detail = _str(j['detail']),
      hosts = [
        for (final h in (j['hosts'] as List<Object?>? ?? const [])) _str(h),
      ],
      count = _int(j['count']),
      last = _time(j['last']);

  final String kind;
  final String detail;
  final List<String> hosts;
  final int count;
  final DateTime? last;

  /// Identifies one refusal episode: a newer refusal shows the note again.
  String get key => '$kind|$detail|${last?.millisecondsSinceEpoch}';
}

/// A location from the server list (`GET /api/locations`).
class Location {
  Location.fromJson(Map<String, Object?> j)
    : code = _str(j['code']),
      name = _str(j['name']),
      city = _str(j['city']),
      server = _str(j['server']),
      recommended = _bool(j['recommended']),
      pingMs = _int(j['ping_ms']),
      // The list names it ping_error; the ping result names it error.
      pingError = _str(j['ping_error'] ?? j['error']);

  final String code;
  final String name;
  final String city;
  final String server;
  final bool recommended;

  /// The last real delay; 0 when not measured or failed.
  final int pingMs;
  final String pingError;

  bool get answered => pingMs > 0;
}

class LocationList {
  LocationList.fromJson(Map<String, Object?> j)
    : locations = [
        for (final l in (j['locations'] as List<Object?>? ?? const []))
          Location.fromJson(_map(l)),
      ],
      pingedAt = _time(j['pinged_at']);

  final List<Location> locations;
  final DateTime? pingedAt;
}

/// A line of the core's log (`GET /api/logs`).
class LogEntry {
  LogEntry.fromJson(Map<String, Object?> j)
    : id = _int(j['id']),
      time = _time(j['time']),
      level = _str(j['level']),
      message = _str(j['message']);

  final int id;
  final DateTime? time;
  final String level;
  final String message;
}

/// The routing state (`GET /api/routing`).
class RoutingInfo {
  RoutingInfo.fromJson(Map<String, Object?> j)
    : enabled = _bool(j['enabled']),
      regionRules = [
        for (final r in (j['region_rules'] as List<Object?>? ?? const []))
          _str(r),
      ],
      active = _bool(j['active']),
      summary = _str(j['summary']),
      error = _str(j['error']),
      updating = _bool(j['updating']),
      lastError = _str(j['last_error']),
      lists = [
        for (final f in (j['files'] as List<Object?>? ?? const []))
          (
            name: _str(_map(f)['name']),
            size: _int(_map(f)['size']),
            updatedAt: _time(_map(f)['updated_at']),
          ),
      ],
      source = _str(j['source']),
      sources = [
        for (final s in (j['sources'] as List<Object?>? ?? const []))
          (
            id: _str(_map(s)['id']),
            name: _str(_map(s)['name']),
            geositeUrl: _str(_map(s)['geosite_url']),
            geoipUrl: _str(_map(s)['geoip_url']),
          ),
      ];

  final bool enabled;

  /// The offered list set the lists come from; "" for lists set by hand.
  final String source;
  final List<({String id, String name, String geositeUrl, String geoipUrl})>
  sources;

  /// The Direct rules the routing region adds by itself.
  final List<String> regionRules;
  final bool active;
  final String summary;
  final String error;
  final bool updating;
  final String lastError;
  final List<({String name, int size, DateTime? updatedAt})> lists;
}

/// Where a destination goes (`POST /api/routing/test`).
class DestinationTest {
  DestinationTest.fromJson(Map<String, Object?> j)
    : host = _str(j['host']),
      route = _str(j['route']),
      rule = _str(j['rule']),
      resolved = _str(j['resolved']),
      portRefused = _bool(j['port_refused']),
      note = _str(j['note']);

  final String host;

  /// direct, proxy, or block.
  final String route;
  final String rule;
  final String resolved;
  final bool portRefused;
  final String note;
}

/// One name of the DNS test (`POST /api/dns/test`).
class DnsTestHost {
  DnsTestHost.fromJson(Map<String, Object?> j)
    : host = _str(j['host']),
      addrs = [
        for (final a in (j['addrs'] as List<Object?>? ?? const [])) _str(a),
      ],
      ms = _int(j['ms']),
      error = _str(j['error']),
      role = _str(j['role']),
      source = _str(j['source']),
      systemAddrs = [
        for (final a in (j['system_addrs'] as List<Object?>? ?? const []))
          _str(a),
      ],
      systemMs = _int(j['system_ms']),
      systemError = _str(j['system_error']),
      differs = _bool(j['differs']),
      filtered = _bool(j['filtered']);

  final String host;
  final List<String> addrs;
  final int ms;
  final String error;

  /// What the program uses the name for (Firefox Accounts, Guardian...).
  final String role;

  /// The server that answered.
  final String source;

  /// The network's own DNS's answer, to compare.
  final List<String> systemAddrs;
  final int systemMs;
  final String systemError;
  final bool differs;

  /// The network answered with a block-page address (the core decides).
  final bool filtered;
}

/// One of the proxy's connections (`GET /api/connections`): open while
/// [end] is null.
class ProxyConnection {
  ProxyConnection.fromJson(Map<String, Object?> j)
    : id = _int(j['id']),
      start = _time(j['start']),
      end = _time(j['end']),
      inbound = _str(j['inbound']),
      client = _str(j['client']),
      target = _str(j['target']),
      network = _str(j['network']),
      route = _str(j['route']),
      transport = _str(j['transport']),
      up = _int(j['up']),
      down = _int(j['down']);

  final int id;
  final DateTime? start, end;

  /// socks5, http, or tun.
  final String inbound;
  final String client, target;

  /// tcp (the proxy carries TCP only).
  final String network;

  /// vpn, direct, blocked, port (Mozilla refuses the port), or failed.
  final String route;

  /// h2 or h3, through Mozilla.
  final String transport;
  final int up, down;

  bool get open => end == null;
}

class TgProxyStats {
  TgProxyStats.fromJson(Map<String, Object?> j)
    : running = _bool(j['running']),
      listenAddr = _str(j['listen_addr']),
      socksListenAddr = _str(j['socks_listen_addr']),
      activeConns = _int(j['active_conns']),
      totalConns = _int(j['total_conns']),
      bytesUp = _int(j['bytes_up']),
      bytesDown = _int(j['bytes_down']),
      poolHits = _int(j['pool_hits']),
      poolMisses = _int(j['pool_misses']),
      mediaRescueHits = _int(j['media_rescue_hits']),
      mediaRescue = _bool(j['media_rescue']),
      fakeTlsActive = _bool(j['faketls_active']),
      mtprotoLink = _str(j['mtproto_link']),
      tmeLink = _str(j['tme_link']),
      socksLink = _str(j['socks_link']),
      lastError = _str(j['last_error']);

  final bool running;
  final String listenAddr;
  final String socksListenAddr;
  final int activeConns;
  final int totalConns;
  final int bytesUp;
  final int bytesDown;
  final int poolHits;
  final int poolMisses;
  final int mediaRescueHits;
  final bool mediaRescue;
  final bool fakeTlsActive;
  final String mtprotoLink;
  final String tmeLink;
  final String socksLink;
  final String lastError;
}

class PortConflictInfo {
  PortConflictInfo.fromJson(Map<String, Object?> j)
    : label = _str(j['label']),
      host = _str(j['host']),
      port = _int(j['port']),
      occupied = _bool(j['occupied']),
      protocol = _str(j['protocol']),
      detail = _str(j['detail']);

  final String label;
  final String host;
  final int port;
  final bool occupied;
  final String protocol;
  final String detail;
}

class TgProxyEntry {
  TgProxyEntry.fromJson(Map<String, Object?> j)
    : id = _str(j['id']),
      label = _str(j['label']),
      kind = _str(j['kind']),
      secret = _str(j['secret']),
      tlsDomain = _str(j['tls_domain']),
      tgLink = _str(j['tg_link']),
      tmeLink = _str(j['tme_link']),
      primary = _bool(j['primary']);

  final String id;
  final String label;
  final String kind;
  final String secret;
  final String tlsDomain;
  final String tgLink;
  final String tmeLink;
  final bool primary;
}

class TgProxyStatusView {
  TgProxyStatusView.fromJson(Map<String, Object?> j)
    : config = _map(j['config']),
      stats = TgProxyStats.fromJson(_map(j['stats'])),
      proxies = [
        for (final p in (j['proxies'] as List<Object?>? ?? const []))
          TgProxyEntry.fromJson(_map(p)),
      ],
      portConflicts = [
        for (final c in (j['port_conflicts'] as List<Object?>? ?? const []))
          PortConflictInfo.fromJson(_map(c)),
      ];

  final Map<String, Object?> config;
  final TgProxyStats stats;
  final List<TgProxyEntry> proxies;
  final List<PortConflictInfo> portConflicts;
}

class VpnProfile {
  VpnProfile.fromJson(Map<String, Object?> j)
    : id = _str(j['id']),
      name = _str(j['name']),
      protocol = _str(j['protocol']),
      server = _str(j['server']),
      port = _int(j['port']),
      countryCode = _str(j['country_code']),
      countryName = _str(j['country_name']),
      latencyMs = _int(j['latency_ms']),
      source = _str(j['source']),
      rawUri = _str(j['raw_uri']),
      capabilityNote = _str(j['capability_note']),
      transport = _str(j['transport']),
      tls = _bool(j['tls']),
      reality = _bool(j['reality']),
      sni = _str(j['sni']);

  final String id;
  final String name;
  final String protocol;
  final String server;
  final int port;
  final String countryCode;
  final String countryName;
  final int latencyMs;
  final String source;
  final String rawUri;
  final String capabilityNote;
  final String transport;
  final bool tls;
  final bool reality;
  final String sni;
}

class ProfileSubscription {
  ProfileSubscription.fromJson(Map<String, Object?> j)
    : id = _str(j['id']),
      name = _str(j['name']),
      url = _str(j['url']),
      profileCount = _int(j['profile_count']),
      userInfo = _str(j['user_info']);

  final String id;
  final String name;
  final String url;
  final int profileCount;
  final String userInfo;
}

class ProfileList {
  ProfileList.fromJson(Map<String, Object?> j)
    : engineMode = _str(j['engine_mode']),
      activeProfileId = _str(j['active_profile_id']),
      profiles = [
        for (final p in (j['profiles'] as List<Object?>? ?? const []))
          VpnProfile.fromJson(_map(p)),
      ],
      subscriptions = [
        for (final s in (j['subscriptions'] as List<Object?>? ?? const []))
          ProfileSubscription.fromJson(_map(s)),
      ];

  final String engineMode;
  final String activeProfileId;
  final List<VpnProfile> profiles;
  final List<ProfileSubscription> subscriptions;
}

class AutoPilotCheck {
  AutoPilotCheck.fromJson(Map<String, Object?> j)
    : name = _str(j['name']),
      category = _str(j['category']),
      ok = _bool(j['ok']),
      latencyMs = _int(j['latency_ms']),
      detail = _str(j['detail']);

  final String name;
  final String category;
  final bool ok;
  final int latencyMs;
  final String detail;
}

class AutoPilotReport {
  AutoPilotReport.fromJson(Map<String, Object?> j)
    : recommendedHelloSplit = _str(j['recommended_hello_split']),
      recommendedPort = _int(j['recommended_port']),
      port80Fallback = _bool(j['port80_fallback']),
      telegramCdnReachable = _bool(j['telegram_cdn_reachable']),
      fastestDoh = _str(j['fastest_doh']),
      summary = _str(j['summary']),
      checks = [
        for (final c in (j['checks'] as List<Object?>? ?? const []))
          AutoPilotCheck.fromJson(_map(c)),
      ];

  final String recommendedHelloSplit;
  final int recommendedPort;
  final bool port80Fallback;
  final bool telegramCdnReachable;
  final String fastestDoh;
  final String summary;
  final List<AutoPilotCheck> checks;
}

class SmartDnsPreset {
  SmartDnsPreset.fromJson(Map<String, Object?> j)
    : id = _str(j['id']),
      name = _str(j['name']),
      description = _str(j['description']),
      category = _str(j['category']),
      dohUrls = [
        for (final u in (j['doh_urls'] as List<Object?>? ?? const [])) _str(u),
      ],
      dotServers = [
        for (final t in (j['dot_servers'] as List<Object?>? ?? const []))
          _str(t),
      ],
      udpServers = [
        for (final s in (j['udp_servers'] as List<Object?>? ?? const []))
          _str(s),
      ],
      legacy = _bool(j['legacy']);

  final String id;
  final String name;
  final String description;
  final String category;
  final List<String> dohUrls;
  final List<String> dotServers;
  final List<String> udpServers;
  final bool legacy;
}

class SmartDnsState {
  SmartDnsState.fromJson(Map<String, Object?> j)
    : activePreset = _str(j['active_preset']),
      dnsServers = [
        for (final s in (j['dns_servers'] as List<Object?>? ?? const []))
          _str(s),
      ],
      presets = [
        for (final p in (j['presets'] as List<Object?>? ?? const []))
          SmartDnsPreset.fromJson(_map(p)),
      ];

  final String activePreset;
  final List<String> dnsServers;
  final List<SmartDnsPreset> presets;
}

class WindscribeAccountInfo {
  WindscribeAccountInfo.fromJson(Map<String, Object?> j)
    : id = _str(j['id']),
      username = _str(j['username']),
      label = _str(j['label']),
      displayName = _str(j['display_name']),
      isPremium = _bool(j['is_premium']),
      status = _int(j['status']),
      trafficUsed = _int(j['traffic_used']),
      trafficMax = _int(j['traffic_max']),
      usedPercent = _double(j['used_percent']),
      resetDate = _str(j['reset_date']),
      nodeCount = _int(j['node_count']),
      source = _str(j['source']),
      active = _bool(j['active']),
      hasSession = _bool(j['has_session']),
      ikev2Username = _str(j['ikev2_username']),
      ikev2Password = _str(j['ikev2_password']),
      lastError = _str(j['last_error']);

  final String id;
  final String username;
  final String label;
  final String displayName;
  final bool isPremium;
  final int status;
  final int trafficUsed;
  final int trafficMax;
  final double usedPercent;
  final String resetDate;
  final int nodeCount;
  final String source;
  final bool active;
  final bool hasSession;
  final String ikev2Username;
  final String ikev2Password;
  final String lastError;
}

class WindscribeState {
  WindscribeState.fromJson(Map<String, Object?> j)
    : activeId = _str(j['active_id']),
      addedNodes = _int(j['added_nodes']),
      protocol = _str(j['protocol']).isEmpty ? 'ikev2' : _str(j['protocol']),
      port = _int(j['port']) > 0 ? _int(j['port']) : 500,
      accounts = [
        for (final a in (j['accounts'] as List<Object?>? ?? const []))
          WindscribeAccountInfo.fromJson(_map(a)),
      ],
      profiles = [
        for (final p in (j['profiles'] as List<Object?>? ?? const []))
          VpnProfile.fromJson(_map(p)),
      ];

  final String activeId;
  final int addedNodes;
  final String protocol;
  final int port;
  final List<WindscribeAccountInfo> accounts;
  final List<VpnProfile> profiles;
}

class WindscribeProbeResult {
  WindscribeProbeResult.fromJson(Map<String, Object?> j)
    : protocol = _str(j['protocol']),
      port = _int(j['port']),
      ok = _bool(j['ok']),
      latencyMs = _int(j['latency_ms']);

  final String protocol;
  final int port;
  final bool ok;
  final int latencyMs;
}

class WindscribeProbeReport {
  WindscribeProbeReport.fromJson(Map<String, Object?> j)
    : nodeName = _str(j['node_name']),
      nodeHostname = _str(j['node_hostname']),
      bestProtocol = _str(j['best_protocol']),
      bestPort = _int(j['best_port']),
      bestMs = _int(j['best_ms']),
      results = [
        for (final r in (j['results'] as List<Object?>? ?? const []))
          WindscribeProbeResult.fromJson(_map(r)),
      ];

  final String nodeName;
  final String nodeHostname;
  final String bestProtocol;
  final int bestPort;
  final int bestMs;
  final List<WindscribeProbeResult> results;
}
