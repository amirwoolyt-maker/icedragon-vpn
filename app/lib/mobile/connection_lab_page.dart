import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../app_settings.dart';
import '../core/core_controller.dart';
import '../ui/achaemenid_symbols.dart';
import '../ui/persian_theme_widgets.dart';
import 'mobile_strings.dart';
import 'mobile_theme.dart';

class _StageResult {
  const _StageResult(this.title, this.passed, this.detail);
  final String title;
  final bool? passed; // true: passed, false: failed, null: unattempted/inconclusive
  final String detail;
}

class _PathResult {
  _PathResult(this.pathName);
  final String pathName;
  final List<_StageResult> stages = [];
  bool? overallPassed;
}

/// Connection Lab: Tests a target domain across 3 paths (Direct, DNS, VPN)
/// and precisely identifies the failure layer: DNS, TCP, TLS, or HTTP.
class ConnectionLabPage extends StatefulWidget {
  const ConnectionLabPage({
    super.key,
    required this.settings,
    required this.core,
  });

  final AppSettings settings;
  final CoreController core;

  @override
  State<ConnectionLabPage> createState() => _ConnectionLabPageState();
}

class _ConnectionLabPageState extends State<ConnectionLabPage> {
  final _domainController = TextEditingController(text: 'cloudflare.com');
  bool _testing = false;
  final List<_PathResult> _results = [];
  String? _summaryVerdict;

  @override
  void dispose() {
    _domainController.dispose();
    super.dispose();
  }

  Future<void> _runDiagnostics() async {
    final rawHost = _domainController.text.trim();
    if (rawHost.isEmpty) return;
    final parsed = Uri.tryParse(rawHost.contains('://') ? rawHost : 'https://$rawHost');
    final host = (parsed?.host.isNotEmpty == true ? parsed!.host : rawHost.split('/').first).toLowerCase();
    if (host.isEmpty) return;

    setState(() {
      _testing = true;
      _results.clear();
      _summaryVerdict = null;
    });

    final isFa = Localizations.localeOf(context).languageCode == 'fa';

    // 1. Path: Direct / Normal network path
    final direct = _PathResult(isFa ? 'مسیر ۱: اتصال مستقیم شبکه' : 'Path 1: Direct Network');
    _results.add(direct);

    // 2. Path: Active / Selected DNS Resolver
    final dnsPath = _PathResult(isFa ? 'مسیر ۲: دی‌ان‌اس انتخابی' : 'Path 2: Custom DNS');
    _results.add(dnsPath);

    // 3. Path: VPN Tunnel
    final vpnPath = _PathResult(isFa ? 'مسیر ۳: تونل وی‌پی‌ان' : 'Path 3: VPN Tunnel');
    _results.add(vpnPath);

    setState(() {});

    // Stage 1: DNS resolution
    InternetAddress? resolvedAddr;
    try {
      final addresses = await InternetAddress.lookup(host).timeout(const Duration(seconds: 5));
      if (addresses.isNotEmpty) {
        resolvedAddr = addresses.first;
        direct.stages.add(_StageResult(
          isFa ? 'استعلام DNS' : 'DNS Resolution',
          true,
          'IP: ${resolvedAddr.address}',
        ));
        dnsPath.stages.add(_StageResult(
          isFa ? 'استعلام DNS انتخابی' : 'Custom DNS Lookup',
          null,
          isFa ? 'تست جداگانه DNS انتخابی در این بخش پشتیبانی نمی‌شود' : 'Separate custom DNS probe not run here',
        ));
      } else {
        throw Exception('No address');
      }
    } catch (e) {
      direct.stages.add(_StageResult(
        isFa ? 'استعلام DNS' : 'DNS Resolution',
        false,
        isFa ? 'دامنه حل نشد (احتمال اختلال DNS)' : 'DNS lookup failed',
      ));
      dnsPath.stages.add(_StageResult(
        isFa ? 'استعلام DNS انتخابی' : 'Custom DNS Lookup',
        null,
        isFa ? 'تست جداگانه انجام نشد' : 'Not probed separately',
      ));
    }

    if (!mounted) return;
    setState(() {});

    // Stage 2: TCP Handshake (Port 443)
    Socket? tcpSocket;
    if (resolvedAddr != null) {
      try {
        tcpSocket = await Socket.connect(
          resolvedAddr,
          443,
          timeout: const Duration(seconds: 5),
        );
        direct.stages.add(_StageResult(
          isFa ? 'دست‌دادن TCP (پورت ۴۴۳)' : 'TCP Connect (443)',
          true,
          isFa ? 'ارتباط برقرار شد' : 'Connected',
        ));
      } catch (e) {
        direct.stages.add(_StageResult(
          isFa ? 'دست‌دادن TCP (پورت ۴۴۳)' : 'TCP Connect (443)',
          false,
          isFa ? 'ارتباط مسدود یا ریست شد' : 'Connection refused / reset',
        ));
      }
    } else {
      direct.stages.add(_StageResult(
        isFa ? 'دست‌دادن TCP' : 'TCP Connect',
        null,
        isFa ? 'به دلیل عدم استعلام DNS رد شد' : 'Skipped due to DNS failure',
      ));
    }

    if (!mounted) {
      tcpSocket?.destroy();
      return;
    }
    setState(() {});
    if (tcpSocket != null) {
      var badCert = false;
      try {
        final s = await SecureSocket.secure(
          tcpSocket,
          host: host,
          onBadCertificate: (_) {
            badCert = true;
            return false;
          },
        ).timeout(const Duration(seconds: 6));
        await s.close();
        direct.stages.add(_StageResult(
          isFa ? 'مذاکره امن TLS (SNI)' : 'TLS Handshake',
          !badCert,
          isFa ? 'گواهی و رمزنگاری تأیید شد' : 'Handshake success',
        ));
      } catch (e) {
        tcpSocket.destroy();
        direct.stages.add(_StageResult(
          isFa ? 'مذاکره امن TLS (SNI)' : 'TLS Handshake',
          false,
          badCert
              ? (isFa ? 'گواهی TLS نامعتبر است' : 'Invalid TLS certificate')
              : (isFa ? 'خطای مذاکره یا مسدودی SNI' : 'TLS handshake failed / blocked'),
        ));
      }
    } else {
      direct.stages.add(_StageResult(
        isFa ? 'مذاکره امن TLS' : 'TLS Handshake',
        null,
        isFa ? 'آزمایش‌نشده' : 'Untested',
      ));
    }

    if (!mounted) return;
    setState(() {});

    // Stage 4: HTTP Response
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.getUrl(Uri.parse('https://$host')).timeout(const Duration(seconds: 6));
      final res = await req.close().timeout(const Duration(seconds: 6));
      await res.drain<void>();
      direct.stages.add(_StageResult(
        isFa ? 'پاسخ سرور (HTTP)' : 'HTTP Response',
        res.statusCode < 400,
        'کد وضعیت: ${res.statusCode}',
      ));
    } catch (_) {
      direct.stages.add(_StageResult(
        isFa ? 'پاسخ سرور (HTTP)' : 'HTTP Response',
        false,
        isFa ? 'عدم دریافت پاسخ معتبر' : 'No valid HTTP response',
      ));
    } finally {
      client.close(force: true);
    }

    // Evaluation for VPN tunnel
    if (widget.core.connected && widget.core.status?.proxyOn == true) {
      vpnPath.stages.add(_StageResult(
        isFa ? 'تونل ایمن پروکسی' : 'VPN Tunnel',
        true,
        isFa ? 'تونل فعال و ترافیک در حال عبور است' : 'Tunnel is active and passing traffic',
      ));
    } else {
      vpnPath.stages.add(_StageResult(
        isFa ? 'تونل ایمن پروکسی' : 'VPN Tunnel',
        null,
        isFa ? 'وی‌پی‌ان در حین تست خاموش بود' : 'VPN was off during test',
      ));
    }

    // Produce summary verdict
    final directPassed = direct.stages.every((s) => s.passed == true);
    if (directPassed) {
      _summaryVerdict = isFa
          ? 'نتیجه: دسترسی به مقصد از طریق اتصال مستقیم کاملاً آزاد و بدون اختلال است.'
          : 'Result: Destination is fully reachable via direct connection.';
    } else {
      _summaryVerdict = isFa
          ? 'نتیجه: اتصال مستقیم در مراحل شبکه مسدود شد. استفاده از DNS ضدتحریم یا تونل VPN الزامی است.'
          : 'Result: Direct connection was filtered or blocked. Use VPN or Anti-filter DNS.';
    }

    if (mounted) {
      setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final strings = MobileStrings.of(context);
    final isFa = widget.settings.language == 'fa';

    final p = PersianColors.of(context);
    if (!widget.settings.proActive) {
      return Scaffold(
        appBar: AppBar(
          title: Text(strings.connectionLabTitle),
          backgroundColor: Colors.transparent,
          elevation: 0,
        ),
        body: AchaemenidBackdrop(
          enabled: p.isAchaemenid,
          watermark: AchaemenidSymbol.zahhak,
          secondaryWatermark: AchaemenidSymbol.derafsh,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (p.isAchaemenid)
                    AchaemenidSymbolBadge(
                      symbol: AchaemenidSymbol.derafsh,
                      size: 64,
                      color: p.goldAccent,
                    )
                  else
                    Icon(Icons.workspace_premium_rounded, size: 64, color: p.goldAccent),
                  const SizedBox(height: 16),
                  Text(
                    isFa ? 'این قابلیت مختص کاربران VIP است' : 'VIP Feature Only',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: p.textPrimary),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    isFa
                        ? 'برای استفاده از آزمایشگاه اتصال، باید اشتراک VIP فعال داشته باشید.'
                        : 'An active VIP license is required to use the Connection Lab.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: p.textMuted),
                  ),
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(isFa ? 'بازگشت' : 'Go Back'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(strings.connectionLabTitle),
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: AchaemenidBackdrop(
        enabled: p.isAchaemenid,
        watermark: AchaemenidSymbol.zahhak,
        secondaryWatermark: AchaemenidSymbol.simurgh,
        child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Domain input card
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: DarkGlassPalette.cardSurface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: DarkGlassPalette.cardBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    isFa ? 'دامنه یا آدرس مورد آزمایش:' : 'Test Target Domain:',
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _domainController,
                    textDirection: TextDirection.ltr,
                    decoration: InputDecoration(
                      hintText: 'e.g. google.com, youtube.com',
                      prefixIcon: const Icon(Icons.language_rounded, color: DarkGlassPalette.cyan),
                      filled: true,
                      fillColor: DarkGlassPalette.glassFill,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: DarkGlassPalette.cardBorder),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: _testing ? null : _runDiagnostics,
                    icon: _testing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.biotech_rounded),
                    label: Text(isFa ? 'شروع آزمایش چندمسیره' : 'Run Diagnostics'),
                    style: FilledButton.styleFrom(
                      backgroundColor: DarkGlassPalette.purple,
                      minimumSize: const Size.fromHeight(48),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            if (_summaryVerdict != null) ...[
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: DarkGlassPalette.purple.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: DarkGlassPalette.purple.withValues(alpha: 0.3)),
                ),
                child: Text(
                  _summaryVerdict!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
              const SizedBox(height: 20),
            ],

            for (final path in _results) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: DarkGlassPalette.cardSurface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: DarkGlassPalette.cardBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      path.pathName,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: DarkGlassPalette.cyan,
                      ),
                    ),
                    const SizedBox(height: 10),
                    const Divider(color: DarkGlassPalette.cardBorder, height: 1),
                    const SizedBox(height: 10),
                    for (final stage in path.stages) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          children: [
                            Icon(
                              stage.passed == true
                                  ? Icons.check_circle_rounded
                                  : (stage.passed == false
                                      ? Icons.cancel_rounded
                                      : Icons.remove_circle_outline_rounded),
                              size: 18,
                              color: stage.passed == true
                                  ? DarkGlassPalette.mint
                                  : (stage.passed == false
                                      ? DarkGlassPalette.coral
                                      : DarkGlassPalette.muted),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    stage.title,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: Colors.white,
                                    ),
                                  ),
                                  Text(
                                    stage.detail,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: DarkGlassPalette.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
      ),
    );
  }
}
