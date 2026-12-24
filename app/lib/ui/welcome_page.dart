import 'dart:io';
import 'dart:math' as math;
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
    badge: isFa ? 'قدم ۱ از ۶ · دکمه اصلی' : '1 / 6 · Main Power Button',
    title: isFa
        ? 'دکمه بزرگ برای آزاد کردن اینترنت'
        : 'One Big Button to Connect Everything',
    subtitle: isFa
        ? 'فقط با زدن همین دکمه بزرگ بالا، فیلترشکن روشن و خاموش می‌شود.'
        : 'Pick what you want below, then tap this big button to turn it on or off.',
    icon: Icons.power_settings_new_rounded,
    symbol: AchaemenidSymbol.faravahar,
    target: AppTourTarget.powerOrb,
    homeMode: 'vpn',
    circleSpotlight: true,
    bullets: isFa
        ? const [
            'از نوار پایین انتخاب کنید چه کاری می‌خواهید: ۱) آزاد کردن کل گوشی و سیستم، ۲) باز کردن سایت‌ها و بازی‌ها، یا ۳) فقط وصل کردن تلگرام.',
            'بعد از انتخاب، کافیست همین دکمه بزرگ دایره‌ای را بزنید تا وصل شود و هر وقت کارتان تمام شد دوباره بزنید تا خاموش شود.',
          ]
        : const [
            'Choose what you need at the bottom: full VPN, fast game/site DNS, or Telegram-only access.',
            'Then tap this big center button to connect, and tap it again anytime to turn off.',
          ],
  ),
  _TutorialSlideSpec(
    badge: isFa ? 'قدم ۲ از ۶ · انتخاب کشور و سرور' : '2 / 6 · Choose Server or Country',
    title: isFa
        ? 'انتخاب کشور و سرور پرسرعت'
        : 'Pick Any Country or VPN Service Easily',
    subtitle: isFa
        ? 'اینجا انتخاب می‌کنید اینترنت از کدام کشور یا سرویس وصل شود.'
        : 'Choose Mozilla countries, Windscribe, Cloudflare WARP, or your personal servers.',
    icon: Icons.public_rounded,
    symbol: AchaemenidSymbol.column,
    target: AppTourTarget.serversArea,
    homeMode: 'vpn',
    bullets: isFa
        ? const [
            'می‌توانید از بین کشورهای مختلف، حساب‌های ویندسکرایب، کلودفلر یا لینک‌های شخصی خودتان، سریع‌ترین گزینه را انتخاب کنید.',
            'دکمه تست سرعت کنار هر سرور عدد سبزی نشان می‌دهد تا راحت بفهمید کدام بهتر کار می‌کند.',
          ]
        : const [
            'Pick a country or service and run one tap to see which server responds fastest.',
            'Clicking a server selects it safely; the top Power button starts the connection.',
          ],
  ),
  _TutorialSlideSpec(
    badge: isFa ? 'قدم ۳ از ۶ · وصل کردن تلگرام' : '3 / 6 · Connect Telegram Only',
    title: isFa
        ? 'باز کردن آسان تلگرام بدون فیلترشکن'
        : 'Open Telegram Directly With One Tap',
    subtitle: isFa
        ? 'اگر فقط می‌خواهید تلگرامتان باز شود و بقیه برنامه‌ها مثل همیشه بمانند.'
        : 'Keep other apps untouched while opening Telegram smoothly.',
    icon: Icons.send_rounded,
    symbol: AchaemenidSymbol.royalMessenger,
    target: AppTourTarget.scrollNav,
    homeMode: 'proxy',
    bullets: isFa
        ? const [
            'وقتی وارد این بخش می‌شوید یک دکمه سبز بزرگ می‌بینید؛ با زدن آن خودش پروکسی را می‌سازد و تلگرام را مستقیم باز می‌کند.',
            'تا ۳ پروکسی در نسخه رایگان آماده استفاده است و با ارتقا به اشتراک ویژه محدودیت برداشته می‌شود.',
          ]
        : const [
            'Tap the green button to start the proxy and jump straight into Telegram.',
            'Up to 3 proxies work on the free plan; Pro unlocks unlimited proxies.',
          ],
  ),
  _TutorialSlideSpec(
    badge: isFa ? 'قدم ۴ از ۶ · سایت‌ها و بازی‌ها' : '4 / 6 · Websites & Games',
    title: isFa
        ? 'باز کردن سایت‌ها و بازی‌های محدودشده'
        : 'Smart Route for Games & Blocked Websites',
    subtitle: isFa
        ? 'وقتی یک سایت یا بازی خطا می‌دهد، این بخش بدون افت سرعت بازش می‌کند.'
        : 'Automatic mode finds the fastest working helper for websites and online games.',
    icon: Icons.dns_rounded,
    symbol: AchaemenidSymbol.jamshidCup,
    target: AppTourTarget.scrollNav,
    homeMode: 'dns',
    bullets: isFa
        ? const [
            'اگر نمی‌دانید کدام گزینه بهتر است، «حالت خودکار» خودش همه را امتحان می‌کند و سریع‌ترین را برایتان روشن می‌گذارد.',
            'همه گزینه‌های معروف مثل شکن، الکترو، رادار و کلودفلر همین‌جا آماده انتخاب هستند.',
          ]
        : const [
            'Automatic mode tests several providers and picks the fastest healthy one for you.',
            'You can also choose trusted presets or add your own custom address.',
          ],
  ),
  _TutorialSlideSpec(
    badge: isFa ? 'قدم ۵ از ۶ · دکمه کمک‌یار خودکار' : '5 / 6 · Easy Auto Helper',
    title: isFa
        ? 'تنظیم خودکار برای اینترنت ضعیف و سخت'
        : 'One-Tap Helper When Connection Feels Stuck',
    subtitle: isFa
        ? 'هر وقت اینترنت بد بود یا تلگرام و فیلترشکن سخت وصل شدند، این دکمه را بزنید.'
        : 'This button sits on your home screen and automatically tunes the best bypass path.',
    icon: Icons.auto_mode_rounded,
    symbol: AchaemenidSymbol.arash,
    target: AppTourTarget.autoPilot,
    homeMode: 'vpn',
    bullets: isFa
        ? const [
            'این دکمه همیشه بالای صفحه اصلی است و خودش تنظیمات فنی را برای وی‌پی‌ان، تلگرام و سایت‌ها به‌صورت خودکار درست می‌کند.',
            'هیچ نیازی نیست دانش فنی داشته باشید؛ فقط بزنید و اجازه دهید خودش بهترین مسیر را پیدا کند.',
          ]
        : const [
            'Always handy at the top of Home to adjust VPN, Telegram proxy, and DNS settings together.',
            'No technical knowledge needed—just tap once and let it calibrate.',
          ],
  ),
  _TutorialSlideSpec(
    badge: isFa ? 'قدم ۶ از ۶ · ظاهر و راهنمای همیشگی' : '6 / 6 · Appearance & Help',
    title: isFa
        ? 'تغییر شکل برنامه و دیدن دوباره آموزش'
        : 'Pick Your Favorite Look & Revisit Help Anytime',
    subtitle: isFa
        ? 'از تنظیمات می‌توانید شکل برنامه را عوض کنید یا هر وقت خواستید همین راهنما را ببینید.'
        : 'Change themes, manage accounts, or replay this friendly guide anytime.',
    icon: Icons.palette_outlined,
    symbol: AchaemenidSymbol.mithraTorch,
    target: AppTourTarget.settingsBtn,
    homeMode: 'vpn',
    bullets: isFa
        ? const [
            'در «تنظیمات ← عمومی» هر وقت دوست داشتید ظاهر را بین حالت ساده و طرح باستانی تخت جمشید جابه‌جا کنید.',
            'اگر هم جایی یادتان رفت، دکمه همین آموزش و «راهنمای قابلیت‌ها» همیشه داخل تنظیمات در دسترس شماست.',
          ]
        : const [
            'Switch between Classic clean mode and Ancient Persepolis style in Settings -> General.',
            'You can always reopen this tutorial or the Feature Guide from Settings.',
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
  final prevMode = settings.homeConnectionMode;
  await showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (ctx, _, _) => AppTutorialDialog(core: core, settings: settings),
  );
  if (settings.homeConnectionMode != prevMode) {
    settings.update(homeConnectionMode: prevMode);
  }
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

class _AppTutorialDialogState extends State<AppTutorialDialog>
    with SingleTickerProviderStateMixin {
  int _index = 0;
  Rect? _focusRect;
  late final AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1650),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncStepTarget());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _pulseCtrl.stop();
      _pulseCtrl.value = 0.35;
    } else if (!_pulseCtrl.isAnimating) {
      _pulseCtrl.repeat();
    }
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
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
                      isFa ? 'راهنمای تعاملی هخامنش' : 'Interactive Tour',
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

              // Animated scrollable step explanation body
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 260),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, anim) => FadeTransition(
                          opacity: anim,
                          child: SlideTransition(
                            position: Tween<Offset>(
                              begin: const Offset(0, 0.05),
                              end: Offset.zero,
                            ).animate(anim),
                            child: child,
                          ),
                        ),
                        child: KeyedSubtree(
                          key: ValueKey(_index),
                          child: _TourSlideCard(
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
                        ),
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
          // Mirrly-style animated blackout spotlight scrim with pulsing waves
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (_index < slides.length - 1) {
                  _selectStep(_index + 1);
                }
              },
              child: AnimatedBuilder(
                animation: _pulseCtrl,
                builder: (context, _) => CustomPaint(
                  painter: _SpotlightOverlayPainter(
                    spotlight: spotlight,
                    circle: slide.circleSpotlight,
                    accent: accent,
                    pulse: _pulseCtrl.value,
                    pointFromTop: !placeAbove,
                  ),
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

/// Paints the pitch-dark spotlight scrim with an animated pulsing beacon ring
/// and gentle pointing arrow aiming directly toward the focused UI control.
class _SpotlightOverlayPainter extends CustomPainter {
  const _SpotlightOverlayPainter({
    required this.spotlight,
    required this.circle,
    required this.accent,
    this.pulse = 0.0,
    this.pointFromTop = true,
  });

  final Rect? spotlight;
  final bool circle;
  final Color accent;
  final double pulse;
  final bool pointFromTop;

  @override
  void paint(Canvas canvas, Size size) {
    final full = Offset.zero & size;
    canvas.saveLayer(full, Paint());
    canvas.drawRect(
      full,
      Paint()..color = const Color(0xDE03060E),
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
      final waveGrow = 3.0 + pulse * 14.0;
      final waveAlpha = ((1.0 - pulse) * 0.55).clamp(0.0, 0.55);
      final glowPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.8
        ..color = accent.withValues(alpha: 0.94);
      final haloPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8.0
        ..color = accent.withValues(alpha: 0.24);
      final ripplePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..color = accent.withValues(alpha: waveAlpha);
      if (circle) {
        final r = hole.shortestSide / 2;
        canvas.drawCircle(hole.center, r + waveGrow, ripplePaint);
        canvas.drawCircle(hole.center, r + 3, haloPaint);
        canvas.drawCircle(hole.center, r, glowPaint);
      } else {
        final rrect = RRect.fromRectAndRadius(hole, const Radius.circular(18));
        canvas.drawRRect(rrect.inflate(waveGrow), ripplePaint);
        canvas.drawRRect(rrect.inflate(3), haloPaint);
        canvas.drawRRect(rrect, glowPaint);
      }

      // Friendly animated bouncing arrow pointing toward the active spot
      final bob = math.sin(pulse * math.pi * 2) * 5.0;
      final tipX = hole.center.dx.clamp(28.0, size.width - 28.0);
      if (pointFromTop && hole.bottom + 24 < size.height - 40) {
        final tipY = hole.bottom + 4 + bob.abs();
        _drawBeaconArrow(canvas, Offset(tipX, tipY), up: true);
      } else if (hole.top > 36) {
        final tipY = hole.top - 4 - bob.abs();
        _drawBeaconArrow(canvas, Offset(tipX, tipY), up: false);
      }
    }
  }

  void _drawBeaconArrow(Canvas canvas, Offset tip, {required bool up}) {
    final dir = up ? 1.0 : -1.0;
    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(tip.dx - 8, tip.dy + 11 * dir)
      ..lineTo(tip.dx + 8, tip.dy + 11 * dir)
      ..close();
    canvas.drawPath(
      path,
      Paint()..color = accent.withValues(alpha: 0.95),
    );
  }

  @override
  bool shouldRepaint(covariant _SpotlightOverlayPainter oldDelegate) =>
      oldDelegate.spotlight != spotlight ||
      oldDelegate.circle != circle ||
      oldDelegate.accent != accent ||
      oldDelegate.pulse != pulse ||
      oldDelegate.pointFromTop != pointFromTop;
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
                                  ? 'میراث ایران باستان · تخت جمشید (پیش‌فرض)'
                                  : 'Persian Heritage · Persepolis (Default)',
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
                                  ? 'طرح کلاسیک (اختیاری)'
                                  : 'Classic Modern (Optional)',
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
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.82, end: 1.0),
              duration: const Duration(milliseconds: 340),
              curve: Curves.easeOutBack,
              builder: (context, scale, child) =>
                  Transform.scale(scale: scale, child: child),
              child: isAchaemenid
                  ? AchaemenidSymbolBadge(
                      symbol: symbol,
                      size: 48,
                      color: color,
                      backgroundColor: color.withValues(alpha: 0.14),
                      borderColor: color.withValues(alpha: 0.40),
                    )
                  : Icon(icon, size: 40, color: color),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
              fontSize: 17,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: subColor,
              fontSize: 13.5,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 10),
          for (final b in bullets) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Icon(
                      Icons.check_circle_rounded,
                      size: 18,
                      color: color,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      b,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 14.5,
                        height: 1.48,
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
