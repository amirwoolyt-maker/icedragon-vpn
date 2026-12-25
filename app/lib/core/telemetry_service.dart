import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../app_info.dart' show appVersion, proLicensingApi;
import '../app_settings.dart';
import 'core_controller.dart';
import 'models.dart';

/// Sends lightweight, anonymous usage heartbeats to the bot Worker so the
/// admin panel can show active devices, OS/app versions, and aggregate data
/// usage without collecting any personal data, IPs, emails, or account info.
class TelemetryService {
  TelemetryService._();

  static bool _started = false;
  static bool _sending = false;
  static Timer? _timer;
  static DateTime? _lastSentAt;
  static int _lastBytesTotal = -1;

  static const _interval = Duration(minutes: 30);
  static const _minResendGap = Duration(hours: 6);

  static void start(AppSettings settings, CoreController core) {
    if (_started) return;
    _started = true;
    // Initial check-in shortly after startup so launch doesn't block.
    Timer(const Duration(seconds: 5), () {
      unawaited(sendHeartbeat(settings, core, force: true));
    });
    _timer = Timer.periodic(_interval, (_) {
      unawaited(sendHeartbeat(settings, core));
    });
  }

  static void stop() {
    _timer?.cancel();
    _timer = null;
    _started = false;
  }

  static Future<void> sendHeartbeat(
    AppSettings settings,
    CoreController core, {
    bool force = false,
  }) async {
    if (_sending) return;
    final deviceId = settings.deviceId.trim();
    if (deviceId.isEmpty) return;

    final status = core.status;
    final up = status?.traffic?.up ?? 0;
    final down = status?.traffic?.down ?? 0;
    final total = up + down;
    final now = DateTime.now();
    if (!force &&
        _lastSentAt != null &&
        now.difference(_lastSentAt!) < _minResendGap &&
        total == _lastBytesTotal) {
      return;
    }

    _sending = true;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final uri = Uri.parse('$proLicensingApi/telemetry/heartbeat');
      final req = await client.postUrl(uri).timeout(const Duration(seconds: 8));
      req.headers.contentType = ContentType.json;
      final mode = switch (status?.state.phase) {
        Phase.running => status?.engineMode == 'tg_proxy' ? 'tg_proxy' : 'vpn',
        final p? when p != Phase.unknown => p.name,
        _ => 'off',
      };
      final payload = <String, Object?>{
        'device_id': deviceId,
        'platform': Platform.operatingSystem,
        'os': Platform.operatingSystemVersion,
        'app_version': appVersion,
        'engine': status?.engineMode ?? '',
        'mode': mode,
        'bytes_up': up,
        'bytes_down': down,
        'is_pro': settings.proActive,
      };
      req.write(jsonEncode(payload));
      final res = await req.close().timeout(const Duration(seconds: 8));
      await res.drain<void>().timeout(const Duration(seconds: 8));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        _lastSentAt = now;
        _lastBytesTotal = total;
      }
    } catch (_) {
      // Telemetry is strictly best-effort and never interrupts the user.
    } finally {
      client.close(force: true);
      _sending = false;
    }
  }
}
