/// Models for deterministic Smart Automatic DNS probing and Core OS System DNS.
class DnsProbeCandidateView {
  const DnsProbeCandidateView({
    required this.id,
    required this.name,
    required this.category,
    required this.protocol,
    required this.endpoint,
    required this.resolverSpecs,
    required this.udpServers,
    required this.healthy,
    required this.poisoned,
    required this.latencyMs,
    required this.lossPercent,
    required this.error,
  });

  factory DnsProbeCandidateView.fromJson(Map<String, Object?> json) =>
      DnsProbeCandidateView(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        category: json['category'] as String? ?? '',
        protocol: json['protocol'] as String? ?? 'UDP',
        endpoint: json['endpoint'] as String? ?? '',
        resolverSpecs: _strList(json['resolver_specs']),
        udpServers: _strList(json['udp_servers']),
        healthy: json['healthy'] as bool? ?? false,
        poisoned: json['poisoned'] as bool? ?? false,
        latencyMs: (json['latency_ms'] as num?)?.toInt() ?? 0,
        lossPercent: (json['loss_percent'] as num?)?.toInt() ?? 100,
        error: json['error'] as String? ?? '',
      );

  final String id;
  final String name;
  final String category;
  final String protocol;
  final String endpoint;
  final List<String> resolverSpecs;
  final List<String> udpServers;
  final bool healthy;
  final bool poisoned;
  final int latencyMs;
  final int lossPercent;
  final String error;
}

class SmartDnsAutoResult {
  const SmartDnsAutoResult({
    required this.selectedId,
    required this.selectedName,
    required this.protocol,
    required this.endpoint,
    required this.latencyMs,
    required this.lossPercent,
    required this.resolverSpecs,
    required this.udpServers,
    required this.fallbackIds,
    required this.fallbackSpecs,
    required this.ranked,
    required this.healthyCount,
  });

  factory SmartDnsAutoResult.fromJson(Map<String, Object?> json) =>
      SmartDnsAutoResult(
        selectedId: json['selected_id'] as String? ?? '',
        selectedName: json['selected_name'] as String? ?? '',
        protocol: json['protocol'] as String? ?? 'DoH',
        endpoint: json['endpoint'] as String? ?? '',
        latencyMs: (json['latency_ms'] as num?)?.toInt() ?? 0,
        lossPercent: (json['loss_percent'] as num?)?.toInt() ?? 0,
        resolverSpecs: _strList(json['resolver_specs']),
        udpServers: _strList(json['udp_servers']),
        fallbackIds: _strList(json['fallback_ids']),
        fallbackSpecs: _strList(json['fallback_specs']),
        ranked: [
          for (final item in (json['ranked'] as List<Object?>? ?? const []))
            if (item is Map<String, Object?>)
              DnsProbeCandidateView.fromJson(item),
        ],
        healthyCount: (json['healthy_count'] as num?)?.toInt() ?? 0,
      );

  final String selectedId;
  final String selectedName;
  final String protocol;
  final String endpoint;
  final int latencyMs;
  final int lossPercent;
  final List<String> resolverSpecs;
  final List<String> udpServers;
  final List<String> fallbackIds;
  final List<String> fallbackSpecs;
  final List<DnsProbeCandidateView> ranked;
  final int healthyCount;
}

class SystemDnsStatus {
  const SystemDnsStatus({
    required this.active,
    required this.mode,
    required this.scope,
    required this.presetId,
    required this.presetName,
    required this.protocol,
    required this.latencyMs,
    required this.lossPercent,
    required this.listenAddr,
    required this.upstreamSpecs,
    required this.udpServers,
    required this.fallbackReason,
    this.autoProbe,
  });

  factory SystemDnsStatus.fromJson(Map<String, Object?> json) =>
      SystemDnsStatus(
        active: json['active'] as bool? ?? false,
        mode: json['mode'] as String? ?? '',
        scope: json['scope'] as String? ?? '',
        presetId: json['preset_id'] as String? ?? '',
        presetName: json['preset_name'] as String? ?? '',
        protocol: json['protocol'] as String? ?? '',
        latencyMs: (json['latency_ms'] as num?)?.toInt() ?? 0,
        lossPercent: (json['loss_percent'] as num?)?.toInt() ?? 0,
        listenAddr: json['listen_addr'] as String? ?? '',
        upstreamSpecs: _strList(json['upstream_specs']),
        udpServers: _strList(json['udp_servers']),
        fallbackReason: json['fallback_reason'] as String? ?? '',
        autoProbe: json['auto_probe'] is Map<String, Object?>
            ? SmartDnsAutoResult.fromJson(
                json['auto_probe'] as Map<String, Object?>,
              )
            : null,
      );

  final bool active;
  final String mode;
  final String scope;
  final String presetId;
  final String presetName;
  final String protocol;
  final int latencyMs;
  final int lossPercent;
  final String listenAddr;
  final List<String> upstreamSpecs;
  final List<String> udpServers;
  final String fallbackReason;
  final SmartDnsAutoResult? autoProbe;
}

List<String> _strList(Object? raw) => raw is List
    ? [for (final item in raw) item.toString()]
    : const [];
