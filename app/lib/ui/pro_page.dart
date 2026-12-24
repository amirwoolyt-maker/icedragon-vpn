import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_info.dart' show proLicensingApi, proPurchaseUrl;
import '../app_settings.dart';
import '../core/android_core.dart';
import '../core/core_controller.dart';
import '../core/license_service.dart';
import '../mobile/connection_lab_page.dart';
import '../mobile/connection_timer.dart';
import '../mobile/dns_leak_page.dart';
import '../mobile/mobile_strings.dart';
import '../mobile/network_time_machine_page.dart';
import '../platform.dart';
import 'achaemenid_symbols.dart';
import 'persian_theme_widgets.dart';
import 'widgets.dart';

class ProPage extends StatefulWidget {
  const ProPage({super.key, required this.settings, this.core});

  final AppSettings settings;
  final CoreController? core;

  @override
  State<ProPage> createState() => _ProPageState();
}

class _ProPageState extends State<ProPage> {
  final _codeController = TextEditingController();
  int? _expandedPlan;
  String _selectedPayCoin = 'TRX';
  bool _animatingPlan = false;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _checkStatusSilently();
  }

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _checkStatusSilently() async {
    await LicenseService.syncStatus(widget.settings);
  }

  Future<void> _togglePlan(int index) async {
    if (_animatingPlan) return;
    setState(() => _animatingPlan = true);
    setState(() => _expandedPlan = _expandedPlan == index ? null : index);
    await Future<void>.delayed(const Duration(milliseconds: 260));
    if (mounted) setState(() => _animatingPlan = false);
  }

  Future<void> _redeemCode() async {
    final strings = MobileStrings.of(context);
    final code = _codeController.text.trim().toUpperCase();
    if (code.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(strings.proCodeEmpty)),
      );
      return;
    }

    setState(() => _submitting = true);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final uri = Uri.parse('$proLicensingApi/redeem');
      final req = await client.postUrl(uri).timeout(const Duration(seconds: 15));
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      req.write(jsonEncode({
        'code': code,
        'device_id': widget.settings.deviceId,
      }));
      final res = await req.close().timeout(const Duration(seconds: 15));
      final body = await res
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 15));
      final json = jsonDecode(body) as Map<String, Object?>?;

      if (!mounted) return;

      final dateHeader = res.headers.value(HttpHeaders.dateHeader);
      DateTime? serverDate;
      if (dateHeader != null && dateHeader.isNotEmpty) {
        try {
          serverDate = HttpDate.parse(dateHeader);
          final lastKnown = DateTime.tryParse(widget.settings.lastKnownServerTime);
          if (lastKnown == null || serverDate.isAfter(lastKnown)) {
            widget.settings.update(lastKnownServerTime: serverDate.toIso8601String());
          }
        } catch (_) {}
      }

      if (res.statusCode == 200 && json != null && json['ok'] == true) {
        final plan = json['plan'] as String? ?? 'VIP';
        final expiresAt = json['expires_at'] as String? ?? '';
        final daysLeft = (json['days_left'] as num?)?.toInt() ?? 30;
        final isLifetime = json['is_lifetime'] == true;

        widget.settings.update(
          proActive: true,
          proLicenseCode: code,
          proPlanName: plan,
          proExpiresAt: expiresAt,
          proDaysLeft: daysLeft,
          proIsLifetime: isLifetime,
        );

        if (Platform.isAndroid) {
          unawaited(AndroidCore.setProActive(
            true,
            expiresAt: expiresAt,
            isLifetime: isLifetime,
            lastKnownServerTimeMillis: serverDate?.millisecondsSinceEpoch ?? 0,
          ));
        }

        _codeController.clear();
        final p = PersianColors.of(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: p.emeraldActive,
            content: Text(
              strings.proActivatedSuccess,
              style: const TextStyle(color: Color(0xFFF6EFE0), fontWeight: FontWeight.w700),
            ),
          ),
        );
      } else {
        final err = json?['error'] as String? ?? 'خطا در فعال‌سازی لایسنس';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFFD32F2F),
            content: Text(err),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: Color(0xFFD32F2F),
            content: Text('خطا در برقراری ارتباط با سرور اعتبارسنجی'),
          ),
        );
      }
    } finally {
      client.close(force: true);
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = MobileStrings.of(context);
    final theme = Theme.of(context);
    final isPro = widget.settings.proActive;

    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final features = [
      (
        Icons.air_rounded,
        isFa ? 'حساب‌های نامحدود ویندسکرایب (Free & Pro)' : 'Unlimited Windscribe Accounts',
        isFa
            ? 'رایگان: حداکثر ${AppSettings.maxFreeWindscribeAccounts} اکانت | Pro: نامحدود + انتخاب IKEv2 / WireGuard / OVPN'
            : 'Free tier limited to ${AppSettings.maxFreeWindscribeAccounts} accounts · Pro unlocks unlimited accounts',
        null,
      ),
      (
        Icons.vpn_key_rounded,
        isFa ? 'حساب‌های نامحدود موزیلا VPN (چرخش خودکار حجم)' : 'Unlimited Mozilla VPN Accounts',
        isFa
            ? 'رایگان: حداکثر ${AppSettings.maxFreeMozillaAccounts} اکانت | Pro: نامحدود و جابه‌جایی خودکار هنگام پر شدن حجم'
            : 'Free tier limited to ${AppSettings.maxFreeMozillaAccounts} accounts · Pro unlocks unlimited accounts',
        null,
      ),
      (
        Icons.send_rounded,
        isFa ? 'ساخت و استفاده نامحدود از پروکسی تلگرام' : 'Unlimited Telegram Proxies',
        isFa ? 'کاربران رایگان: حداکثر ۳ پروکسی' : 'Free tier is limited to 3 proxies',
        null,
      ),
      (
        Icons.cloud_done_rounded,
        isFa ? 'ساخت نامحدود اکانت کلودفلر WARP و MASQUE' : 'Unlimited Daily Cloudflare WARP Creations',
        isFa ? 'کاربران رایگان: روزی ۱ عدد' : 'Free tier is limited to 1 WARP profile per day',
        null,
      ),
      (
        Icons.speed_rounded,
        isFa ? 'تست نامحدود پینگ و سرعت سرورها' : 'Unlimited Server & DNS Ping Tests',
        isFa ? 'بدون محدودیت ۳ بار در روز' : 'Bypass the daily 3-test limit',
        () {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(isFa ? 'محدودیت تست پینگ برای شما برداشته شده است.' : 'Unlimited ping test is active.')),
          );
        },
      ),
      (
        Icons.dns_rounded,
        isFa ? 'افزودن نامحدود سرور DNS سفارشی' : 'Unlimited Custom DNS Servers',
        isFa ? 'کاربران عادی: حداکثر ۱ عدد' : 'Free users limited to 1 custom DNS',
        null,
      ),
      (
        Icons.timer_outlined,
        isFa ? 'اتصال موقت با تایمر (قطع خودکار)' : 'Connection Timer',
        isFa ? '۳۰ دقیقه، ۱ ساعت یا زمان دلخواه' : 'Auto-disconnect after chosen time',
        () {
          if (widget.core != null) {
            showConnectionTimerSheet(context: context, settings: widget.settings, core: widget.core!);
          }
        },
      ),
      (
        Icons.security_rounded,
        isFa ? 'بررسی نشت DNS و استعلام IP واقعی' : 'DNS Leak & Public IP Test',
        isFa ? 'تست واقعی و بدون نتایج دروغین' : 'Live verification of IP and resolvers',
        () {
          if (widget.core != null) {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => DnsLeakPage(settings: widget.settings, core: widget.core!),
              ),
            );
          }
        },
      ),
      (
        Icons.history_rounded,
        isFa ? 'ماشین زمان اینترنت' : 'Network Time Machine',
        isFa ? 'ثبت و بازگشت به تنظیمات موفق هر شبکه' : 'Bookmark & rollback verified network setups',
        () {
          if (widget.core != null) {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => NetworkTimeMachinePage(settings: widget.settings, core: widget.core!),
              ),
            );
          }
        },
      ),
      (
        Icons.biotech_rounded,
        isFa ? 'آزمایشگاه اتصال (تست چندمسیره)' : 'Connection Diagnostic Lab',
        isFa ? 'مقایسه Direct ،DNS و VPN در ۴ مرحله شبکه' : '4-layer analysis: DNS, TCP, TLS, HTTP',
        () {
          if (widget.core != null) {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ConnectionLabPage(settings: widget.settings, core: widget.core!),
              ),
            );
          }
        },
      ),
      (
        Icons.swap_vert_rounded,
        isFa ? 'جابجایی خودکار به سریع‌ترین DNS' : 'Auto-Switch to Fastest DNS',
        isFa ? (widget.settings.autoSwitchDns ? 'فعال است' : 'سوئیچ هوشمند هنگام اختلال') : 'Smart switch when restricted',
        () {
          final next = !widget.settings.autoSwitchDns;
          widget.settings.update(autoSwitchDns: next);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(isFa ? (next ? 'جابجایی خودکار فعال شد.' : 'جابجایی خودکار غیرفعال شد.') : (next ? 'Auto-switch enabled.' : 'Auto-switch disabled.'))),
          );
        },
      ),
      (
        Icons.toggle_on_rounded,
        isFa ? 'دو تاگل جداگانه در تنظیمات سریع اندروید' : 'Dual Quick Settings Tiles',
        isFa ? 'کاشی‌های مجزای VPN و DNS-only' : 'Separate VPN and DNS-only tiles',
        null,
      ),
    ];

    final p = PersianColors.of(context);
    final heroAccent = isPro ? p.emeraldActive : p.goldAccent;
    final featureAccent = isPro ? p.lapisAccent : p.goldAccent;
    final badgeAccent = isPro ? p.emeraldActive : p.goldAccent;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Color.alphaBlend(
                    heroAccent.withValues(alpha: p.isDark ? 0.14 : 0.11),
                    p.stoneSurface,
                  ),
                  borderRadius: BorderRadius.circular(p.isAchaemenid ? 12 : 16),
                  border: Border.all(
                    color: heroAccent.withValues(alpha: 0.62),
                    width: 1.2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: heroAccent.withValues(alpha: p.isDark ? 0.14 : 0.08),
                      blurRadius: 16,
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    if (p.isAchaemenid)
                      AchaemenidSymbolBadge(
                        symbol: AchaemenidSymbol.royalCrown,
                        size: 48,
                        color: heroAccent,
                        backgroundColor: heroAccent.withValues(alpha: 0.14),
                        borderColor: heroAccent.withValues(alpha: 0.55),
                      )
                    else
                      Icon(
                        isPro ? Icons.verified_rounded : Icons.workspace_premium_rounded,
                        size: 42,
                        color: heroAccent,
                      ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isPro ? 'هخامنش VIP' : strings.proTitle,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              color: heroAccent,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            isPro ? strings.proActiveStatus : strings.proSubtitle,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: p.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // Active Subscription Card
              if (isPro) ...[
                _ActiveProGlassCard(
                  settings: widget.settings,
                  strings: strings,
                ),
                const SizedBox(height: 14),
              ],

              _FreeVsProQuotaSummary(isFa: isFa, isPro: isPro),
              const SizedBox(height: 18),

              Text(strings.proAvailable, style: theme.textTheme.titleMedium),
              const SizedBox(height: 10),
              for (final (icon, title, subtitle, onTap) in features)
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    onTap: () {
                      if (isPro) {
                        if (onTap != null) onTap();
                      } else {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(isFa ? 'این قابلیت مخصوص کاربران Pro است.' : 'This feature requires a Pro subscription.'),
                            action: SnackBarAction(
                              label: isFa ? 'خرید اشتراک' : 'Upgrade',
                              onPressed: () => openUrl(proPurchaseUrl),
                            ),
                          ),
                        );
                      }
                    },
                    leading: Icon(icon, color: featureAccent),
                    title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(subtitle, style: theme.textTheme.bodySmall?.copyWith(color: p.textMuted)),
                    trailing: _ProBadge(
                      label: isPro ? 'VIP' : 'PRO',
                      color: badgeAccent,
                    ),
                  ),
                ),
              const SizedBox(height: 14),

              LayoutBuilder(
                builder: (context, constraints) {
                  final plans = [
                    (
                      strings.proMonthly,
                      '',
                      r'$0.50',
                      strings.proPlanMonthlyDetail,
                    ),
                    (
                      strings.proYearly,
                      strings.proMostPopular,
                      r'$2.00',
                      strings.proPlanYearlyDetail,
                    ),
                    (
                      strings.proLifetime,
                      strings.proBestValue,
                      r'$4.00',
                      strings.proPlanLifetimeDetail,
                    ),
                  ];
                  Widget card(int i) => _PlanCard(
                    title: plans[i].$1,
                    badge: plans[i].$2,
                    price: plans[i].$3,
                    expanded: _expandedPlan == i,
                    enabled: !_animatingPlan,
                    onTap: () => _togglePlan(i),
                  );
                  Widget details(int i) => AnimatedCrossFade(
                    duration: const Duration(milliseconds: 220),
                    crossFadeState: _expandedPlan == i
                        ? CrossFadeState.showSecond
                        : CrossFadeState.showFirst,
                    firstChild: const SizedBox.shrink(),
                    secondChild: Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(top: 10),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0x332B3245),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0x4475CFFF)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            plans[i].$4,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: const Color(0xFFE2E8F0),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                isFa ? 'ارز پرداخت در ربات:' : 'Pay via Telegram bot:',
                                style: theme.textTheme.labelMedium?.copyWith(color: p.goldAccent),
                              ),
                              for (final coin in const ['TRX', 'BNB', 'TON'])
                                ChoiceChip(
                                  label: Text(coin),
                                  selected: _selectedPayCoin == coin,
                                  onSelected: (_) => setState(() => _selectedPayCoin = coin),
                                ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          FilledButton.tonalIcon(
                            onPressed: () => openUrl(proPurchaseUrl),
                            icon: const Icon(Icons.send_rounded, size: 18),
                            label: Text(
                              isFa
                                  ? 'خرید ${plans[i].$1} (${plans[i].$3}) با $_selectedPayCoin از ربات تلگرام'
                                  : 'Buy ${plans[i].$1} (${plans[i].$3}) with $_selectedPayCoin in Bot',
                            ),
                          ),
                        ],
                      ),
                    ),
                  );

                  return Column(
                    children: [
                      Row(
                        children: [
                          for (var i = 0; i < plans.length; i++) ...[
                            if (i > 0) const SizedBox(width: 8),
                            Expanded(child: card(i)),
                          ],
                        ],
                      ),
                      for (var i = 0; i < plans.length; i++) details(i),
                    ],
                  );
                },
              ),

              const SizedBox(height: 16),

              // Code Redemption Section (Hidden if already Pro)
              if (!isPro) ...[
                _GlassActionSurface(
                  child: TextField(
                    controller: _codeController,
                    textCapitalization: TextCapitalization.characters,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9\-]')),
                    ],
                    decoration: InputDecoration(
                      labelText: strings.proRedeem,
                      hintText: strings.proCodeHint,
                      prefixIcon: Icon(Icons.key_rounded, color: p.goldAccent),
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 15,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                _GlassActionSurface(
                  child: FilledButton.icon(
                    onPressed: _submitting ? null : _redeemCode,
                    icon: _submitting
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: p.textPrimary),
                          )
                        : const Icon(Icons.verified_rounded),
                    label: Text(strings.proActivateButton),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      backgroundColor: p.lapisAccent.withValues(alpha: 0.20),
                      foregroundColor: p.isDark ? p.textPrimary : p.lapisAccent,
                      side: BorderSide(color: p.lapisAccent.withValues(alpha: 0.55)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
              ],

              const Divider(),
              const SizedBox(height: 8),

              _ProBuyButton(
                label: isPro ? strings.proSupportTelegram : strings.proBuy,
                onPressed: () => runShowingErrors(
                  context,
                  () async {
                    await openUrl(proPurchaseUrl);
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActiveProGlassCard extends StatelessWidget {
  const _ActiveProGlassCard({
    required this.settings,
    required this.strings,
  });

  final AppSettings settings;
  final MobileStrings strings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = PersianColors.of(context);
    final days = settings.proDaysLeft;
    final isLifetime = settings.proIsLifetime;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          p.goldAccent.withValues(alpha: p.isDark ? 0.10 : 0.08),
          p.stoneSurface,
        ),
        borderRadius: BorderRadius.circular(p.isAchaemenid ? 12 : 14),
        border: Border.all(color: p.goldAccent.withValues(alpha: 0.55), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: p.isDark ? 0.24 : 0.06),
            blurRadius: 14,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (p.isAchaemenid)
                AchaemenidSymbolBadge(
                  symbol: AchaemenidSymbol.royalCrown,
                  size: 44,
                  color: p.goldAccent,
                  backgroundColor: p.goldAccent.withValues(alpha: 0.14),
                  borderColor: p.goldAccent.withValues(alpha: 0.50),
                )
              else
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: p.goldAccent.withValues(alpha: 0.16),
                    border: Border.all(color: p.goldAccent.withValues(alpha: 0.5)),
                  ),
                  child: Icon(
                    Icons.workspace_premium_rounded,
                    color: p.goldAccent,
                    size: 26,
                  ),
                ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      strings.proActiveStatus,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: p.textPrimary,
                        letterSpacing: 0.2,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      settings.proPlanName.isNotEmpty ? settings.proPlanName : 'هخامنش VIP',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: p.goldAccent,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: ShapeDecoration(
                  color: p.emeraldActive.withValues(alpha: 0.16),
                  shape: StadiumBorder(
                    side: BorderSide(color: p.emeraldActive.withValues(alpha: 0.55)),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: p.emeraldActive,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'VIP ACTIVE',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: p.emeraldActive,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Divider(color: p.stoneBorder.withValues(alpha: 0.6), height: 1),
          const SizedBox(height: 14),
          Row(
            children: [
              Icon(Icons.schedule_rounded, size: 18, color: p.lapisAccent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isLifetime
                      ? strings.proLifetimeActive
                      : '${strings.proDaysRemaining} $days روز باقی مانده است',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: p.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          if (settings.proLicenseCode.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: p.stoneElevated.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: p.stoneBorder),
              ),
              child: Row(
                children: [
                  Icon(Icons.key_rounded, size: 15, color: p.goldAccent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'کد لایسنس: ${settings.proLicenseCode}',
                      textDirection: TextDirection.ltr,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: p.textPrimary,
                        fontFamily: 'monospace',
                        letterSpacing: 0.5,
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: settings.proLicenseCode));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('کد لایسنس کپی شد'),
                          duration: Duration(seconds: 2),
                        ),
                      );
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(Icons.copy_rounded, size: 15, color: p.textMuted),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ProBadge extends StatelessWidget {
  const _ProBadge({
    this.label = 'PRO',
    this.color,
  });

  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? PersianColors.of(context).goldAccent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: c.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: c,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.title,
    required this.badge,
    required this.price,
    required this.expanded,
    required this.enabled,
    required this.onTap,
  });

  final String title;
  final String badge;
  final String price;
  final bool expanded;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = PersianColors.of(context);
    final border = expanded
        ? p.goldAccent
        : p.stoneBorder;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      height: 164,
      decoration: BoxDecoration(
        color: expanded
            ? Color.alphaBlend(
                p.goldAccent.withValues(alpha: p.isDark ? 0.12 : 0.10),
                p.stoneSurface,
              )
            : p.stoneSurface,
        borderRadius: BorderRadius.circular(p.isAchaemenid ? 10 : 12),
        border: Border.all(color: border, width: expanded ? 1.5 : 1.0),
        boxShadow: [
          BoxShadow(
            color: border.withValues(alpha: expanded ? 0.16 : 0.06),
            blurRadius: expanded ? 12 : 6,
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(p.isAchaemenid ? 10 : 12),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                SizedBox(
                  height: 25,
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: badge.isEmpty
                        ? const SizedBox.shrink()
                        : _ProBadge(label: badge, color: p.goldAccent),
                  ),
                ),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  price,
                  textDirection: TextDirection.ltr,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: p.goldAccent,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Spacer(),
                AnimatedRotation(
                  turns: expanded ? 0.5 : 0,
                  duration: const Duration(milliseconds: 220),
                  child: Icon(
                    Icons.expand_more_rounded,
                    color: expanded ? p.goldAccent : p.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GlassActionSurface extends StatelessWidget {
  const _GlassActionSurface({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = PersianColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.stoneSurface,
        borderRadius: BorderRadius.circular(p.isAchaemenid ? 10 : 12),
        border: Border.all(color: p.stoneBorder),
      ),
      child: child,
    );
  }
}

class _ProBuyButton extends StatelessWidget {
  const _ProBuyButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final p = PersianColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(p.isAchaemenid ? 10 : 12),
        gradient: LinearGradient(
          colors: p.isAchaemenid
              ? [p.goldAccent, p.bronzeAccent]
              : [p.goldAccent, p.lapisAccent],
        ),
        boxShadow: [
          BoxShadow(
            color: p.goldAccent.withValues(alpha: 0.22),
            blurRadius: 12,
          ),
        ],
      ),
      child: FilledButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.open_in_new_rounded),
        label: Text(label),
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(50),
          backgroundColor: Colors.transparent,
          foregroundColor: p.isDark ? const Color(0xFF1A150E) : const Color(0xFFF6EFE0),
          shadowColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(p.isAchaemenid ? 10 : 12),
          ),
        ),
      ),
    );
  }
}

/// Shows an explanatory VIP upgrade prompt and routes directly to [ProPage].
Future<void> showProLimitDialog(
  BuildContext context,
  AppSettings settings, {
  CoreController? core,
  required String title,
  required String message,
  String? dialogKey,
}) async {
  final isFa = Localizations.localeOf(context).languageCode == 'fa';
  final p = PersianColors.of(context);
  final goPro = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: dialogKey != null ? Key(dialogKey) : const Key('pro_limit_dialog'),
      icon: Icon(Icons.workspace_premium_rounded, color: p.goldAccent, size: 34),
      title: Text(title, textAlign: TextAlign.center),
      content: Text(
        message,
        textAlign: isFa ? TextAlign.right : TextAlign.left,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(isFa ? 'بستن' : 'Close'),
        ),
        FilledButton.icon(
          key: const Key('pro_limit_upgrade_btn'),
          style: FilledButton.styleFrom(
            backgroundColor: p.goldAccent,
            foregroundColor: const Color(0xFF141008),
          ),
          onPressed: () => Navigator.of(ctx).pop(true),
          icon: const Icon(Icons.workspace_premium_rounded, size: 18),
          label: Text(isFa ? 'خرید / فعال‌سازی Pro' : 'Upgrade to Pro'),
        ),
      ],
    ),
  );
  if (goPro == true && context.mounted) {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(MobileStrings.of(context).proTitle)),
          body: SafeArea(
            top: false,
            child: ProPage(settings: settings, core: core),
          ),
        ),
      ),
    );
  }
}

/// Checks if a free user is still within their 1-per-day WARP creation budget.
/// Deleting a WARP profile does not restore today's allowance.
Future<bool> ensureFreeWarpQuota(
  BuildContext context,
  AppSettings? settings, {
  CoreController? core,
}) async {
  if (settings == null || settings.canCreateWarpToday) return true;
  final isFa = Localizations.localeOf(context).languageCode == 'fa';
  await showProLimitDialog(
    context,
    settings,
    core: core,
    dialogKey: 'warp_daily_limit_dialog',
    title: isFa ? 'محدودیت روزانه ساخت WARP' : 'Daily WARP Limit Reached',
    message: isFa
        ? 'در نسخه رایگان روزانه فقط ۱ اکانت کلودفلر WARP یا MASQUE قابل ساخت است و با حذف آن سهمیه امروز برنمی‌گردد.\nبرای ساخت نامحدود WARP، اشتراک Pro را فعال کنید.'
        : 'Free users can create 1 Cloudflare WARP / MASQUE account per day (deleting an existing profile does not reset today\'s quota). Upgrade to Pro for unlimited WARP accounts.',
  );
  return false;
}

/// Checks whether creating another Telegram Proxy fits within Free tier's 3-proxy limit.
Future<bool> ensureFreeTgProxyCreateQuota(
  BuildContext context,
  AppSettings? settings, {
  CoreController? core,
  required int existingCount,
}) async {
  if (settings == null || settings.proActive || existingCount < AppSettings.maxFreeTgProxies) {
    return true;
  }
  final isFa = Localizations.localeOf(context).languageCode == 'fa';
  await showProLimitDialog(
    context,
    settings,
    core: core,
    dialogKey: 'tg_proxy_limit_dialog',
    title: isFa ? 'سقف ۳ پروکسی نسخه رایگان' : 'Free 3-Proxy Limit Reached',
    message: isFa
        ? 'در نسخه رایگان حداکثر امکان ساخت و استفاده از ۳ پروکسی تلگرام وجود دارد. برای ساخت پروکسی‌های بیشتر و استفاده از همه آن‌ها، اشتراک Pro را تهیه کنید.'
        : 'The free version allows up to 3 Telegram proxies. Upgrade to Pro to create and use unlimited proxies.',
  );
  return false;
}

/// Checks whether using/copying an existing proxy at [index] requires Pro.
Future<bool> ensureFreeTgProxyUseAllowed(
  BuildContext context,
  AppSettings? settings, {
  CoreController? core,
  required int index,
}) async {
  if (settings == null || settings.proActive || index < AppSettings.maxFreeTgProxies) {
    return true;
  }
  final isFa = Localizations.localeOf(context).languageCode == 'fa';
  await showProLimitDialog(
    context,
    settings,
    core: core,
    dialogKey: 'tg_proxy_unlock_dialog',
    title: isFa ? 'باز کردن همه پروکسی‌ها (Pro)' : 'Unlock All Proxies (Pro)',
    message: isFa
        ? 'در نسخه رایگان فقط ۳ پروکسی اول فعال هستند. برای استفاده از تمام پروکسی‌ها و ساخت موارد بیشتر، نسخه Pro را فعال کنید.'
        : 'Only the first 3 proxies are active in the Free plan. Activate Pro to unlock and use all proxies.',
  );
  return false;
}

/// Checks whether adding another Windscribe account fits within Free tier's 2-account limit.
Future<bool> ensureFreeWindscribeQuota(
  BuildContext context,
  AppSettings? settings, {
  CoreController? core,
  required int existingCount,
}) async {
  if (settings == null || settings.proActive || existingCount < AppSettings.maxFreeWindscribeAccounts) {
    return true;
  }
  final isFa = Localizations.localeOf(context).languageCode == 'fa';
  await showProLimitDialog(
    context,
    settings,
    core: core,
    dialogKey: 'windscribe_limit_dialog',
    title: isFa ? 'محدودیت ۲ اکانت ویندسکرایب (رایگان)' : 'Free 2-Windscribe Account Limit',
    message: isFa
        ? 'در نسخه رایگان حداکثر ${AppSettings.maxFreeWindscribeAccounts} اکانت ویندسکرایب قابل افزودن است. برای افزودن نامحدود اکانت‌ها و جابه‌جایی سریع بین ده‌ها اکانت، اشتراک Pro را فعال کنید.'
        : 'Free tier allows up to ${AppSettings.maxFreeWindscribeAccounts} Windscribe accounts. Upgrade to Pro to save unlimited accounts.',
  );
  return false;
}

/// Checks whether adding another Mozilla VPN account fits within Free tier's 2-account limit.
Future<bool> ensureFreeMozillaQuota(
  BuildContext context,
  AppSettings? settings, {
  CoreController? core,
  required int existingCount,
}) async {
  if (settings == null || settings.proActive || existingCount < AppSettings.maxFreeMozillaAccounts) {
    return true;
  }
  final isFa = Localizations.localeOf(context).languageCode == 'fa';
  await showProLimitDialog(
    context,
    settings,
    core: core,
    dialogKey: 'mozilla_limit_dialog',
    title: isFa
        ? 'محدودیت ${AppSettings.maxFreeMozillaAccounts} اکانت موزیلا (رایگان)'
        : 'Free ${AppSettings.maxFreeMozillaAccounts}-Mozilla Account Limit',
    message: isFa
        ? 'در نسخه رایگان حداکثر ${AppSettings.maxFreeMozillaAccounts} اکانت موزیلا قابل ثبت است. با خرید اشتراک Pro می‌توانید اکانت‌های نامحدود اضافه کنید تا ترافیک هیچ‌وقت تمام نشود.'
        : 'Free tier allows up to ${AppSettings.maxFreeMozillaAccounts} Mozilla accounts. Upgrade to Pro for unlimited multi-account rotation.',
  );
  return false;
}

class _FreeVsProQuotaSummary extends StatelessWidget {
  const _FreeVsProQuotaSummary({required this.isFa, required this.isPro});

  final bool isFa;
  final bool isPro;

  @override
  Widget build(BuildContext context) {
    final p = PersianColors.of(context);
    final theme = Theme.of(context);
    final rows = [
      (
        isFa ? 'ویندسکرایب' : 'Windscribe',
        isFa ? 'حداکثر ۲ اکانت' : 'Max 2 accounts',
        isFa ? 'نامحدود ∞' : 'Unlimited ∞',
      ),
      (
        isFa ? 'موزیلا VPN' : 'Mozilla VPN',
        isFa ? 'حداکثر ۳ اکانت' : 'Max 3 accounts',
        isFa ? 'نامحدود ∞' : 'Unlimited ∞',
      ),
      (
        isFa ? 'پروکسی تلگرام' : 'Telegram Proxy',
        isFa ? 'حداکثر ۳ عدد' : 'Max 3 proxies',
        isFa ? 'نامحدود ∞' : 'Unlimited ∞',
      ),
      (
        isFa ? 'WARP / MASQUE' : 'Cloudflare WARP',
        isFa ? 'روزی ۱ بار' : '1 per day',
        isFa ? 'نامحدود ∞' : 'Unlimited ∞',
      ),
    ];
    return Container(
      key: const Key('pro_quota_comparison_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.stoneSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.goldAccent.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.compare_arrows_rounded, size: 18, color: p.goldAccent),
              const SizedBox(width: 8),
              Text(
                isFa ? 'مقایسه نسخه رایگان و Pro' : 'Free vs Pro Quotas',
                style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) Divider(height: 12, color: p.stoneBorder.withValues(alpha: 0.4)),
            Row(
              children: [
                Expanded(
                  child: Text(rows[i].$1, style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700)),
                ),
                Text(
                  rows[i].$2,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: p.textMuted,
                    decoration: isPro ? TextDecoration.lineThrough : null,
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: (isPro ? p.emeraldActive : p.goldAccent).withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    rows[i].$3,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: isPro ? p.emeraldActive : p.goldAccent,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
