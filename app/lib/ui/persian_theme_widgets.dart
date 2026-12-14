import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'achaemenid_symbols.dart';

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

  /// Eye-comfort Achaemenid Night Basalt (low-glare smoked volcanic stone,
  /// muted antique brushed gold, weathered bronze, soft Badakhshan lapis,
  /// Persian malachite, and matte aged parchment that never hurts the eyes).
  static const obsidian = PersianColors(
    stoneCanvas: Color(0xFF161412),
    stoneSurface: Color(0xFF1F1C19),
    stoneElevated: Color(0xFF28231F),
    stoneBorder: Color(0xFF473D31),
    goldAccent: Color(0xFFC4A462),
    bronzeAccent: Color(0xFF9B7E52),
    lapisAccent: Color(0xFF4C73AD),
    crimsonAccent: Color(0xFFB55852),
    emeraldActive: Color(0xFF4D9A7A),
    parchmentLight: Color(0xFFCFC2AB),
    parchmentDark: Color(0xFFB5A58B),
    textPrimary: Color(0xFFE6DEC8),
    textMuted: Color(0xFFA39886),
    isDark: true,
    isAchaemenid: true,
  );

  /// Eye-comfort Achaemenid Warm Travertine Limestone (matte sunlit Persepolis
  /// stone — desaturated and gentle on the eyes with zero bright yellow glare).
  static const sunlit = PersianColors(
    stoneCanvas: Color(0xFFDDD3C0),
    stoneSurface: Color(0xFFE6DEC9),
    stoneElevated: Color(0xFFD2C5AE),
    stoneBorder: Color(0xFFAC9B81),
    goldAccent: Color(0xFF866424),
    bronzeAccent: Color(0xFF6E5028),
    lapisAccent: Color(0xFF234782),
    crimsonAccent: Color(0xFF872B29),
    emeraldActive: Color(0xFF256F52),
    parchmentLight: Color(0xFFE5DBC6),
    parchmentDark: Color(0xFFCEBF9F),
    textPrimary: Color(0xFF24201B),
    textMuted: Color(0xFF5A5042),
    isDark: false,
    isAchaemenid: true,
  );

  /// Original IceDragon VPN classic Cyber-Slate dark palette.
  static const originalDark = PersianColors(
    stoneCanvas: Color(0xFF070A10),
    stoneSurface: Color(0xFF101726),
    stoneElevated: Color(0xFF162238),
    stoneBorder: Color(0xFF1E293B),
    goldAccent: Color(0xFF3B82F6),
    bronzeAccent: Color(0xFF60A5FA),
    lapisAccent: Color(0xFF2DD4BF),
    crimsonAccent: Color(0xFFF43F5E),
    emeraldActive: Color(0xFF10B981),
    parchmentLight: Color(0xFF172236),
    parchmentDark: Color(0xFF0F172A),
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
    final bgColor = isConnected
        ? Color.alphaBlend(
            activeColor.withValues(alpha: c.isDark ? 0.11 : 0.08),
            c.stoneSurface,
          )
        : isStaged
        ? Color.alphaBlend(
            c.goldAccent.withValues(alpha: c.isDark ? 0.10 : 0.07),
            c.stoneSurface,
          )
        : c.stoneSurface;

    final radius = c.isAchaemenid ? 10.0 : 18.0;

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
    final label = isConnected ? connectedLabel : stagedLabel;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: c.isDark ? 0.20 : 0.15),
        borderRadius: BorderRadius.circular(c.isAchaemenid ? 5 : 999),
        border: Border.all(color: color.withValues(alpha: 0.68), width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isConnected ? Icons.bolt_rounded : Icons.bookmark_added_outlined,
            size: 12,
            color: color,
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
              color: color,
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
    return Container(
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
              vertical: compact ? 5 : 7,
            ),
            child: SafeArea(
              top: false,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Expanded(
                    child: _AncientScrollItem(
                      key: const Key('scroll_tab_vpn'),
                      tab: PersianScrollTab.vpn,
                      label: vpnLabel,
                      symbol: AchaemenidSymbol.shirdal,
                      inkColor: PersianColors.vpnScrollInk,
                      selected: selected == PersianScrollTab.vpn,
                      connected: activeTab == PersianScrollTab.vpn,
                      compact: compact,
                      onTap: () => onSelect(PersianScrollTab.vpn),
                    ),
                  ),
                  SizedBox(width: compact ? 8 : 12),
                  Expanded(
                    child: _AncientScrollItem(
                      key: const Key('scroll_tab_dns'),
                      tab: PersianScrollTab.dns,
                      label: dnsLabel,
                      symbol: AchaemenidSymbol.arash,
                      inkColor: PersianColors.dnsScrollInk,
                      selected: selected == PersianScrollTab.dns,
                      connected: activeTab == PersianScrollTab.dns,
                      compact: compact,
                      onTap: () => onSelect(PersianScrollTab.dns),
                    ),
                  ),
                  SizedBox(width: compact ? 8 : 12),
                  Expanded(
                    child: _AncientScrollItem(
                      key: const Key('scroll_tab_proxy'),
                      tab: PersianScrollTab.proxy,
                      label: proxyLabel,
                      symbol: AchaemenidSymbol.simurgh,
                      inkColor: PersianColors.proxyScrollInk,
                      selected: selected == PersianScrollTab.proxy,
                      connected: activeTab == PersianScrollTab.proxy,
                      compact: compact,
                      onTap: () => onSelect(PersianScrollTab.proxy),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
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

    return Container(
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
    );
  }
}

class _AncientScrollItem extends StatelessWidget {
  const _AncientScrollItem({
    super.key,
    required this.tab,
    required this.label,
    required this.symbol,
    required this.inkColor,
    required this.selected,
    required this.connected,
    required this.compact,
    required this.onTap,
  });

  final PersianScrollTab tab;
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
    final height = compact ? 50.0 : 54.0;

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Tooltip(
        message: label,
        child: GestureDetector(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            height: height,
            transform: Matrix4.translationValues(0, selected ? -2.0 : 0.0, 0),
            child: CustomPaint(
              painter: _ParchmentScrollPainter(
                parchmentLight: c.parchmentLight,
                parchmentDark: c.parchmentDark,
                goldColor: c.goldAccent,
                bronzeColor: c.bronzeAccent,
                inkColor: inkColor,
                selected: selected,
              ),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 13),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      AchaemenidSymbolIcon(
                        symbol: symbol,
                        size: compact ? 17 : 19,
                        color: inkColor.withValues(alpha: selected ? 1.0 : 0.85),
                        accentColor: c.bronzeAccent,
                        strokeWidth: 1.35,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: inkColor,
                            fontSize: compact ? 12.5 : 13.5,
                            fontWeight: selected
                                ? FontWeight.w800
                                : FontWeight.w700,
                            letterSpacing: 0.4,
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
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ParchmentScrollPainter extends CustomPainter {
  _ParchmentScrollPainter({
    required this.parchmentLight,
    required this.parchmentDark,
    required this.goldColor,
    required this.bronzeColor,
    required this.inkColor,
    required this.selected,
  });

  final Color parchmentLight;
  final Color parchmentDark;
  final Color goldColor;
  final Color bronzeColor;
  final Color inkColor;
  final bool selected;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    const rollerW = 8.0;

    // Unrolled horizontal matte parchment sheet (eye-comfort weathered vellum)
    final sheetRect = Rect.fromLTWH(rollerW * 0.75, 4, w - rollerW * 1.5, h - 8);
    final sheetRRect = RRect.fromRectAndRadius(
      sheetRect,
      const Radius.circular(3),
    );

    canvas.drawRRect(
      sheetRRect.shift(Offset(0, selected ? 2.2 : 1.0)),
      Paint()
        ..color = Colors.black.withValues(alpha: selected ? 0.28 : 0.14)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );

    final sheetPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          selected ? parchmentLight : Color.lerp(parchmentLight, parchmentDark, 0.35)!,
          selected ? Color.lerp(parchmentLight, parchmentDark, 0.38)! : parchmentDark,
          selected ? parchmentDark : Color.lerp(parchmentDark, bronzeColor, 0.24)!,
        ],
      ).createShader(sheetRect);
    canvas.drawRRect(sheetRRect, sheetPaint);

    // Inked royal Achaemenid frame inside the unrolled scroll
    final innerFrame = sheetRect.deflate(3.5);
    canvas.drawRRect(
      RRect.fromRectAndRadius(innerFrame, const Radius.circular(2)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = selected ? 1.45 : 0.85
        ..color = (selected ? goldColor : inkColor).withValues(
          alpha: selected ? 0.88 : 0.30,
        ),
    );

    // Rolled parchment cylinders + aged bronze finials on left & right ends
    for (final leftSide in [true, false]) {
      final rx = leftSide ? 2.0 : w - rollerW - 2.0;
      final rollRect = Rect.fromLTWH(rx, 2, rollerW, h - 4);
      final rollRRect = RRect.fromRectAndRadius(
        rollRect,
        const Radius.circular(4),
      );
      canvas.drawRRect(
        rollRRect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              bronzeColor,
              parchmentDark,
              Color.lerp(bronzeColor, Colors.black, 0.28)!,
            ],
          ).createShader(rollRect),
      );
      canvas.drawRRect(
        rollRRect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = selected ? 1.15 : 0.75
          ..color = (selected ? goldColor : bronzeColor).withValues(alpha: 0.82),
      );
      for (final capY in [1.0, h - 5.5]) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(rx + 1.2, capY, rollerW - 2.4, 4.5),
            const Radius.circular(2),
          ),
          Paint()..color = goldColor,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ParchmentScrollPainter old) =>
      old.selected != selected ||
      old.parchmentLight != parchmentLight ||
      old.parchmentDark != parchmentDark ||
      old.inkColor != inkColor ||
      old.goldColor != goldColor;
}
