import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';

import '../app_settings.dart';
import '../core/android_core.dart';
import '../core/core_controller.dart';
import '../l10n/app_localizations.dart';
import '../mobile/mobile_strings.dart';
import 'achaemenid_symbols.dart';
import 'feature_guide_page.dart';
import 'widgets.dart';

/// Launches the interactive 4-step walkthrough of every app section anytime
/// (from About or Settings) without resetting first-run preferences.
Future<void> showInteractiveAppTour(
  BuildContext context, {
  required CoreController core,
  required AppSettings settings,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute<void>(
    builder: (_) => WelcomePage(core: core, settings: settings, tourOnly: true),
  ),
);

/// First-run onboarding & Mirrly-style 4-step interactive walkthrough teaching
/// every section of IceDragon VPN (Unified VPN button, Servers/WARP/Subs/Flags,
/// Proxy-Only Telegram, and Auto-Pilot/SmartDNS), plus Language, Region & Theme choice.
class WelcomePage extends StatefulWidget {
  const WelcomePage({
    super.key,
    required this.core,
    required this.settings,
    this.tourOnly = false,
  });

  final CoreController core;
  final AppSettings settings;
  final bool tourOnly;

  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage> {
  late String _language;
  late String _region;
  bool _regionPicked = false;
  bool _saving = false;
  int _step = 0;

  @override
  void initState() {
    super.initState();
    final system = PlatformDispatcher.instance.locale;
    _language = widget.settings.language.isNotEmpty
        ? widget.settings.language
        : AppSettings.languageFor(system);
    _region =
        widget.settings.firstRunRegion ??
        AppSettings.suggestedRegion(_language, system.countryCode);
  }

  void _pickLanguage(String language) {
    setState(() {
      _language = language;
      if (widget.settings.firstRunRegion == null && !_regionPicked) {
        _region = AppSettings.regionForLanguage(language) ?? _region;
      }
    });
    widget.settings.update(language: language);
  }

  Future<void> _start() async {
    if (widget.tourOnly) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    setState(() => _saving = true);
    final region = _region;
    await runShowingErrors(
      context,
      () => widget.core.editSettings((config) {
        final routing = config['routing'];
        if (routing is! Map<String, Object?>) return;
        routing['enabled'] = region.isNotEmpty;
        if (region.isNotEmpty) routing['region'] = region;
      }),
    );
    widget.settings.update(language: _language, firstRun: false);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final ms = MobileStrings.of(context);
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    final steps = [
      (
        title: isFa ? 'خوش‌آمد و تنظیمات پایه' : 'Welcome & Setup',
        icon: Icons.shield_rounded,
      ),
      (
        title: isFa ? 'اتصال یک‌دکمه‌ای VPN' : 'One-Tap Unified VPN',
        icon: Icons.power_settings_new_rounded,
      ),
      (
        title: isFa ? 'سرورها، WARP و اشتراک‌ها' : 'Servers, WARP & Subs',
        icon: Icons.public_rounded,
      ),
      (
        title: isFa ? 'پروکسی تلگرام و اتوپایلت' : 'TG Proxy & Auto-Pilot',
        icon: Icons.auto_mode_rounded,
      ),
    ];

    final isAchaemenid =
        widget.settings.designTheme == AppDesignTheme.achaemenid;
    return Scaffold(
      appBar: widget.tourOnly ? AppBar(title: Text(ms.appTourTitle)) : null,
      body: AchaemenidBackdrop(
        enabled: isAchaemenid,
        watermark: AchaemenidSymbol.faravahar,
        secondaryWatermark: AchaemenidSymbol.shirdal,
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 500),
              child: Panel(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                  // Step Indicator Dots / Pills
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < steps.length; i++)
                        InkWell(
                          onTap: () => setState(() => _step = i),
                          borderRadius: BorderRadius.circular(999),
                          child: Container(
                            margin: const EdgeInsets.symmetric(horizontal: 4),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: i == _step
                                  ? scheme.primary.withValues(alpha: 0.20)
                                  : scheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: i == _step
                                    ? scheme.primary
                                    : scheme.outlineVariant.withValues(alpha: 0.4),
                              ),
                            ),
                            child: Text(
                              '${i + 1}',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: i == _step
                                    ? scheme.primary
                                    : scheme.onSurfaceVariant,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  if (_step == 0) ...[
                    Center(
                      child: isAchaemenid
                          ? AchaemenidSymbolBadge(
                              symbol: AchaemenidSymbol.shirdal,
                              size: 62,
                              color: scheme.primary,
                              backgroundColor: scheme.primary.withValues(
                                alpha: 0.14,
                              ),
                              borderColor: scheme.outline,
                            )
                          : Icon(
                              Icons.shield_rounded,
                              size: 52,
                              color: scheme.primary,
                            ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      l.welcomeTitle,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      l.welcomeBody,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<String>(
                      initialValue: _language,
                      decoration: InputDecoration(
                        labelText: l.language,
                        prefixIcon: const Icon(Icons.translate_rounded),
                        border: const OutlineInputBorder(),
                      ),
                      onChanged: (v) => _pickLanguage(v!),
                      items: [
                        for (final code in AppSettings.supportedLanguages)
                          DropdownMenuItem(
                            value: code,
                            child: Text(
                              languageNames[code]!,
                              style: languageStyle(code),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<String>(
                      key: ValueKey(_region),
                      initialValue: _region,
                      decoration: InputDecoration(
                        labelText: l.region,
                        helperText: l.routingDirectHint,
                        helperMaxLines: 3,
                        prefixIcon: const Icon(Icons.alt_route_rounded),
                        border: const OutlineInputBorder(),
                      ),
                      onChanged: (v) => setState(() {
                        _region = v!;
                        _regionPicked = true;
                      }),
                      items: [
                        for (final r in AppSettings.regions)
                          DropdownMenuItem(
                            value: r,
                            child: Text(regionName(l, r)),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    // Visual design style selector: Ancient Persia 2,500y (Default) vs Original IceDragon
                    Text(
                      isFa ? 'سبک طراحی برنامه' : 'Visual Design Style',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        ChoiceChip(
                          label: Text(
                            isFa
                                ? 'ایران باستان و شاهنامه (پیش‌فرض)'
                                : 'Ancient Persia 2,500y (Default)',
                          ),
                          selected:
                              widget.settings.designTheme ==
                              AppDesignTheme.achaemenid,
                          onSelected: (_) => widget.settings.update(
                            designTheme: AppDesignTheme.achaemenid,
                          ),
                        ),
                        ChoiceChip(
                          label: Text(
                            isFa
                                ? 'طرح اصلی IceDragon'
                                : 'Original IceDragon',
                          ),
                          selected:
                              widget.settings.designTheme ==
                              AppDesignTheme.original,
                          onSelected: (_) => widget.settings.update(
                            designTheme: AppDesignTheme.original,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    // Clean 3-theme quick switcher right inside onboarding
                    Text(
                      ms.themeStyleTitle,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        ChoiceChip(
                          label: Text(ms.themeAurora),
                          selected:
                              widget.settings.themeStyle == AppThemeStyle.aurora,
                          onSelected: (_) => widget.settings.update(
                            themeStyle: AppThemeStyle.aurora,
                            themeMode: ThemeMode.dark,
                          ),
                        ),
                        ChoiceChip(
                          label: Text(ms.themeClassicDark),
                          selected:
                              widget.settings.themeStyle == AppThemeStyle.dark,
                          onSelected: (_) => widget.settings.update(
                            themeStyle: AppThemeStyle.dark,
                            themeMode: ThemeMode.dark,
                          ),
                        ),
                        ChoiceChip(
                          label: Text(ms.themeCrispLight),
                          selected:
                              widget.settings.themeStyle == AppThemeStyle.light,
                          onSelected: (_) => widget.settings.update(
                            themeStyle: AppThemeStyle.light,
                            themeMode: ThemeMode.light,
                          ),
                        ),
                      ],
                    ),
                  ] else if (_step == 1) ...[
                    _TourSlideCard(
                      icon: Icons.power_settings_new_rounded,
                      color: scheme.primary,
                      title: isFa
                          ? 'صفحه خانه ساده و یک دکمه اصلی VPN'
                          : 'One Unified VPN Button & Live Halo',
                      bullets: isFa
                          ? const [
                              'در صفحه خانه فقط سه حالت اصلی دارید: «VPN» (تمام وی‌پی‌ان‌ها)، «پروکسی تلگرام» و «DNS».',
                              'نیازی نیست قبل از اتصال بین موزیلا، وارپ و V2Ray گیج شوید — کارت سرور فعال روی صفحه اسم سرور، پرچم کشور و پینگ را بزرگ و واضح نشان می‌دهد.',
                              'هاله دور دکمه اتصال هنگام تلاش برای اتصال، حالت رادار انیمیشنی و پس از اتصال، موج سبز/آبی آرام دارد.',
                            ]
                          : const [
                              'Home uses one clear switch: VPN (Mozilla + WARP + V2Ray/OpenVPN), TG Proxy, or DNS.',
                              'The active server card shows flag, protocol badge, and live ping right on Home — tap it to pick any server.',
                              'Animated pulsing halo & sweep rings show connecting progress and active protection at a glance.',
                            ],
                    ),
                  ] else if (_step == 2) ...[
                    _TourSlideCard(
                      icon: Icons.public_rounded,
                      color: scheme.secondary,
                      title: isFa
                          ? 'بخش سرورها: همه، موزیلا، وارپ و ساب‌ها'
                          : 'Multi-Section Servers: All, Mozilla, WARP & Subs',
                      bullets: isFa
                          ? const [
                              'تب «همه سرورها»: پینگ تمام سرورهای موزیلا، WARP و V2Ray را یکجا می‌گیرد و سریع‌ترین را وصل می‌کند.',
                              'تب «وارپ (WARP)»: با یک کلیک اکانت کلادفلر WARP رایگان می‌سازد و خودکار روی پورت‌های مقاوم (2408 / 500 / 4500) تست می‌کند.',
                              'تب «V2Ray و VPNها»: لینک VLESS / Trojan / Hysteria2 / OpenVPN / WireGuard و اشتراک (Sub) را با تشخیص خودکار پرچم کشور و مدیریت کامل ساب‌ها نمایش می‌دهد.',
                            ]
                          : const [
                              'All Tab: compare pings across Mozilla, Cloudflare WARP, and V2Ray/OpenVPN/WireGuard in one sorted list.',
                              'WARP Tab: create free Cloudflare WARP profiles in 1 tap with censored-ISP bypass & port fallback.',
                              'V2Ray & VPNs Tab: manage Subscriptions (filter, refresh, delete) and custom nodes with automatic GeoIP country flags.',
                            ],
                    ),
                  ] else ...[
                    _TourSlideCard(
                      icon: Icons.auto_mode_rounded,
                      color: scheme.tertiary,
                      title: isFa
                          ? 'پروکسی بدون VPN تلگرام + اتوپایلت هوشمند'
                          : 'Proxy-Only Telegram & Smart Auto-Pilot',
                      bullets: isFa
                          ? const [
                              'حالت «پروکسی تلگرام»: بدون روشن کردن VPN کل گوشی، تلگرام را با FakeTLS (ee) و بازیابی رسانه (Media Rescue) وصل می‌کند.',
                              'بخش Auto-Pilot و SmartDNS در تنظیمات: شبکه را بررسی کرده و بهترین حالت HelloSplit و DNS (شکن، کلادفلر، Comss AI) را اعمال می‌کند.',
                              'هر زمان از بخش «درباره ما» یا «تنظیمات» می‌توانید دوباره این راهنما یا جدول کامل قابلیت‌ها را ببینید.',
                            ]
                          : const [
                              'TG Proxy mode connects Telegram with FakeTLS (ee) & Media Rescue without starting system VPN.',
                              'Auto-Pilot & SmartDNS probe HelloSplit, ports 80/443, Telegram CDN & fastest DoH automatically.',
                              'Re-open this walkthrough or the full Feature Guide anytime from About or Settings.',
                            ],
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => Scaffold(
                            appBar: AppBar(),
                            body: const FeatureGuidePage(),
                          ),
                        ),
                      ),
                      icon: const Icon(Icons.menu_book_rounded, size: 17),
                      label: Text(ms.sectionFeatureGuide),
                    ),
                  ],

                  const SizedBox(height: 20),
                  Row(
                    children: [
                      if (_step > 0) ...[
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => setState(() => _step--),
                            child: Text(isFa ? 'قبلی' : 'Back'),
                          ),
                        ),
                        const SizedBox(width: 10),
                      ] else ...[
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => setState(() => _step = 1),
                            icon: const Icon(Icons.school_outlined, size: 17),
                            label: Text(isFa ? 'آموزش اپ' : 'Tour Guide'),
                          ),
                        ),
                        const SizedBox(width: 10),
                      ],
                      if (_step < steps.length - 1) ...[
                        Expanded(
                          child: FilledButton.tonal(
                            onPressed: () => setState(() => _step++),
                            child: Text(isFa ? 'مرحله بعد' : 'Next'),
                          ),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: FilledButton(
                          autofocus: Platform.isAndroid && AndroidCore.isTv,
                          onPressed: _saving ? null : _start,
                          child: Text(widget.tourOnly
                              ? (isFa ? 'بستن' : 'Done')
                              : l.start),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}

class _TourSlideCard extends StatelessWidget {
  const _TourSlideCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.bullets,
  });

  final IconData icon;
  final Color color;
  final String title;
  final List<String> bullets;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: color.withValues(alpha: 0.30)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(icon, size: 44, color: color),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 12),
          for (final b in bullets) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.check_circle_rounded, size: 17, color: color),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      b,
                      style: theme.textTheme.bodyMedium?.copyWith(height: 1.4),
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
