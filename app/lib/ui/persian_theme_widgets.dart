import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'achaemenid_symbols.dart';
import 'app_tour_anchor.dart';

/// Scroll section identifiers for the unified three-scroll navigation bar.
enum PersianScrollTab { vpn, dns, proxy }

/// Ink & surface palette for the 2,500-year-old Achaemenid / Shahnameh theme
/// (eye-comfort Persepolis basalt & matte travertine) as well as the selectable
/// Original IceDragon classic palette.
@immutable
class PersianColors extends ThemeExtension<PersianColors> {
  const PersianColors({
    required this.stoneCanvas,
    required this.stoneSurface,
    required this.stoneElevated,
    required this.stoneBorder,
    required this.goldAccent,
    required this.bronzeAccent,
    required this.lapisAccent,
    required this.crimsonAccent,
    required this.emeraldActive,
    required this.parchmentLight,
    required this.parchmentDark,
    required this.textPrimary,
    required this.textMuted,
    required this.isDark,
    this.isAchaemenid = true,
  });

  /// Exact ink colors for the three unrolled parchment scrolls.
  static const Color vpnScrollInk = Color(0xFF1F1D1A); // Charcoal Black
  static const Color dnsScrollInk = Color(0xFF122B6B); // Deep Lapis / Dark Blue
  static const Color proxyScrollInk = Color(0xFF7B1113); // Deep Crimson / Dark Red

  /// Persian Heritage Midnight Lapis (inspired by 2,500-year-old Persepolis
  /// stone reliefs, Achaemenid royal gold, firoozeh turquoise, and warm ivory).
  static const obsidian = PersianColors(
    stoneCanvas: Color(0xFF0B1A2F),
    stoneSurface: Color(0xFF12294A),
    stoneElevated: Color(0xFF18365E),
    stoneBorder: Color(0xFF274875),
    goldAccent: Color(0xFFC9A227),
    bronzeAccent: Color(0xFFE0B84C),
    lapisAccent: Color(0xFF2AA6A0),
    crimsonAccent: Color(0xFFB3261E),
    emeraldActive: Color(0xFF2AA6A0),
    parchmentLight: Color(0xFFEFE4C9),
    parchmentDark: Color(0xFFD8C7A3),
    textPrimary: Color(0xFFF3E9D2),
    textMuted: Color(0xFFC4BAA1),
    isDark: true,
    isAchaemenid: true,
  );

  /// Persian Heritage Sunlit Persepolis Limestone & Lapis (light mode).
  static const sunlit = PersianColors(
    stoneCanvas: Color(0xFFF3EDE0),
    stoneSurface: Color(0xFFFCF9F2),
    stoneElevated: Color(0xFFE8DFCC),
    stoneBorder: Color(0xFFCABAA0),
    goldAccent: Color(0xFF9E7714),
    bronzeAccent: Color(0xFFB88E22),
    lapisAccent: Color(0xFF163B6E),
    crimsonAccent: Color(0xFFA6261E),
    emeraldActive: Color(0xFF1B8680),
    parchmentLight: Color(0xFFF5EEDB),
    parchmentDark: Color(0xFFE2D4B7),
    textPrimary: Color(0xFF142238),
    textMuted: Color(0xFF535E70),
    isDark: false,
    isAchaemenid: true,
  );

  /// Original IceDragon VPN classic Sapphire-Slate dark palette.
  static const originalDark = PersianColors(
    stoneCanvas: Color(0xFF080D1A),
    stoneSurface: Color(0xFF10192D),
    stoneElevated: Color(0xFF172540),
    stoneBorder: Color(0xFF233554),
    goldAccent: Color(0xFF38BDF8),
    bronzeAccent: Color(0xFF60A5FA),
    lapisAccent: Color(0xFF2DD4BF),
    crimsonAccent: Color(0xFFF43F5E),
    emeraldActive: Color(0xFF14B8A6),
    parchmentLight: Color(0xFF172540),
    parchmentDark: Color(0xFF0F182B),
    textPrimary: Color(0xFFF8FAFC),
    textMuted: Color(0xFF94A3B8),
    isDark: true,
    isAchaemenid: false,
  );

  /// Original IceDragon VPN classic Crisp Daylight light palette.
  static const originalLight = PersianColors(
    stoneCanvas: Color(0xFFF4F7FB),
    stoneSurface: Color(0xFFFFFFFF),
    stoneElevated: Color(0xFFEBF0F7),
    stoneBorder: Color(0xFFD5DFEE),
    goldAccent: Color(0xFF2563EB),
    bronzeAccent: Color(0xFF3B82F6),
    lapisAccent: Color(0xFF0D9488),
    crimsonAccent: Color(0xFFE11D48),
    emeraldActive: Color(0xFF059669),
    parchmentLight: Color(0xFFFFFFFF),
    parchmentDark: Color(0xFFE8EEF7),
    textPrimary: Color(0xFF0F172A),
    textMuted: Color(0xFF475569),
    isDark: false,
    isAchaemenid: false,
  );

  static PersianColors of(BuildContext context) {
    final ext = Theme.of(context).extension<PersianColors>();
    if (ext != null) return ext;
    return Theme.of(context).brightness == Brightness.dark ? obsidian : sunlit;
  }

  final Color stoneCanvas;
  final Color stoneSurface;
  final Color stoneElevated;
  final Color stoneBorder;
  final Color goldAccent;
  final Color bronzeAccent;
  final Color lapisAccent;
  final Color crimsonAccent;
  final Color emeraldActive;
  final Color parchmentLight;
  final Color parchmentDark;
  final Color textPrimary;
  final Color textMuted;
  final bool isDark;
  final bool isAchaemenid;

  static Color inkForTab(PersianScrollTab tab) => switch (tab) {
    PersianScrollTab.vpn => vpnScrollInk,
    PersianScrollTab.dns => dnsScrollInk,
    PersianScrollTab.proxy => proxyScrollInk,
  };

  /// High-contrast dark navy ink harmonizing with both IceDragon and Persian palettes.
  static const Color darkInk = Color(0xFF0B1A2F);

  /// Deepest midnight ink used when [darkInk] falls slightly below WCAG AA 4.5:1.
  static const Color deepDarkInk = Color(0xFF071120);

  /// Computes the WCAG 2.1 contrast ratio between two opaque colors (1.0–21.0).
  static double contrastRatio(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    final lighter = math.max(la, lb);
    final darker = math.min(la, lb);
    return (lighter + 0.05) / (darker + 0.05);
  }

  /// Returns an accessible foreground color (dark ink or white) for text/icons
  /// painted over [background], guaranteeing WCAG AA (≥ 4.5:1) whenever possible.
  static Color contrastForeground(Color background) {
    final whiteRatio = contrastRatio(Colors.white, background);
    final darkRatio = contrastRatio(darkInk, background);
    if (darkRatio >= 4.5 && darkRatio >= whiteRatio) return darkInk;
    if (whiteRatio >= 4.5 && whiteRatio >= darkRatio) return Colors.white;
    final deepRatio = contrastRatio(deepDarkInk, background);
    if (deepRatio >= 4.5) return deepDarkInk;
    final blackRatio = contrastRatio(Colors.black, background);
    if (blackRatio >= 4.5) return Colors.black;
    return darkRatio >= whiteRatio ? darkInk : Colors.white;
  }

  /// Picks an accessible foreground maximizing the worst-case contrast across
  /// every color stop in a gradient.
  static Color contrastForegroundForGradient(List<Color> stops) {
    if (stops.isEmpty) return darkInk;
    if (stops.length == 1) return contrastForeground(stops.first);
    double minRatioFor(Color fg) =>
        stops.map((s) => contrastRatio(fg, s)).reduce(math.min);
    final candidates = [darkInk, Colors.white, deepDarkInk, Colors.black];
    var best = darkInk;
    var bestRatio = minRatioFor(best);
    if (bestRatio >= 4.5 && bestRatio >= minRatioFor(Colors.white)) return best;
    for (final c in candidates) {
      final r = minRatioFor(c);
      if (r > bestRatio) {
        best = c;
        bestRatio = r;
      }
    }
    return best;
  }

  /// Ensures [foreground] reaches [minRatio] contrast against EVERY stop in
  /// [stops] while preserving its hue as closely as possible.
  static Color ensureReadableOnStops(
    Color foreground,
    List<Color> stops, {
    double minRatio = 4.5,
  }) {
    if (stops.isEmpty) return foreground;
    double minRatioFor(Color fg) =>
        stops.map((s) => contrastRatio(fg, s)).reduce(math.min);
    if (minRatioFor(foreground) >= minRatio) return foreground;
    final target = contrastForegroundForGradient(stops);
    for (var step = 1; step <= 12; step++) {
      final candidate = Color.lerp(foreground, target, step / 12.0)!;
      if (minRatioFor(candidate) >= minRatio) return candidate;
    }
    return target;
  }

  /// Shifts [foreground] toward high-contrast ink only as much as needed so it
  /// reaches [minRatio] contrast against [background] while preserving its hue.
  static Color ensureReadable(
    Color foreground,
    Color background, {
    double minRatio = 4.5,
  }) {
    if (contrastRatio(foreground, background) >= minRatio) return foreground;
    final target = contrastForeground(background);
    for (var step = 1; step <= 12; step++) {
      final candidate = Color.lerp(foreground, target, step / 12.0)!;
      if (contrastRatio(candidate, background) >= minRatio) return candidate;
    }
    return target;
  }

  @override
  PersianColors copyWith({
    Color? stoneCanvas,
    Color? stoneSurface,
    Color? stoneElevated,
    Color? stoneBorder,
    Color? goldAccent,
    Color? bronzeAccent,
    Color? lapisAccent,
    Color? crimsonAccent,
    Color? emeraldActive,
    Color? parchmentLight,
    Color? parchmentDark,
    Color? textPrimary,
    Color? textMuted,
    bool? isDark,
    bool? isAchaemenid,
  }) => PersianColors(
    stoneCanvas: stoneCanvas ?? this.stoneCanvas,
    stoneSurface: stoneSurface ?? this.stoneSurface,
    stoneElevated: stoneElevated ?? this.stoneElevated,
    stoneBorder: stoneBorder ?? this.stoneBorder,
    goldAccent: goldAccent ?? this.goldAccent,
    bronzeAccent: bronzeAccent ?? this.bronzeAccent,
    lapisAccent: lapisAccent ?? this.lapisAccent,
    crimsonAccent: crimsonAccent ?? this.crimsonAccent,
    emeraldActive: emeraldActive ?? this.emeraldActive,
    parchmentLight: parchmentLight ?? this.parchmentLight,
    parchmentDark: parchmentDark ?? this.parchmentDark,
    textPrimary: textPrimary ?? this.textPrimary,
    textMuted: textMuted ?? this.textMuted,
    isDark: isDark ?? this.isDark,
    isAchaemenid: isAchaemenid ?? this.isAchaemenid,
  );

  @override
  PersianColors lerp(ThemeExtension<PersianColors>? other, double t) {
    if (other is! PersianColors) return this;
    return PersianColors(
      stoneCanvas: Color.lerp(stoneCanvas, other.stoneCanvas, t)!,
      stoneSurface: Color.lerp(stoneSurface, other.stoneSurface, t)!,
      stoneElevated: Color.lerp(stoneElevated, other.stoneElevated, t)!,
      stoneBorder: Color.lerp(stoneBorder, other.stoneBorder, t)!,
      goldAccent: Color.lerp(goldAccent, other.goldAccent, t)!,
      bronzeAccent: Color.lerp(bronzeAccent, other.bronzeAccent, t)!,
      lapisAccent: Color.lerp(lapisAccent, other.lapisAccent, t)!,
      crimsonAccent: Color.lerp(crimsonAccent, other.crimsonAccent, t)!,
      emeraldActive: Color.lerp(emeraldActive, other.emeraldActive, t)!,
      parchmentLight: Color.lerp(parchmentLight, other.parchmentLight, t)!,
      parchmentDark: Color.lerp(parchmentDark, other.parchmentDark, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      isDark: t < 0.5 ? isDark : other.isDark,
      isAchaemenid: t < 0.5 ? isAchaemenid : other.isAchaemenid,
    );
  }
}

/// Twelve-petal Achaemenid Persepolis Lotus Rosette painted around the primary
/// Power Seal with carved cuneiform dial ticks and bronze filigree.
class LotusRosettePainter extends CustomPainter {
  LotusRosettePainter({
    required this.ringColor,
    required this.goldColor,
    required this.active,
    required this.connecting,
  });

  final Color ringColor;
  final Color goldColor;
  final bool active;
  final bool connecting;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outerR = math.min(size.width, size.height) * 0.49;
    final innerR = outerR * 0.77;
    const petals = 12;

    final petalPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = active ? 1.45 : 1.1
      ..color = ringColor.withValues(alpha: active ? 0.56 : 0.30);

    final fillPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = goldColor.withValues(alpha: active ? 0.13 : 0.055);

    for (var i = 0; i < petals; i++) {
      final a = (i * 2 * math.pi) / petals;
      final tip = Offset(
        center.dx + outerR * math.cos(a),
        center.dy + outerR * math.sin(a),
      );
      final left = Offset(
        center.dx + innerR * math.cos(a - 0.19),
        center.dy + innerR * math.sin(a - 0.19),
      );
      final right = Offset(
        center.dx + innerR * math.cos(a + 0.19),
        center.dy + innerR * math.sin(a + 0.19),
      );
      final path = Path()
        ..moveTo(left.dx, left.dy)
        ..quadraticBezierTo(tip.dx, tip.dy, right.dx, right.dy);
      canvas.drawPath(path, fillPaint);
      canvas.drawPath(path, petalPaint);

      // Tiny bronze pearl dot between petals (authentic Persepolis rosette)
      final midA = a + math.pi / petals;
      canvas.drawCircle(
        Offset(
          center.dx + outerR * 0.87 * math.cos(midA),
          center.dy + outerR * 0.87 * math.sin(midA),
        ),
        active ? 1.7 : 1.25,
        Paint()..color = goldColor.withValues(alpha: active ? 0.62 : 0.32),
      );
    }

    // Carved double bronze concentric rosette rim
    canvas.drawCircle(
      center,
      outerR * 0.92,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..color = goldColor.withValues(alpha: connecting ? 0.50 : 0.28),
    );
    canvas.drawCircle(
      center,
      outerR * 0.82,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.75
        ..color = ringColor.withValues(alpha: active ? 0.36 : 0.18),
    );
  }

  @override
  bool shouldRepaint(covariant LotusRosettePainter old) =>
      old.ringColor != ringColor ||
      old.goldColor != goldColor ||
      old.active != active ||
      old.connecting != connecting;
}

/// Winged Shahnameh / Simurgh emblem rendered cleanly in vector filigree.
class SimurghCrestPainter extends CustomPainter {
  SimurghCrestPainter({required this.goldColor, required this.lapisColor});

  final Color goldColor;
  final Color lapisColor;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final cx = w / 2;
    final cy = h * 0.56;

    final wingPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.55
      ..strokeCap = StrokeCap.round
      ..color = goldColor;

    // Sweeping twin Simurgh wing feathers (3 tiers each side)
    for (final side in [-1.0, 1.0]) {
      for (var tier = 0; tier < 3; tier++) {
        final dy = tier * (h * 0.14);
        final reach = w * (0.47 - tier * 0.09);
        final path = Path()
          ..moveTo(cx + side * (w * 0.08), cy + dy * 0.4)
          ..quadraticBezierTo(
            cx + side * (reach * 0.6),
            cy - h * 0.28 + dy,
            cx + side * reach,
            cy - h * 0.10 + dy,
          );
        canvas.drawPath(path, wingPaint);
      }
    }

    // Central Faravahar / Lapis sun disc
    canvas.drawCircle(
      Offset(cx, cy),
      math.min(w, h) * 0.17,
      Paint()..color = lapisColor.withValues(alpha: 0.85),
    );
    canvas.drawCircle(
      Offset(cx, cy),
      math.min(w, h) * 0.17,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = goldColor,
    );
  }

  @override
  bool shouldRepaint(covariant SimurghCrestPainter old) =>
      old.goldColor != goldColor || old.lapisColor != lapisColor;
}

/// Subtle Sassanid / Achaemenid geometric rosette & diamond frieze divider.
class TileworkFriezePainter extends CustomPainter {
  TileworkFriezePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.95
      ..color = color.withValues(alpha: 0.36);

    const step = 18.0;
    final midY = size.height / 2;
    canvas.drawLine(Offset(0, midY), Offset(size.width, midY), p);

    for (var x = step / 2; x < size.width; x += step) {
      final diamond = Path()
        ..moveTo(x, midY - 3.5)
        ..lineTo(x + 4, midY)
        ..lineTo(x, midY + 3.5)
        ..lineTo(x - 4, midY)
        ..close();
      canvas.drawPath(diamond, p);
    }
  }

  @override
  bool shouldRepaint(covariant TileworkFriezePainter old) => old.color != color;
}

/// Ancient Persepolis stone tablet card (in Achaemenid mode) with fluted column
/// grooves and bronze corner notches, or sleek IceDragon glass/slate card (in
/// Original mode).
class PersepolisColumnCard extends StatelessWidget {
  const PersepolisColumnCard({
    super.key,
    required this.child,
    this.isStaged = false,
    this.isConnected = false,
    this.accentColor,
    this.onTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    this.margin,
  });

  final Widget child;
  final bool isStaged;
  final bool isConnected;
  final Color? accentColor;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    final c = PersianColors.of(context);
    final activeColor = accentColor ?? c.emeraldActive;
    final borderColor = isConnected
        ? activeColor
        : isStaged
        ? c.goldAccent
        : c.stoneBorder.withValues(alpha: c.isAchaemenid ? 0.78 : 0.90);
    final baseSurface = c.isAchaemenid && c.isDark
        ? c.stoneSurface.withValues(alpha: 0.90)
        : c.stoneSurface;
    final bgColor = isConnected
        ? Color.alphaBlend(
            activeColor.withValues(alpha: c.isDark ? 0.14 : 0.09),
            baseSurface,
          )
        : isStaged
        ? Color.alphaBlend(
            c.goldAccent.withValues(alpha: c.isDark ? 0.13 : 0.08),
            baseSurface,
          )
        : baseSurface;

    final radius = c.isAchaemenid ? 12.0 : 18.0;

    Widget content = c.isAchaemenid
        ? CustomPaint(
            painter: _FlutedColumnsPainter(
              fluteColor: borderColor.withValues(
                alpha: (isStaged || isConnected) ? 0.52 : 0.24,
              ),
              capitalColor: borderColor,
            ),
            child: Padding(padding: padding, child: child),
          )
        : Padding(padding: padding, child: child);

    if (onTap != null) {
      content = Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(radius),
          onTap: onTap,
          child: content,
        ),
      );
    }

    return Container(
      margin: margin,
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: borderColor,
          width: (isConnected || isStaged) ? 1.5 : 1.0,
        ),
        boxShadow: [
          if (isConnected || isStaged)
            BoxShadow(
              color: borderColor.withValues(alpha: c.isDark ? 0.16 : 0.12),
              blurRadius: 12,
              offset: const Offset(0, 3),
            ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius - 1),
        child: content,
      ),
    );
  }
}

class _FlutedColumnsPainter extends CustomPainter {
  _FlutedColumnsPainter({required this.fluteColor, required this.capitalColor});

  final Color fluteColor;
  final Color capitalColor;

  @override
  void paint(Canvas canvas, Size size) {
    final flute = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9
      ..color = fluteColor;

    // Twin Persepolis fluted grooves on left and right edges
    for (final x in [5.0, 8.0, size.width - 8.0, size.width - 5.0]) {
      canvas.drawLine(Offset(x, 8), Offset(x, size.height - 8), flute);
    }
    // Achaemenid stepped bronze corner brackets
    final cap = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..color = capitalColor.withValues(alpha: 0.45);
    canvas.drawLine(const Offset(3, 8), const Offset(11, 8), cap);
    canvas.drawLine(
      Offset(size.width - 11, 8),
      Offset(size.width - 3, 8),
      cap,
    );
    canvas.drawLine(
      Offset(3, size.height - 8),
      Offset(11, size.height - 8),
      cap,
    );
    canvas.drawLine(
      Offset(size.width - 11, size.height - 8),
      Offset(size.width - 3, size.height - 8),
      cap,
    );
  }

  @override
  bool shouldRepaint(covariant _FlutedColumnsPainter old) =>
      old.fluteColor != fluteColor || old.capitalColor != capitalColor;
}

/// Clear status badge distinguishing Staged vs Active/Connected items.
class StageStateBadge extends StatelessWidget {
  const StageStateBadge({
    super.key,
    required this.isConnected,
    required this.isStaged,
    this.connectedLabel = 'ACTIVE',
    this.stagedLabel = 'STAGED',
  });

  final bool isConnected;
  final bool isStaged;
  final String connectedLabel;
  final String stagedLabel;

  @override
  Widget build(BuildContext context) {
    if (!isConnected && !isStaged) return const SizedBox.shrink();
    final c = PersianColors.of(context);
    final color = isConnected ? c.emeraldActive : c.goldAccent;
    final chipBg = Color.alphaBlend(
      color.withValues(alpha: c.isDark ? 0.20 : 0.15),
      c.stoneSurface,
    );
    final fg = PersianColors.ensureReadable(color, chipBg);
    final label = isConnected ? connectedLabel : stagedLabel;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: chipBg,
        borderRadius: BorderRadius.circular(c.isAchaemenid ? 5 : 999),
        border: Border.all(color: fg.withValues(alpha: 0.55), width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isConnected ? Icons.bolt_rounded : Icons.bookmark_added_outlined,
            size: 12,
            color: fg,
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

/// Bottom mode navigation bar:
/// - In Achaemenid mode: three matte eye-comfort unrolled ancient scrolls with
///   mythical guardians (Shir-e Dal for VPN, Arash's Bow for DNS, Simurgh for Proxy)
///   and exact Charcoal (#1F1D1A), Deep Lapis (#122B6B), and Deep Crimson (#7B1113) inks.
/// - In Original IceDragon mode: sleek modern segmented pill bar.
class ParchmentScrollNav extends StatelessWidget {
  const ParchmentScrollNav({
    super.key,
    required this.selected,
    required this.onSelect,
    this.activeTab,
    this.vpnLabel = 'VPN',
    this.dnsLabel = 'DNS',
    this.proxyLabel = 'Proxy',
    this.compact = false,
  });

  final PersianScrollTab selected;
  final ValueChanged<PersianScrollTab> onSelect;
  final PersianScrollTab? activeTab;
  final String vpnLabel;
  final String dnsLabel;
  final String proxyLabel;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = PersianColors.of(context);
    if (!c.isAchaemenid) {
      return _OriginalModeNav(
        selected: selected,
        onSelect: onSelect,
        activeTab: activeTab,
        vpnLabel: vpnLabel,
        dnsLabel: dnsLabel,
        proxyLabel: proxyLabel,
        compact: compact,
      );
    }
    final tabs = [
      (
        const Key('scroll_tab_vpn'),
        PersianScrollTab.vpn,
        vpnLabel,
        AchaemenidSymbol.faravahar,
        PersianColors.vpnScrollInk,
      ),
      (
        const Key('scroll_tab_dns'),
        PersianScrollTab.dns,
        dnsLabel,
        AchaemenidSymbol.jamshidCup,
        PersianColors.dnsScrollInk,
      ),
      (
        const Key('scroll_tab_proxy'),
        PersianScrollTab.proxy,
        proxyLabel,
        AchaemenidSymbol.royalMessenger,
        PersianColors.proxyScrollInk,
      ),
    ];
    final selectedIndex = switch (selected) {
      PersianScrollTab.vpn => 0,
      PersianScrollTab.dns => 1,
      PersianScrollTab.proxy => 2,
    };
    final scrollHeight = compact ? 50.0 : 54.0;
    final tailInset = compact ? 15.0 : 19.0;

    return AppTourAnchor(
      target: AppTourTarget.scrollNav,
      child: Container(
        key: const Key('persian_scroll_nav'),
        decoration: BoxDecoration(
          color: c.stoneSurface.withValues(alpha: 0.97),
          border: Border(
            top: BorderSide(color: c.stoneBorder.withValues(alpha: 0.85), width: 1),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: c.isDark ? 0.30 : 0.08),
              blurRadius: 14,
              offset: const Offset(0, -3),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 6,
              width: double.infinity,
              child: CustomPaint(
                painter: PersepolisMerlonFriezePainter(
                  color: c.goldAccent.withValues(alpha: 0.32),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 8 : 14,
                vertical: compact ? 6 : 8,
              ),
              child: SafeArea(
                top: false,
                child: SizedBox(
                  height: scrollHeight,
                  child: CustomPaint(
                    painter: _ConnectedSwallowtailScrollPainter(
                      parchmentLight: c.parchmentLight,
                      parchmentDark: c.parchmentDark,
                      goldColor: c.goldAccent,
                      bronzeColor: c.bronzeAccent,
                      selectedIndex: selectedIndex,
                      tailInset: tailInset,
                      isRtl: Directionality.of(context) == TextDirection.rtl,
                    ),
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: tailInset + 4),
                      child: Row(
                        children: [
                          for (var i = 0; i < tabs.length; i++) ...[
                            if (i > 0)
                              Container(
                                width: 1.2,
                                height: scrollHeight * 0.56,
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      c.goldAccent.withValues(alpha: 0.0),
                                      c.goldAccent.withValues(alpha: 0.72),
                                      c.goldAccent.withValues(alpha: 0.0),
                                    ],
                                  ),
                                ),
                              ),
                            Expanded(
                              child: _ConnectedScrollSegment(
                                key: tabs[i].$1,
                                label: tabs[i].$3,
                                symbol: tabs[i].$4,
                                inkColor: tabs[i].$5,
                                selected: selected == tabs[i].$2,
                                connected: activeTab == tabs[i].$2,
                                compact: compact,
                                onTap: () => onSelect(tabs[i].$2),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OriginalModeNav extends StatelessWidget {
  const _OriginalModeNav({
    required this.selected,
    required this.onSelect,
    required this.activeTab,
    required this.vpnLabel,
    required this.dnsLabel,
    required this.proxyLabel,
    required this.compact,
  });

  final PersianScrollTab selected;
  final ValueChanged<PersianScrollTab> onSelect;
  final PersianScrollTab? activeTab;
  final String vpnLabel;
  final String dnsLabel;
  final String proxyLabel;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = PersianColors.of(context);
    Widget item(
      Key key,
      PersianScrollTab tab,
      String label,
      IconData icon,
    ) {
      final isSelected = selected == tab;
      final isActive = activeTab == tab;
      return Expanded(
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(14),
          onTap: () => onSelect(tab),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: EdgeInsets.symmetric(
              vertical: compact ? 10 : 12,
              horizontal: 8,
            ),
            decoration: BoxDecoration(
              color: isSelected
                  ? c.goldAccent.withValues(alpha: c.isDark ? 0.22 : 0.14)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isSelected
                    ? c.goldAccent.withValues(alpha: 0.72)
                    : c.stoneBorder.withValues(alpha: 0.65),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: compact ? 16 : 18,
                  color: isSelected ? c.goldAccent : c.textMuted,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isSelected ? c.textPrimary : c.textMuted,
                      fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                      fontSize: compact ? 12.5 : 13.5,
                    ),
                  ),
                ),
                if (isActive) ...[
                  const SizedBox(width: 5),
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: c.emeraldActive,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return AppTourAnchor(
      target: AppTourTarget.scrollNav,
      child: Container(
        key: const Key('persian_scroll_nav'),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 10 : 16,
          vertical: compact ? 8 : 10,
        ),
        decoration: BoxDecoration(
          color: c.stoneSurface,
          border: Border(top: BorderSide(color: c.stoneBorder)),
        ),
        child: SafeArea(
          top: false,
          child: Row(
            children: [
              item(const Key('scroll_tab_vpn'), PersianScrollTab.vpn, vpnLabel, Icons.shield_outlined),
              const SizedBox(width: 8),
              item(const Key('scroll_tab_dns'), PersianScrollTab.dns, dnsLabel, Icons.dns_outlined),
              const SizedBox(width: 8),
              item(const Key('scroll_tab_proxy'), PersianScrollTab.proxy, proxyLabel, Icons.swap_horiz_rounded),
            ],
          ),
        ),
      ),
    );
  }
}

class _ConnectedScrollSegment extends StatelessWidget {
  const _ConnectedScrollSegment({
    super.key,
    required this.label,
    required this.symbol,
    required this.inkColor,
    required this.selected,
    required this.connected,
    required this.compact,
    required this.onTap,
  });

  final String label;
  final AchaemenidSymbol symbol;
  final Color inkColor;
  final bool selected;
  final bool connected;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = PersianColors.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Tooltip(
        message: label,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(8),
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (selected)
                  Positioned(
                    bottom: 4,
                    left: 10,
                    right: 10,
                    child: Container(
                      height: 2.8,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(2),
                        color: inkColor.withValues(alpha: 0.78),
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: compact ? 22 : 24,
                        height: compact ? 22 : 24,
                        padding: const EdgeInsets.all(2.2),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: c.parchmentLight,
                          border: Border.all(
                            color: c.goldAccent.withValues(
                              alpha: selected ? 0.92 : 0.55,
                            ),
                            width: 1.0,
                          ),
                        ),
                        child: AchaemenidSymbolIcon(
                          symbol: symbol,
                          size: compact ? 16 : 18,
                          color: inkColor.withValues(alpha: selected ? 1.0 : 0.85),
                          accentColor: c.bronzeAccent,
                          strokeWidth: 1.35,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: inkColor,
                            fontSize: compact ? 12.5 : 13.8,
                            fontWeight:
                                selected ? FontWeight.w900 : FontWeight.w700,
                            letterSpacing: 0.35,
                          ),
                        ),
                      ),
                      if (connected) ...[
                        const SizedBox(width: 5),
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: c.emeraldActive,
                            border: Border.all(
                              color: c.parchmentLight,
                              width: 1,
                            ),
                          ),
                        ),
                      ],
                    ],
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

/// Paints ONE unified elongated horizontal royal parchment scroll whose outer
/// left & right ends terminate in symmetrical V-notched triangular swallowtails.
class _ConnectedSwallowtailScrollPainter extends CustomPainter {
  _ConnectedSwallowtailScrollPainter({
    required this.parchmentLight,
    required this.parchmentDark,
    required this.goldColor,
    required this.bronzeColor,
    required this.selectedIndex,
    required this.tailInset,
    required this.isRtl,
  });

  final Color parchmentLight;
  final Color parchmentDark;
  final Color goldColor;
  final Color bronzeColor;
  final int selectedIndex;
  final double tailInset;
  final bool isRtl;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final tipDepth = math.min(tailInset, w * 0.09);

    // Outer continuous heraldic banner path with swallowtail triangular cuts on both ends.
    final path = Path()
      ..moveTo(0, 3)
      ..lineTo(w, 3)
      ..lineTo(w - tipDepth, h * 0.5)
      ..lineTo(w, h - 3)
      ..lineTo(0, h - 3)
      ..lineTo(tipDepth, h * 0.5)
      ..close();

    // Soft stone relief drop shadow under scroll
    canvas.drawPath(
      path.shift(const Offset(0, 2.2)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.28)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.5),
    );

    // Subtle shadowed rear swallowtail ribbon tips for 3D royal scroll depth
    final rearTailPaint = Paint()
      ..color = Color.lerp(parchmentDark, bronzeColor, 0.38)!;
    canvas.drawPath(
      Path()
        ..moveTo(0, 3)
        ..lineTo(tipDepth * 0.55, 7)
        ..lineTo(tipDepth, h * 0.5)
        ..lineTo(tipDepth * 0.55, h - 7)
        ..lineTo(0, h - 3)
        ..lineTo(tipDepth, h * 0.5)
        ..close(),
      rearTailPaint,
    );
    canvas.drawPath(
      Path()
        ..moveTo(w, 3)
        ..lineTo(w - tipDepth * 0.55, 7)
        ..lineTo(w - tipDepth, h * 0.5)
        ..lineTo(w - tipDepth * 0.55, h - 7)
        ..lineTo(w, h - 3)
        ..lineTo(w - tipDepth, h * 0.5)
        ..close(),
      rearTailPaint,
    );

    // Main elongated parchment fill
    final rect = Offset.zero & size;
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            parchmentLight,
            Color.lerp(parchmentLight, parchmentDark, 0.42)!,
            parchmentDark,
          ],
        ).createShader(rect),
    );

    // Subtle golden glow wash behind the active segment
    final innerLeft = tipDepth + 4;
    final innerRight = w - tipDepth - 4;
    final segW = (innerRight - innerLeft) / 3;
    final visualIdx = isRtl ? (2 - selectedIndex) : selectedIndex;
    final segRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(innerLeft + segW * visualIdx + 3, 6, segW - 6, h - 12),
      const Radius.circular(6),
    );
    canvas.drawRRect(
      segRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            goldColor.withValues(alpha: 0.24),
            goldColor.withValues(alpha: 0.10),
          ],
        ).createShader(segRect.outerRect),
    );

    // Gold/bronze double engraved scroll outline
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.45
        ..color = goldColor.withValues(alpha: 0.88),
    );

    final innerInset = tipDepth * 0.52;
    final innerPath = Path()
      ..moveTo(innerInset + 3, 6.5)
      ..lineTo(w - innerInset - 3, 6.5)
      ..lineTo(w - tipDepth - 3.5, h * 0.5)
      ..lineTo(w - innerInset - 3, h - 6.5)
      ..lineTo(innerInset + 3, h - 6.5)
      ..lineTo(tipDepth + 3.5, h * 0.5)
      ..close();
    canvas.drawPath(
      innerPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.85
        ..color = bronzeColor.withValues(alpha: 0.58),
    );
  }

  @override
  bool shouldRepaint(covariant _ConnectedSwallowtailScrollPainter old) =>
      old.selectedIndex != selectedIndex ||
      old.parchmentLight != parchmentLight ||
      old.parchmentDark != parchmentDark ||
      old.goldColor != goldColor ||
      old.bronzeColor != bronzeColor ||
      old.tailInset != tailInset ||
      old.isRtl != isRtl;
}
