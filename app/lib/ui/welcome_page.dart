import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';

import '../app_settings.dart';
import '../core/android_core.dart';
import '../core/core_controller.dart';
import '../l10n/app_localizations.dart';
import '../mobile/mobile_strings.dart';
import 'achaemenid_symbols.dart';
import 'app_tour_anchor.dart';
import 'feature_guide_page.dart';
import 'persian_theme_widgets.dart';
import 'widgets.dart';

/// Complete 6-section tutorial slides covering every part of IceDragon VPN
/// with live dark spotlight focus targets on Home.
class _TutorialSlideSpec {
  const _TutorialSlideSpec({
    required this.badge,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.symbol,
    required this.target,
    required this.bullets,
    this.homeMode,
    this.circleSpotlight = false,
  });

  final String badge;
  final String title;
  final String subtitle;
  final IconData icon;
  final AchaemenidSymbol symbol;
  final AppTourTarget target;
  final String? homeMode;
  final bool circleSpotlight;
  final List<String> bullets;
}

List<_TutorialSlideSpec> _buildTutorialSlides(bool isFa) => [
  _TutorialSlideSpec(
    badge: isFa ? 'بخش ۱ از ۶ · دکمه اصلی و سه حالت' : '1 / 6 · Home & Main Control',
    title: isFa
        ? 'دکمه بزرگ اتصال و سه طومار VPN · DNS · Proxy'
        : 'One Unified VPN Button & Three Mode Scrolls',
    subtitle: isFa
        ? 'قانون ساده برنامه: اول سرویس یا حالت را انتخاب کنید، بعد فقط همین دکمه را بزنید.'
        : 'Simple rule: select any mode or server first, then connect/disconnect exclusively here.',
    icon: Icons.power_settings_new_rounded,
    symbol: AchaemenidSymbol.faravahar,
    target: AppTourTarget.powerOrb,
    homeMode: 'vpn',
    circleSpotlight: true,
    bullets: isFa
        ? const [
            'روشن و خاموش کردن VPN، تغییر DNS یا شروع پروکسی همیشه از همین دکمه اصلی انجام می‌شود و از نوار پایین بین سه طومار VPN، DNS و Proxy جابه‌جا شوید.',
            'در ویندوز و مک می‌توانید پایین همین بخش بین حالت TUN (کل سیستم و بازی‌ها)، پروکسی سیستم و فقط‌پروکسی جابه‌جا شوید.',
          ]
        : const [
            'All modes (VPN, DNS, and Proxy) connect and disconnect exclusively via this top Power Orb and switch cleanly using the bottom scroll bar.',
            'Switch cleanly between full-device TUN mode, System Proxy, or local Proxy-only mode right below.',
          ],
  ),
  _TutorialSlideSpec(
    badge: isFa ? 'بخش ۲ از ۶ · سرورها و وارپ' : '2 / 6 · Servers, WARP & V2Ray',
    title: isFa
        ? 'بخش سرورها: همه، موزیلا، کلودفلر WARP و V2Ray'
        : 'Multi-Section Servers: All, Mozilla, WARP & Subs',
    subtitle: isFa
        ? 'تست پینگ همزمان همه پروتکل‌ها، ساخت وارپ رایگان و ایمپورت اشتراک و QR.'
        : 'Compare live latency across all servers, create WARP, or import V2Ray/OpenVPN configs.',
    icon: Icons.public_rounded,
    symbol: AchaemenidSymbol.column,
    target: AppTourTarget.serversArea,
    homeMode: 'vpn',
    bullets: isFa
        ? const [
            'پینگ همه سرورها (موزیلا، وارپ و V2Ray) همزمان گرفته می‌شود تا سریع‌ترین سرور با پرچم کشور را انتخاب کنید.',
            'کاربران رایگان روزی ۱ بار می‌توانند اکانت کلودفلر WARP یا MASQUE بسازند و حذف آن سهمیه را برنمی‌گرداند (کاربران Pro محدودیتی ندارند).',
          ]
        : const [
            'Compare pings across Mozilla, WARP, VLESS/VMess/Trojan/Hysteria2/WireGuard/OpenVPN in one place.',
            'Free plan includes 1 Cloudflare WARP/MASQUE creation per day (not reset on delete); Pro unlocks unlimited creations.',
          ],
  ),
  _TutorialSlideSpec(
    badge: isFa ? 'بخش ۳ از ۶ · پروکسی تلگرام و مرورگر' : '3 / 6 · Telegram & Browser Proxy',
    title: isFa
        ? 'پروکسی تلگرام (FakeTLS/dd) و افزونه مرورگر'
        : '1-Click Telegram Proxy & Extension Sync',
    subtitle: isFa
        ? 'اتصال فوری تلگرام بدون نیاز به فیلترشکن کل گوشی یا سیستم.'
        : 'Connect Telegram directly or route only browser traffic via the extension.',
    icon: Icons.send_rounded,
    symbol: AchaemenidSymbol.simurgh,
    target: AppTourTarget.scrollNav,
    homeMode: 'proxy',
    bullets: isFa
        ? const [
            'با دکمه «ساخت و اتصال مستقیم در تلگرام» سرور محلی روشن شده و تلگرام با یک کلیک وصل می‌شود (تا ۳ پروکسی در نسخه رایگان، نامحدود در Pro).',
            'در حالت مرورگر هم پروکسی کروم و فایرفاکس هماهنگ شده و با قطع اتصال فوراً پاک می‌شود.',
          ]
        : const [
            'Start the built-in MTProto/SOCKS5 relay in one tap (up to 3 proxies on Free plan, unlimited on Pro).',
            'Browser proxy syncs directly with Chrome & Firefox extensions and clears cleanly on disconnect.',
          ],
  ),
  _TutorialSlideSpec(
    badge: isFa ? 'بخش ۴ از ۶ · دی‌ان‌اس هوشمند' : '4 / 6 · Smart & Automatic DNS',
    title: isFa
        ? 'دی‌ان‌اس اتوماتیک هوشمند و گیمینگ'
        : 'Deterministic Automatic & Anti-Sanction DNS',
    subtitle: isFa
        ? 'انتخاب سریع‌ترین DNS سالم به جای انتخاب تصادفی، به همراه شکن، الکترو و رادار.'
        : 'Live parallel reachability probing across Shecan, Electro, Radar, Cloudflare & Comss AI.',
    icon: Icons.dns_rounded,
    symbol: AchaemenidSymbol.lotusRosette,
    target: AppTourTarget.scrollNav,
    homeMode: 'dns',
    bullets: isFa
        ? const [
            'حالت «اتوماتیک هوشمند» سریع‌ترین سرور بدون پکت‌لاس را روی اینترنت فعلی شما انتخاب و با دکمه پاور فعال می‌کند.',
            'تمام DNSهای قدیمی و جدید (شکن، الکترو، بگذر، ۴۰۳، کلادفلر و DNS دلخواه شما) در این بخش آماده‌اند.',
          ]
        : const [
            'Automatic mode probes response time and packet loss to apply the fastest healthy DNS server.',
            'Includes all legacy and modern presets alongside custom user DNS resolvers.',
          ],
  ),
  _TutorialSlideSpec(
    badge: isFa ? 'بخش ۵ از ۶ · اتوپایلت شبکه' : '5 / 6 · Network Auto-Pilot & Tools',
    title: isFa
        ? 'اتوپایلت شبکه (VPN · تلگرام · DNS)'
        : 'Network Auto-Pilot, Split Tunnel & Diagnostics',
    subtitle: isFa
        ? 'اتوپایلت همیشه در بالای صفحه اصلی برای کالیبره کردن کل شبکه شما آماده است.'
        : 'Auto-Pilot sits right on Home to calibrate Fragment, Telegram fallback & DoH automatically.',
    icon: Icons.auto_mode_rounded,
    symbol: AchaemenidSymbol.immortalShield,
    target: AppTourTarget.autoPilot,
    homeMode: 'vpn',
    bullets: isFa
        ? const [
            'دکمه «اتوپایلت» برای کل ارتباط شبکه است: Fragment برای VPN، پورت ۸۰/۴۴۳ و TLS Split برای تلگرام و DoH برای دی‌ان‌اس را خودکار تنظیم می‌کند.',
            'تفکیک برنامه‌ها (مسیر و برنامه‌ها) و تایمر قطع خودکار نیز از بخش ابزارها و تنظیمات در دسترس شماست.',
          ]
        : const [
            'Auto-Pilot calibrates Fragment for VPN, TLS Split & port 80/443 for Telegram Proxy, and DoH reachability.',
            'Split Tunneling and auto-disconnect Connection Timer help keep banking apps direct and sessions controlled.',
          ],
  ),
  _TutorialSlideSpec(
    badge: isFa ? 'بخش ۶ از ۶ · تنظیمات و ظاهر' : '6 / 6 · Themes, Settings & Guide',
    title: isFa
        ? 'طرح کلاسیک و تم هخامنشی + تنظیمات و راهنما'
        : 'Classic & Persepolis Themes, Settings & Guide',
    subtitle: isFa
        ? 'هر زمان خواستید تم را تغییر دهید، راهنمای قابلیت‌ها را بخوانید یا این آموزش را دوباره پخش کنید.'
        : 'Switch Classic/Persepolis themes, open the Feature Guide, or replay this spotlight tour anytime.',
    icon: Icons.palette_outlined,
    symbol: AchaemenidSymbol.shirdal,
    target: AppTourTarget.settingsBtn,
    homeMode: 'vpn',
    bullets: isFa
        ? const [
            'در «تنظیمات ← عمومی» می‌توانید بین ظاهر دایره‌ای کلاسیک و طرح باستانی تخت جمشید هخامنشی جابه‌جا شوید.',
            'بخش «راهنمای قابلیت‌ها» و گزینه پخش مجدد این آموزش همیشه در صفحه تنظیمات در دسترس هستند.',
          ]
        : const [
            'Switch between the default Classic design and the Persepolis Heritage theme in Settings -> General.',
            'Open Feature Guide or replay this step-by-step spotlight tutorial anytime from Settings.',
          ],
  ),
];

/// Launches the interactive Mirrly-style dark spotlight walkthrough covering
/// live UI elements across IceDragon VPN.
Future<void> showInteractiveAppTour(
  BuildContext context, {
  required CoreController core,
  required AppSettings settings,
}) async {
  await showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (ctx, _, _) => AppTutorialDialog(core: core, settings: settings),
  );
  if (settings.showTutorialOnStart) {
    settings.update(showTutorialOnStart: false);
  }
}

/// Interactive blackout spotlight overlay (Mirrly-style) with a focused hole punch
/// highlighting each live control on Home + floating explanation bubble.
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
  Rect? _focusRect;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncStepTarget());
  }

  void _syncStepTarget() {
    if (!mounted) return;
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final slides = _buildTutorialSlides(isFa);
    final slide = slides[_index];
    if (slide.homeMode != null && widget.settings.homeConnectionMode != slide.homeMode) {
      widget.settings.update(homeConnectionMode: slide.homeMode);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final measured = AppTourController.rectFor(slide.target);
      if (measured != _focusRect) {
        setState(() => _focusRect = measured);
      }
    });
  }

  void _selectStep(int next) {
    if (!mounted) return;
    setState(() => _index = next);
    _syncStepTarget();
  }

  void _close() {
    if (widget.settings.showTutorialOnStart) {
      widget.settings.update(showTutorialOnStart: false);
    }
    if (widget.settings.homeConnectionMode != 'vpn' && !(widget.core.status?.proxyOn ?? false)) {
      widget.settings.update(homeConnectionMode: 'vpn');
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final isFa = Localizations.localeOf(context).languageCode == 'fa';
    final theme = Theme.of(context);
    final p = PersianColors.of(context);
    final slides = _buildTutorialSlides(isFa);
    final slide = slides[_index];
    final accent = p.isAchaemenid ? p.goldAccent : const Color(0xFF38BDF8);
    final screen = MediaQuery.sizeOf(context);
    final pad = MediaQuery.paddingOf(context);

    // Clamp target rect inside visible screen bounds with generous spotlight breathing room.
    Rect? spotlight;
    final raw = _focusRect ?? AppTourController.rectFor(slide.target);
    if (raw != null && raw.width > 0 && raw.height > 0) {
      final clipped = raw.intersect(
        Rect.fromLTWH(8, pad.top + 8, screen.width - 16, screen.height - pad.bottom - 16),
      );
      if (clipped.width > 8 && clipped.height > 8) {
        final padded = clipped.inflate(8);
        spotlight = slide.circleSpotlight
            ? Rect.fromCircle(
                center: padded.center,
                radius: (padded.longestSide / 2).clamp(36.0, screen.shortestSide * 0.34),
              )
            : padded;
      }
    }

    // Place the callout bubble on the half of the screen that has the most vertical space
    // so the highlighted widget itself remains clearly illuminated and unobstructed.
    final bool placeAbove;
    final double maxBubbleHeight;
    final double? topPos;
    final double? bottomPos;
    if (spotlight != null) {
      final spaceAbove = spotlight.top - (pad.top + 12);
      final spaceBelow = (screen.height - pad.bottom - 12) - spotlight.bottom;
      placeAbove = spaceAbove >= spaceBelow && spaceAbove >= 220;
      if (placeAbove) {
        bottomPos = (screen.height - spotlight.top) + 14;
        topPos = null;
        maxBubbleHeight = (spaceAbove - 14).clamp(180.0, screen.height * 0.56);
      } else {
        topPos = spotlight.bottom + 14;
        bottomPos = null;
        maxBubbleHeight = (spaceBelow - 14).clamp(180.0, screen.height * 0.58);
      }
    } else {
      placeAbove = false;
      topPos = null;
      bottomPos = null;
      maxBubbleHeight = (screen.height * 0.78).clamp(240.0, 540.0);
    }

    final bubble = Material(
      key: const Key('app_tutorial_dialog'),
      color: p.isAchaemenid ? const Color(0xFA10213A) : const Color(0xFA111A2E),
      elevation: 18,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(p.isAchaemenid ? 14 : 20),
        side: BorderSide(color: accent.withValues(alpha: 0.65), width: 1.4),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 460,
          maxHeight: maxBubbleHeight,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header: Title badge + Skip
              Row(
                children: [
                  Icon(Icons.tips_and_updates_rounded, size: 18, color: accent),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      isFa ? 'راهنمای تعاملی IceDragon' : 'Interactive Tour',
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
                      foregroundColor: Colors.white70,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    ),
                    onPressed: _close,
                    icon: const Icon(Icons.close_rounded, size: 16),
                    label: Text(
                      isFa ? 'رد کردن' : 'Skip',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),

              // Step progress dots 1..6
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (var i = 0; i < slides.length; i++)
                    InkWell(
                      key: Key('tutorial_step_dot_$i'),
                      onTap: () => _selectStep(i),
                      borderRadius: BorderRadius.circular(999),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                        decoration: BoxDecoration(
                          color: i == _index
                              ? accent.withValues(alpha: 0.24)
                              : Colors.white.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: i == _index ? accent : Colors.white24,
                          ),
                        ),
                        child: Text(
                          '${i + 1}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: i == _index ? accent : Colors.white70,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),

              // Scrollable step explanation body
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
                        onDark: true,
                      ),
                      if (_index == slides.length - 1) ...[
                        const SizedBox(height: 8),
                        OutlinedButton.icon(
                          key: const Key('tutorial_open_feature_guide_btn'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: BorderSide(color: accent.withValues(alpha: 0.5)),
                          ),
                          onPressed: () {
                            Navigator.of(context).pop();
                            if (widget.settings.showTutorialOnStart) {
                              widget.settings.update(showTutorialOnStart: false);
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
                                ? 'مشاهده راهنمای کامل قابلیت‌ها'
                                : MobileStrings.of(context).sectionFeatureGuide,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 10),
              // Back + Next / Finish controls
              Row(
                children: [
                  if (_index > 0) ...[
                    Expanded(
                      child: OutlinedButton(
                        key: const Key('tutorial_prev_btn'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white24),
                        ),
                        onPressed: () => _selectStep(_index - 1),
                        child: Text(isFa ? 'قبلی' : 'Back'),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    flex: 2,
                    child: FilledButton.icon(
                      key: const Key('tutorial_next_or_done_btn'),
                      style: FilledButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: const Color(0xFF0A1220),
                      ),
                      onPressed: () {
                        if (_index < slides.length - 1) {
                          _selectStep(_index + 1);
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
                            : (isFa ? 'شروع استفاده' : 'Finish'),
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

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          // Mirrly-style dark blackout scrim with clean cutout hole over the focused button/panel
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (_index < slides.length - 1) {
                  _selectStep(_index + 1);
                }
              },
              child: CustomPaint(
                painter: _SpotlightOverlayPainter(
                  spotlight: spotlight,
                  circle: slide.circleSpotlight,
                  accent: accent,
                ),
              ),
            ),
          ),
          if (spotlight != null)
            Positioned(
              left: 14,
              right: 14,
              top: topPos,
              bottom: bottomPos,
              child: Center(
                heightFactor: 1.0,
                child: bubble,
              ),
            )
          else
            Positioned.fill(
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
                  child: Center(child: bubble),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Paints the pitch-dark spotlight scrim with a bright cutout window and luminous halo border.
class _SpotlightOverlayPainter extends CustomPainter {
  const _SpotlightOverlayPainter({
    required this.spotlight,
    required this.circle,
    required this.accent,
  });

  final Rect? spotlight;
  final bool circle;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final full = Offset.zero & size;
    canvas.saveLayer(full, Paint());
    canvas.drawRect(
      full,
      Paint()..color = const Color(0xD903060E),
    );
    final hole = spotlight;
    if (hole != null && hole.width > 0 && hole.height > 0) {
      final clearPaint = Paint()..blendMode = BlendMode.dstOut;
      if (circle) {
        canvas.drawCircle(hole.center, hole.shortestSide / 2, clearPaint);
      } else {
        canvas.drawRRect(
          RRect.fromRectAndRadius(hole, const Radius.circular(18)),
          clearPaint,
        );
      }
    }
    canvas.restore();

    if (hole != null && hole.width > 0 && hole.height > 0) {
      final glowPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..color = accent.withValues(alpha: 0.92);
      final haloPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8.0
        ..color = accent.withValues(alpha: 0.24);
      if (circle) {
        final r = hole.shortestSide / 2;
        canvas.drawCircle(hole.center, r + 3, haloPaint);
        canvas.drawCircle(hole.center, r, glowPaint);
      } else {
        final rrect = RRect.fromRectAndRadius(hole, const Radius.circular(18));
        canvas.drawRRect(rrect.inflate(3), haloPaint);
        canvas.drawRRect(rrect, glowPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SpotlightOverlayPainter oldDelegate) =>
      oldDelegate.spotlight != spotlight ||
      oldDelegate.circle != circle ||
      oldDelegate.accent != accent;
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
    this.onDark = false,
  });

  final String badge;
  final IconData icon;
  final AchaemenidSymbol symbol;
  final bool isAchaemenid;
  final Color color;
  final String title;
  final String subtitle;
  final List<String> bullets;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final titleColor = onDark
        ? const Color(0xFFF3E9D2)
        : theme.colorScheme.onSurface;
    final subColor = onDark
        ? const Color(0xFFCAD4E4)
        : theme.colorScheme.onSurfaceVariant;
    final bodyColor = onDark
        ? const Color(0xFFEBE4D4)
        : theme.colorScheme.onSurface;
    return Container(
      padding: const EdgeInsets.all(14),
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
          const SizedBox(height: 8),
          Center(
            child: isAchaemenid
                ? AchaemenidSymbolBadge(
                    symbol: symbol,
                    size: 42,
                    color: color,
                    backgroundColor: color.withValues(alpha: 0.14),
                    borderColor: color.withValues(alpha: 0.40),
                  )
                : Icon(icon, size: 36, color: color),
          ),
          const SizedBox(height: 8),
          Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: subColor,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 10),
          for (final b in bullets) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 7),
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
                      style: theme.textTheme.bodyMedium?.copyWith(
                        height: 1.40,
                        color: bodyColor,
                      ),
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
