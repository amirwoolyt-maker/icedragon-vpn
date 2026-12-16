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
import 'persian_theme_widgets.dart';
import 'widgets.dart';

/// Complete 6-section tutorial slides covering every part of IceDragon VPN.
class _TutorialSlideSpec {
  const _TutorialSlideSpec({
    required this.badge,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.symbol,
    required this.bullets,
  });

  final String badge;
  final String title;
  final String subtitle;
  final IconData icon;
  final AchaemenidSymbol symbol;
  final List<String> bullets;
}

List<_TutorialSlideSpec> _buildTutorialSlides(bool isFa) => [
  _TutorialSlideSpec(
    badge: isFa ? 'بخش ۱ از ۶ · صفحه اصلی' : '1 / 6 · Home & Main Control',
    title: isFa
        ? 'دکمه اصلی پاور و سه طومار VPN · DNS · Proxy'
        : 'One Unified VPN Button & Three Mode Scrolls',
    subtitle: isFa
        ? 'قانون ساده برنامه: اول سرویس را انتخاب کنید، بعد با دکمه بزرگ بالا وصل شوید.'
        : 'Simple rule: select any mode or server first, then connect with the main top button.',
    icon: Icons.power_settings_new_rounded,
    symbol: AchaemenidSymbol.faravahar,
    bullets: isFa
        ? const [
            'در پایین صفحه سه طومار اصلی دارید: «VPN» (فیلترشکن کامل)، «DNS» (دی‌ان‌اس هوشمند) و «Proxy» (پروکسی تلگرام و مرورگر).',
            'کلیک روی هر سرور یا گزینه فقط آن را «آماده اتصال» می‌کند؛ روشن و خاموش کردن همیشه با دکمه بزرگ بالای صفحه انجام می‌شود.',
            'در ویندوز و اندروید می‌توانید بین حالت TUN (عبور کل برنامه‌ها و بازی‌ها)، پروکسی سیستم و فقط‌پروکسی جابه‌جا شوید.',
          ]
        : const [
            'Switch cleanly between three dedicated scrolls: VPN, Smart DNS, and Proxy.',
            'Tapping any server or preset stages it safely without sudden disconnects — the top Power button turns protection ON or OFF.',
            'Choose full-device TUN mode, System Proxy, or local Proxy-only mode right below the main control.',
          ],
  ),
  _TutorialSlideSpec(
    badge: isFa ? 'بخش ۲ از ۶ · سرورها و وارپ' : '2 / 6 · Servers, WARP & V2Ray',
    title: isFa
        ? 'بخش سرورها: همه، موزیلا، وارپ رایگان و V2Ray'
        : 'Multi-Section Servers: All, Mozilla, WARP & Subs',
    subtitle: isFa
        ? 'پشتیبانی کامل از تمام پروتکل‌ها در یک لیست واحد با تست پینگ همزمان.'
        : 'Every VPN engine in one place with parallel latency testing and country flags.',
    icon: Icons.public_rounded,
    symbol: AchaemenidSymbol.column,
    bullets: isFa
        ? const [
            'تب «همه سرورها»: پینگ تمام سرورهای موزیلا، وارپ و کانفیگ‌ها را همزمان می‌گیرد و بهترین پینگ را مشخص می‌کند.',
            'تب «وارپ (WARP)»: بدون نیاز به اکانت، با یک کلیک وارپ رایگان کلادفلر ضدتحریم (روی پورت ۴۴۳) می‌سازد و سریع وصل می‌شود.',
            'تب «V2Ray و VPNها»: لینک و اشتراک (Sub) برای VLESS، VMess، Trojan، Hysteria2، WireGuard، OpenVPN و بارکد QR را با پرچم کشور اضافه می‌کند.',
          ]
        : const [
            'All Servers Tab: ping Mozilla, Cloudflare WARP, and V2Ray/OpenVPN nodes together and pick the lowest latency.',
            'WARP Tab: generate free censorship-resistant Cloudflare WARP (MASQUE TCP/443 + WireGuard) profiles in one click.',
            'V2Ray & VPNs Tab: import URIs, Subscription links, QR codes, WireGuard (.conf) & OpenVPN (.ovpn) with automatic GeoIP flags.',
          ],
  ),
  _TutorialSlideSpec(
    badge: isFa ? 'بخش ۳ از ۶ · پروکسی تلگرام و مرورگر' : '3 / 6 · Telegram & Browser Proxy',
    title: isFa
        ? 'پروکسی تک‌دکمه‌ای تلگرام و افزونه کروم / فایرفاکس'
        : '1-Click Telegram Proxy & Browser Extension Sync',
    subtitle: isFa
        ? 'اتصال فوری تلگرام بدون نیاز به روشن کردن وی‌پی‌ان کل گوشی یا سیستم.'
        : 'Instant Telegram connectivity without routing your entire device through a VPN.',
    icon: Icons.send_rounded,
    symbol: AchaemenidSymbol.simurgh,
    bullets: isFa
        ? const [
            'در طومار پروکسی، کافیست روی «ساخت و اتصال مستقیم در تلگرام» بزنید تا سرور پروکسی روشن شود و مستقیم وارد تلگرام شوید.',
            'با دکمه «+ پروکسی جدید» می‌توانید چندین پروکسی مختلف بسازید که همگی همزمان برای متن، عکس و ویدیو فعال می‌مانند.',
            'حالت «پروکسی استاندارد مرورگر» با افزونه کروم و فایرفاکس همگام است و به محض قطع اتصال، پروکسی مرورگر را تمیز پاک می‌کند.',
          ]
        : const [
            'Tap "Build & Connect in Telegram" to automatically start the local relay and open Telegram in one click.',
            'Tap "+ New Proxy" to create multiple simultaneous FakeTLS & Padded proxies with full media download support.',
            'Standard Browser Proxy syncs with Chrome & Firefox extensions and clears browser proxy settings cleanly on disconnect.',
          ],
  ),
  _TutorialSlideSpec(
    badge: isFa ? 'بخش ۴ از ۶ · دی‌ان‌اس هوشمند' : '4 / 6 · Smart & Automatic DNS',
    title: isFa
        ? 'دی‌ان‌اس اتوماتیک هوشمند، ضدتحریم و گیمینگ'
        : 'Intelligent Automatic DNS, Gaming & Anti-Sanction',
    subtitle: isFa
        ? 'تست موازی پینگ و سلامت سرورها به جای انتخاب تصادفی.'
        : 'Deterministic parallel latency & packet-loss probing across healthy resolvers.',
    icon: Icons.dns_rounded,
    symbol: AchaemenidSymbol.lotusRosette,
    bullets: isFa
        ? const [
            'حالت «اتوماتیک هوشمند» سریع‌ترین دی‌ان‌اس سالم و بدون پکت‌لاس را روی اینترنت فعلی شما پیدا و جایگزین می‌کند.',
            'شامل تمام دی‌ان‌اس‌های ضدتحریم و بازی (شکن، الکترو، رادار بازی، بگذر، ۴۰۳، Comss AI) و سرورهای امن جهانی (کلادفلر، گوگل، کواد۹).',
            'می‌توانید دی‌ان‌اس شخصی خودتان را هم اضافه کنید و نشت دی‌ان‌اس را در برنامه تست کنید.',
          ]
        : const [
            'Smart Automatic DNS probes real DoH/UDP latency and packet loss to select the fastest verified DNS server.',
            'Includes anti-sanction & gaming presets (Shecan, Electro, Radar Game, Begzar, Comss AI) alongside Cloudflare, Google & Quad9.',
            'Add custom DNS resolvers anytime and run built-in DNS leak checks.',
          ],
  ),
  _TutorialSlideSpec(
    badge: isFa ? 'بخش ۵ از ۶ · ابزارهای هوشمند' : '5 / 6 · Smart Tools & Split Tunnel',
    title: isFa
        ? 'عیب‌یاب هوشمند، اتوپایلت، تفکیک برنامه‌ها و تایمر'
        : 'Connection Doctor, Auto-Pilot, Split Tunnel & Timer',
    subtitle: isFa
        ? 'ابزارهای کمکی برای اینترنت‌های محدود ایران و مدیریت مصرف.'
        : 'Built-in diagnostics and per-app routing tailored for restricted networks.',
    icon: Icons.auto_fix_high_rounded,
    symbol: AchaemenidSymbol.immortalShield,
    bullets: isFa
        ? const [
            'عیب‌یاب هوشمند و اتوپایلت: وضعیت اینترنت و پورت‌ها را بررسی کرده و بهترین تنظیمات Fragment و مسیر اتصال را خودکار اعمال می‌کند.',
            'تفکیک برنامه‌ها (مسیر و برنامه‌ها): مشخص کنید برنامه‌های بانکی و داخلی مستقیم و بدون فیلترشکن به اینترنت وصل شوند.',
            'تایمر قطع خودکار، نمودار زنده سرعت دانلود/آپلود و بخش گزارش‌ها (Logs) برای بررسی دقیق ترافیک در دسترس شماست.',
          ]
        : const [
            'Connection Doctor & Auto-Pilot test your ISP and calibrate TLS Fragment / HelloSplit & SmartDNS automatically.',
            'Split Tunneling (Bypass Apps): let local banking and domestic apps connect directly outside the VPN tunnel.',
            'Includes auto-disconnect Connection Timer, live download/upload speed chart, and real-time connection logs.',
          ],
  ),
  _TutorialSlideSpec(
    badge: isFa ? 'بخش ۶ از ۶ · ظاهر و تنظیمات' : '6 / 6 · Themes, Accounts & Settings',
    title: isFa
        ? 'طرح کلاسیک و طرح هخامنشی تخت جمشید + تنظیمات'
        : 'Classic & Persepolis Heritage Themes + Settings',
    subtitle: isFa
        ? 'هر زمان بخواهید می‌توانید این آموزش را دوباره از بخش تنظیمات باز کنید.'
        : 'Re-open this interactive tutorial anytime from Settings.',
    icon: Icons.palette_outlined,
    symbol: AchaemenidSymbol.shirdal,
    bullets: isFa
        ? const [
            'در «تنظیمات ← عمومی» می‌توانید بین طرح دایره‌ای کلاسیک و طرح باستانی «تخت جمشید هخامنشی» (با بک‌گراند ستون‌های تخت جمشید و نمادهای ایرانی) جابه‌جا شوید.',
            'همچنین حالت‌های تاریک و روشن، مدیریت اکانت‌های موزیلا، پشتیبان‌گیری و بخش اشتراک VIP در نوار برنامه قرار دارند.',
            'گزینه «آموزش گام‌به‌گام برنامه» همیشه در صفحه اصلی تنظیمات وجود دارد تا هر وقت خواستید دوباره راهنمای بخش‌ها را ببینید.',
          ]
        : const [
            'Switch between the default circular Classic IceDragon design and the Persian Heritage (Persepolis columns & reliefs) theme in Settings -> General.',
            'Manage dark/light modes, Mozilla accounts & backups, and Pro features straight from the navigation bar.',
            'Tap "App Tutorial" in Settings whenever you want to replay this walkthrough.',
          ],
  ),
];

/// Launches the interactive skippable 6-step tutorial covering every app section
/// anytime (on first install/launch or from Settings / About).
Future<void> showInteractiveAppTour(
  BuildContext context, {
  required CoreController core,
  required AppSettings settings,
}) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => AppTutorialDialog(core: core, settings: settings),
  );
  if (settings.showTutorialOnStart) {
    settings.update(showTutorialOnStart: false);
  }
}

/// Interactive, skippable 6-step tutorial modal explaining every section of
/// IceDragon VPN cleanly on both mobile (320px+) and desktop screens.
class AppTutorialDialog extends StatefulWidget {
  const AppTutorialDialog({
    super.key,
    required this.core,
    required this.settings,
  });

  final CoreController core;
  final AppSettings settings;

  @override
  State<AppTutorialDialog> createState() => _AppTutorialDialogState();
}

class _AppTutorialDialogState extends State<AppTutorialDialog> {
  int _index = 0;

  void _close() {
    if (widget.settings.showTutorialOnStart) {
      widget.settings.update(showTutorialOnStart: false);
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final p = PersianColors.of(context);
    final slides = _buildTutorialSlides(isFa);
    final slide = slides[_index];
    final accent = p.isAchaemenid ? p.goldAccent : scheme.primary;

    return Dialog(
      key: const Key('app_tutorial_dialog'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      backgroundColor: p.isAchaemenid ? p.stoneSurface : scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(p.isAchaemenid ? 14 : 22),
        side: BorderSide(
          color: p.isAchaemenid
              ? p.goldAccent.withValues(alpha: 0.45)
              : scheme.outlineVariant.withValues(alpha: 0.5),
          width: 1.2,
        ),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top header (always visible): Title badge + explicit Skip button
              Row(
                children: [
                  Icon(Icons.school_rounded, size: 19, color: accent),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      isFa
                          ? 'راهنمای کامل IceDragon VPN'
                          : 'IceDragon VPN Tutorial',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: accent,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    key: const Key('tutorial_skip_btn'),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                    ),
                    onPressed: _close,
                    icon: const Icon(Icons.skip_next_rounded, size: 17),
                    label: Text(
                      isFa ? 'رد کردن' : 'Skip',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // Clickable step progress pills (1..6)
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (var i = 0; i < slides.length; i++)
                    InkWell(
                      key: Key('tutorial_step_dot_$i'),
                      onTap: () => setState(() => _index = i),
                      borderRadius: BorderRadius.circular(999),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: i == _index
                              ? accent.withValues(alpha: 0.20)
                              : scheme.surfaceContainerHighest.withValues(
                                  alpha: 0.65,
                                ),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: i == _index
                                ? accent
                                : scheme.outlineVariant.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Text(
                          '${i + 1}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: i == _index
                                ? accent
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),

              // Scrollable slide content in the middle so header & footer stay visible on small phones
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _TourSlideCard(
                        badge: slide.badge,
                        icon: slide.icon,
                        symbol: slide.symbol,
                        isAchaemenid: p.isAchaemenid,
                        color: accent,
                        title: slide.title,
                        subtitle: slide.subtitle,
                        bullets: slide.bullets,
                      ),
                      if (_index == slides.length - 1) ...[
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          key: const Key('tutorial_open_feature_guide_btn'),
                          onPressed: () {
                            Navigator.of(context).pop();
                            if (widget.settings.showTutorialOnStart) {
                              widget.settings.update(
                                showTutorialOnStart: false,
                              );
                            }
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => Scaffold(
                                  appBar: AppBar(),
                                  body: const FeatureGuidePage(),
                                ),
                              ),
                            );
                          },
                          icon: const Icon(Icons.menu_book_rounded, size: 17),
                          label: Text(
                            isFa
                                ? 'مشاهده جدول کامل پروتکل‌ها و قابلیت‌ها'
                                : MobileStrings.of(context).sectionFeatureGuide,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 12),
              // Pinned bottom navigation buttons: Back + Next / Finish
              Row(
                children: [
                  if (_index > 0) ...[
                    Expanded(
                      child: OutlinedButton(
                        key: const Key('tutorial_prev_btn'),
                        onPressed: () => setState(() => _index--),
                        child: Text(isFa ? 'قبلی' : 'Back'),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      key: const Key('tutorial_next_or_done_btn'),
                      style: p.isAchaemenid
                          ? FilledButton.styleFrom(
                              backgroundColor: p.goldAccent,
                              foregroundColor: const Color(0xFF0B1A2F),
                            )
                          : null,
                      onPressed: () {
                        if (_index < slides.length - 1) {
                          setState(() => _index++);
                        } else {
                          _close();
                        }
                      },
                      icon: Icon(
                        _index < slides.length - 1
                            ? Icons.arrow_forward_rounded
                            : Icons.check_circle_outline_rounded,
                        size: 18,
                      ),
                      label: Text(
                        _index < slides.length - 1
                            ? (isFa ? 'مرحله بعد' : 'Next')
                            : (isFa ? 'شروع استفاده از برنامه' : 'Finish'),
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// First-run onboarding & 6-step interactive walkthrough teaching every section
/// of IceDragon VPN alongside Language, Region & Theme choice.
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
  late int _step;

  @override
  void initState() {
    super.initState();
    _step = widget.tourOnly ? 1 : 0;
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

  Future<void> _start({bool markTutorialDone = false}) async {
    if (widget.tourOnly) {
      if (widget.settings.showTutorialOnStart) {
        widget.settings.update(showTutorialOnStart: false);
      }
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
    widget.settings.update(
      language: _language,
      firstRun: false,
      showTutorialOnStart:
          markTutorialDone || _step > 0 ? false : widget.settings.showTutorialOnStart,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final ms = MobileStrings.of(context);
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final slides = _buildTutorialSlides(isFa);
    final totalSteps = 1 + slides.length;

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
                    // Top bar with Step Pills & Skip button on tutorial slides
                    Row(
                      children: [
                        Expanded(
                          child: Wrap(
                            alignment: _step > 0
                                ? WrapAlignment.start
                                : WrapAlignment.center,
                            spacing: 5,
                            runSpacing: 5,
                            children: [
                              for (var i = 0; i < totalSteps; i++)
                                InkWell(
                                  onTap: () => setState(() => _step = i),
                                  borderRadius: BorderRadius.circular(999),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: i == _step
                                          ? scheme.primary.withValues(
                                              alpha: 0.20,
                                            )
                                          : scheme.surfaceContainerHighest,
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(
                                        color: i == _step
                                            ? scheme.primary
                                            : scheme.outlineVariant.withValues(
                                                alpha: 0.4,
                                              ),
                                      ),
                                    ),
                                    child: Text(
                                      '${i + 1}',
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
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
                        ),
                        if (_step > 0)
                          TextButton.icon(
                            key: const Key('welcome_skip_tour_btn'),
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: _saving
                                ? null
                                : () => _start(markTutorialDone: true),
                            icon: const Icon(Icons.skip_next_rounded, size: 16),
                            label: Text(isFa ? 'رد کردن' : 'Skip'),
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
                                  ? 'طرح اصلی IceDragon (پیش‌فرض)'
                                  : 'Original IceDragon (Default)',
                            ),
                            selected:
                                widget.settings.designTheme ==
                                AppDesignTheme.original,
                            onSelected: (_) => widget.settings.update(
                              designTheme: AppDesignTheme.original,
                            ),
                          ),
                          ChoiceChip(
                            label: Text(
                              isFa
                                  ? 'میراث ایران باستان (تخت جمشید)'
                                  : 'Persian Heritage (Persepolis)',
                            ),
                            selected:
                                widget.settings.designTheme ==
                                AppDesignTheme.achaemenid,
                            onSelected: (_) => widget.settings.update(
                              designTheme: AppDesignTheme.achaemenid,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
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
                                widget.settings.themeStyle ==
                                AppThemeStyle.aurora,
                            onSelected: (_) => widget.settings.update(
                              themeStyle: AppThemeStyle.aurora,
                              themeMode: ThemeMode.dark,
                            ),
                          ),
                          ChoiceChip(
                            label: Text(ms.themeClassicDark),
                            selected:
                                widget.settings.themeStyle ==
                                AppThemeStyle.dark,
                            onSelected: (_) => widget.settings.update(
                              themeStyle: AppThemeStyle.dark,
                              themeMode: ThemeMode.dark,
                            ),
                          ),
                          ChoiceChip(
                            label: Text(ms.themeCrispLight),
                            selected:
                                widget.settings.themeStyle ==
                                AppThemeStyle.light,
                            onSelected: (_) => widget.settings.update(
                              themeStyle: AppThemeStyle.light,
                              themeMode: ThemeMode.light,
                            ),
                          ),
                        ],
                      ),
                    ] else ...[
                      _TourSlideCard(
                        badge: slides[_step - 1].badge,
                        icon: slides[_step - 1].icon,
                        symbol: slides[_step - 1].symbol,
                        isAchaemenid: isAchaemenid,
                        color: scheme.primary,
                        title: slides[_step - 1].title,
                        subtitle: slides[_step - 1].subtitle,
                        bullets: slides[_step - 1].bullets,
                      ),
                      if (_step == totalSteps - 1) ...[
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
                        if (_step > 0 && _step < totalSteps - 1) ...[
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
                            onPressed: _saving ? null : () => _start(),
                            child: Text(
                              widget.tourOnly
                                  ? (isFa ? 'بستن' : 'Done')
                                  : l.start,
                            ),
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
    required this.badge,
    required this.icon,
    required this.symbol,
    required this.isAchaemenid,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.bullets,
  });

  final String badge;
  final IconData icon;
  final AchaemenidSymbol symbol;
  final bool isAchaemenid;
  final Color color;
  final String title;
  final String subtitle;
  final List<String> bullets;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(isAchaemenid ? 12 : 18),
        border: Border.all(color: color.withValues(alpha: 0.30)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                badge,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: color,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Center(
            child: isAchaemenid
                ? AchaemenidSymbolBadge(
                    symbol: symbol,
                    size: 48,
                    color: color,
                    backgroundColor: color.withValues(alpha: 0.14),
                    borderColor: color.withValues(alpha: 0.40),
                  )
                : Icon(icon, size: 42, color: color),
          ),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 12),
          for (final b in bullets) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(
                      Icons.check_circle_rounded,
                      size: 16,
                      color: color,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      b,
                      style: theme.textTheme.bodyMedium?.copyWith(height: 1.42),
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
