import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Curated iconography of 2,500-year-old Achaemenid Persia & Shahnameh legends.
enum AchaemenidSymbol {
  /// Persepolis Lion-Eagle Griffin (شیر دال) — royal palace guardian.
  shirdal,

  /// Mythical Persian Phoenix / Simurgh (سیمرغ / ققنوس) — rebirth & guidance.
  simurgh,

  /// Arash the Archer (آرش کمانگیر) — composite bow & swift arrow over Damavand.
  arash,

  /// Bound twin serpents of Zahhak (ضحاک در بند) — breaking censorship & DPI.
  zahhak,

  /// Derafsh Kaviani (درفش کاویانی) — sacred jeweled star standard of Iran.
  derafsh,

  /// Winged Achaemenid Solar Disk / Faravahar (فروهر).
  faravahar,

  /// 12-petal Persepolis Apadana Lotus Rosette (گل نیلوفر تخت جمشید).
  lotusRosette,

  /// Fluted Persepolis Column with double-volute capital (ستون تخت جمشید).
  column,

  /// Old Persian Cuneiform tablet lines (خط میخی منشور کوروش).
  cuneiform,

  /// Immortal Guard scalloped shield & spear (سپر گارد جاویدان).
  immortalShield,
}

/// Renders any [AchaemenidSymbol] as a crisp carved-bronze vector relief.
class AchaemenidSymbolIcon extends StatelessWidget {
  const AchaemenidSymbolIcon({
    super.key,
    required this.symbol,
    this.size = 22,
    this.color,
    this.accentColor,
    this.strokeWidth,
  });

  final AchaemenidSymbol symbol;
  final double size;
  final Color? color;
  final Color? accentColor;
  final double? strokeWidth;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = color ?? scheme.primary;
    final accent = accentColor ?? scheme.secondary;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: AchaemenidSymbolPainter(
          symbol: symbol,
          color: fg,
          accentColor: accent,
          strokeWidth: strokeWidth ?? math.max(1.2, size * 0.068),
        ),
      ),
    );
  }
}

/// Carved ancient bronze medallion housing an [AchaemenidSymbol] for Settings
/// buttons, cards, and section emblems.
class AchaemenidSymbolBadge extends StatelessWidget {
  const AchaemenidSymbolBadge({
    super.key,
    required this.symbol,
    this.size = 36,
    this.color,
    this.backgroundColor,
    this.borderColor,
  });

  final AchaemenidSymbol symbol;
  final double size;
  final Color? color;
  final Color? backgroundColor;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = color ?? scheme.primary;
    final bg = backgroundColor ?? fg.withValues(alpha: 0.12);
    final border = borderColor ?? fg.withValues(alpha: 0.45);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(size * 0.24),
        border: Border.all(color: border, width: 1.1),
      ),
      child: Center(
        child: AchaemenidSymbolIcon(
          symbol: symbol,
          size: size * 0.62,
          color: fg,
          accentColor: scheme.secondary,
        ),
      ),
    );
  }
}

class AchaemenidSymbolPainter extends CustomPainter {
  AchaemenidSymbolPainter({
    required this.symbol,
    required this.color,
    required this.accentColor,
    this.strokeWidth = 1.5,
  });

  final AchaemenidSymbol symbol;
  final Color color;
  final Color accentColor;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color;

    final fillSoft = Paint()
      ..style = PaintingStyle.fill
      ..color = color.withValues(alpha: 0.16);

    final accentFill = Paint()
      ..style = PaintingStyle.fill
      ..color = accentColor.withValues(alpha: 0.26);

    switch (symbol) {
      case AchaemenidSymbol.shirdal:
        _paintShirdal(canvas, size, stroke, fillSoft, accentFill);
      case AchaemenidSymbol.simurgh:
        _paintSimurgh(canvas, size, stroke, fillSoft, accentFill);
      case AchaemenidSymbol.arash:
        _paintArash(canvas, size, stroke, fillSoft, accentFill);
      case AchaemenidSymbol.zahhak:
        _paintZahhak(canvas, size, stroke, fillSoft, accentFill);
      case AchaemenidSymbol.derafsh:
        _paintDerafsh(canvas, size, stroke, fillSoft, accentFill);
      case AchaemenidSymbol.faravahar:
        _paintFaravahar(canvas, size, stroke, fillSoft, accentFill);
      case AchaemenidSymbol.lotusRosette:
        _paintLotusRosette(canvas, size, stroke, fillSoft, accentFill);
      case AchaemenidSymbol.column:
        _paintColumn(canvas, size, stroke, fillSoft);
      case AchaemenidSymbol.cuneiform:
        _paintCuneiform(canvas, size, stroke, color);
      case AchaemenidSymbol.immortalShield:
        _paintImmortalShield(canvas, size, stroke, fillSoft, accentFill);
    }
  }

  /// Persepolis Shir-e Dal (Lion-Eagle Griffin): hooked aquiline beak,
  /// upright Achaemenid crest, sweeping curled wing, lion chest & forepaw.
  void _paintShirdal(
    Canvas canvas,
    Size s,
    Paint stroke,
    Paint fillSoft,
    Paint accentFill,
  ) {
    final w = s.width;
    final h = s.height;

    // Sweeping Persepolis curled griffin wing (right-back)
    final wing = Path()
      ..moveTo(w * 0.44, h * 0.54)
      ..quadraticBezierTo(w * 0.72, h * 0.14, w * 0.90, h * 0.20)
      ..quadraticBezierTo(w * 0.86, h * 0.44, w * 0.68, h * 0.56)
      ..quadraticBezierTo(w * 0.78, h * 0.54, w * 0.84, h * 0.42)
      ..quadraticBezierTo(w * 0.68, h * 0.72, w * 0.42, h * 0.72)
      ..close();
    canvas.drawPath(wing, fillSoft);
    canvas.drawPath(wing, stroke);

    // Wing feather ribs
    canvas.drawLine(
      Offset(w * 0.56, h * 0.46),
      Offset(w * 0.82, h * 0.28),
      stroke..strokeWidth = strokeWidth * 0.75,
    );
    canvas.drawLine(
      Offset(w * 0.52, h * 0.58),
      Offset(w * 0.75, h * 0.46),
      stroke,
    );
    stroke.strokeWidth = strokeWidth;

    // Lion body & eagle head silhouette
    final body = Path()
      ..moveTo(w * 0.18, h * 0.82)
      ..lineTo(w * 0.24, h * 0.58)
      ..quadraticBezierTo(w * 0.14, h * 0.48, w * 0.20, h * 0.34)
      ..quadraticBezierTo(w * 0.12, h * 0.32, w * 0.10, h * 0.38) // hooked beak
      ..quadraticBezierTo(w * 0.14, h * 0.22, w * 0.28, h * 0.20)
      ..lineTo(w * 0.33, h * 0.12) // Persepolis griffin ear/horn crest
      ..lineTo(w * 0.38, h * 0.22)
      ..quadraticBezierTo(w * 0.48, h * 0.30, w * 0.46, h * 0.54)
      ..quadraticBezierTo(w * 0.46, h * 0.72, w * 0.36, h * 0.82)
      ..lineTo(w * 0.62, h * 0.82);
    canvas.drawPath(body, stroke);

    // Royal eye dot & mane curl
    canvas.drawCircle(Offset(w * 0.26, h * 0.29), w * 0.032, accentFill);
    canvas.drawCircle(Offset(w * 0.26, h * 0.29), w * 0.025, stroke);
    // Raised lion forepaw
    canvas.drawLine(
      Offset(w * 0.22, h * 0.66),
      Offset(w * 0.12, h * 0.62),
      stroke,
    );
  }

  /// Mythical Simurgh / Ghoghnoos (Persian Phoenix) with soaring triple wings
  /// and radiant three-plume tail.
  void _paintSimurgh(
    Canvas canvas,
    Size s,
    Paint stroke,
    Paint fillSoft,
    Paint accentFill,
  ) {
    final w = s.width;
    final h = s.height;
    final cx = w * 0.5;

    // Symmetrical 3-tiered soaring Phoenix/Simurgh wings
    for (final side in [-1.0, 1.0]) {
      final wingOuter = Path()
        ..moveTo(cx + side * w * 0.07, h * 0.48)
        ..cubicTo(
          cx + side * w * 0.24,
          h * 0.16,
          cx + side * w * 0.46,
          h * 0.14,
          cx + side * w * 0.45,
          h * 0.34,
        )
        ..quadraticBezierTo(
          cx + side * w * 0.34,
          h * 0.48,
          cx + side * w * 0.10,
          h * 0.56,
        );
      canvas.drawPath(wingOuter, fillSoft);
      canvas.drawPath(wingOuter, stroke);

      // Inner flame feather
      final midFeather = Path()
        ..moveTo(cx + side * w * 0.10, h * 0.52)
        ..quadraticBezierTo(
          cx + side * w * 0.30,
          h * 0.44,
          cx + side * w * 0.38,
          h * 0.54,
        );
      canvas.drawPath(midFeather, stroke);
    }

    // Crested head & neck
    final neck = Path()
      ..moveTo(cx, h * 0.58)
      ..quadraticBezierTo(cx, h * 0.34, cx + w * 0.03, h * 0.22)
      ..lineTo(cx + w * 0.09, h * 0.25); // beak
    canvas.drawPath(neck, stroke);
    // Crown plume
    canvas.drawLine(
      Offset(cx + w * 0.02, h * 0.21),
      Offset(cx - w * 0.06, h * 0.12),
      stroke,
    );

    // Central sun breast
    canvas.drawCircle(Offset(cx, h * 0.52), w * 0.08, accentFill);
    canvas.drawCircle(Offset(cx, h * 0.52), w * 0.08, stroke);

    // Three flowing tail plumes
    for (final dx in [-0.14, 0.0, 0.14]) {
      final tail = Path()
        ..moveTo(cx, h * 0.60)
        ..quadraticBezierTo(
          cx + dx * w * 0.6,
          h * 0.76,
          cx + dx * w,
          h * 0.88,
        );
      canvas.drawPath(tail, stroke);
    }
  }

  /// Arash the Archer (آرش کمانگیر): recurve composite bow drawn taut with
  /// soaring arrow aimed across Mount Damavand.
  void _paintArash(
    Canvas canvas,
    Size s,
    Paint stroke,
    Paint fillSoft,
    Paint accentFill,
  ) {
    final w = s.width;
    final h = s.height;

    // Stylized Mount Damavand ridge at bottom
    final mountain = Path()
      ..moveTo(w * 0.08, h * 0.88)
      ..lineTo(w * 0.32, h * 0.66)
      ..lineTo(w * 0.50, h * 0.74)
      ..lineTo(w * 0.74, h * 0.56)
      ..lineTo(w * 0.92, h * 0.88)
      ..close();
    canvas.drawPath(mountain, fillSoft);
    canvas.drawPath(mountain, stroke..strokeWidth = strokeWidth * 0.8);
    stroke.strokeWidth = strokeWidth;

    // Persian double-recurve composite bow
    final bow = Path()
      ..moveTo(w * 0.30, h * 0.18)
      ..cubicTo(w * 0.56, h * 0.16, w * 0.68, h * 0.36, w * 0.64, h * 0.62)
      ..quadraticBezierTo(w * 0.60, h * 0.74, w * 0.44, h * 0.78);
    canvas.drawPath(bow, stroke);

    // Drawn bowstring pulled back
    final string = Path()
      ..moveTo(w * 0.30, h * 0.18)
      ..lineTo(w * 0.22, h * 0.52)
      ..lineTo(w * 0.44, h * 0.78);
    canvas.drawPath(string, stroke..strokeWidth = strokeWidth * 0.75);
    stroke.strokeWidth = strokeWidth;

    // Luminous arrow notched and aimed diagonally skyward
    canvas.drawLine(
      Offset(w * 0.20, h * 0.54),
      Offset(w * 0.86, h * 0.16),
      stroke,
    );
    // Arrowhead
    final tip = Path()
      ..moveTo(w * 0.74, h * 0.15)
      ..lineTo(w * 0.88, h * 0.15)
      ..lineTo(w * 0.82, h * 0.27);
    canvas.drawPath(tip, accentFill);
    canvas.drawPath(tip, stroke);
    // Fletching feathers
    canvas.drawLine(
      Offset(w * 0.16, h * 0.50),
      Offset(w * 0.24, h * 0.52),
      stroke,
    );
    canvas.drawLine(
      Offset(w * 0.20, h * 0.60),
      Offset(w * 0.26, h * 0.51),
      stroke,
    );
  }

  /// Bound twin serpents of Zahhak (ضحاک در بند دماوند): twin coiled snakes
  /// shackled behind a royal iron chain/seal — anti-censorship & threat guard.
  void _paintZahhak(
    Canvas canvas,
    Size s,
    Paint stroke,
    Paint fillSoft,
    Paint accentFill,
  ) {
    final w = s.width;
    final h = s.height;
    final cx = w * 0.5;

    // Central ancient crown / dark seal base
    final base = Path()
      ..moveTo(cx - w * 0.22, h * 0.82)
      ..lineTo(cx - w * 0.16, h * 0.58)
      ..lineTo(cx + w * 0.16, h * 0.58)
      ..lineTo(cx + w * 0.22, h * 0.82)
      ..close();
    canvas.drawPath(base, fillSoft);
    canvas.drawPath(base, stroke);

    // Twin mirrored shoulder serpents
    for (final side in [-1.0, 1.0]) {
      final serpent = Path()
        ..moveTo(cx + side * w * 0.14, h * 0.60)
        ..cubicTo(
          cx + side * w * 0.42,
          h * 0.52,
          cx + side * w * 0.40,
          h * 0.22,
          cx + side * w * 0.20,
          h * 0.18,
        )
        ..quadraticBezierTo(
          cx + side * w * 0.12,
          h * 0.18,
          cx + side * w * 0.14,
          h * 0.26,
        );
      canvas.drawPath(serpent, stroke);
      // Serpent head diamond
      canvas.drawCircle(
        Offset(cx + side * w * 0.17, h * 0.22),
        w * 0.045,
        accentFill,
      );
    }

    // Fereydun's binding chain / seal across the center
    canvas.drawLine(
      Offset(w * 0.18, h * 0.44),
      Offset(w * 0.82, h * 0.44),
      stroke..strokeWidth = strokeWidth * 1.1,
    );
    canvas.drawCircle(Offset(cx, h * 0.44), w * 0.10, fillSoft);
    canvas.drawCircle(Offset(cx, h * 0.44), w * 0.10, stroke);
    stroke.strokeWidth = strokeWidth;
  }

  /// Derafsh Kaviani (درفش کاویانی): jeweled diamond banner with radiant
  /// four-pointed star and three royal tassels.
  void _paintDerafsh(
    Canvas canvas,
    Size s,
    Paint stroke,
    Paint fillSoft,
    Paint accentFill,
  ) {
    final w = s.width;
    final h = s.height;
    final cx = w * 0.5;
    final cy = h * 0.42;
    final r = math.min(w, h) * 0.34;

    // Outer jeweled diamond standard
    final diamond = Path()
      ..moveTo(cx, cy - r)
      ..lineTo(cx + r, cy)
      ..lineTo(cx, cy + r)
      ..lineTo(cx - r, cy)
      ..close();
    canvas.drawPath(diamond, fillSoft);
    canvas.drawPath(diamond, stroke);

    // Inner sacred 4-pointed star of Derafsh Kaviani
    final star = Path();
    for (var i = 0; i < 8; i++) {
      final angle = i * math.pi / 4;
      final rad = i.isEven ? r * 0.68 : r * 0.26;
      final pt = Offset(cx + rad * math.cos(angle), cy + rad * math.sin(angle));
      if (i == 0) {
        star.moveTo(pt.dx, pt.dy);
      } else {
        star.lineTo(pt.dx, pt.dy);
      }
    }
    star.close();
    canvas.drawPath(star, accentFill);
    canvas.drawPath(star, stroke..strokeWidth = strokeWidth * 0.85);
    stroke.strokeWidth = strokeWidth;

    // Three hanging royal tassels below the banner
    for (final dx in [-0.18, 0.0, 0.18]) {
      canvas.drawLine(
        Offset(cx + dx * w, cy + r * (dx == 0 ? 1.0 : 0.72)),
        Offset(cx + dx * w, h * 0.90),
        stroke,
      );
      canvas.drawCircle(Offset(cx + dx * w, h * 0.90), w * 0.032, accentFill);
    }
  }

  /// Achaemenid Winged Disk / Faravahar (فروهر).
  void _paintFaravahar(
    Canvas canvas,
    Size s,
    Paint stroke,
    Paint fillSoft,
    Paint accentFill,
  ) {
    final w = s.width;
    final h = s.height;
    final cx = w * 0.5;
    final cy = h * 0.44;

    // Three-tiered rectilinear Achaemenid wings
    for (final side in [-1.0, 1.0]) {
      for (var tier = 0; tier < 3; tier++) {
        final y = cy - h * 0.06 + tier * h * 0.095;
        final xEnd = cx + side * w * (0.45 - tier * 0.05);
        canvas.drawLine(Offset(cx + side * w * 0.12, y), Offset(xEnd, y), stroke);
      }
      // Curved outer wing tip
      canvas.drawLine(
        Offset(cx + side * w * 0.45, cy - h * 0.06),
        Offset(cx + side * w * 0.35, cy + h * 0.13),
        stroke,
      );
      // Lower flowing ribbon curls
      final ribbon = Path()
        ..moveTo(cx + side * w * 0.08, cy + h * 0.12)
        ..quadraticBezierTo(
          cx + side * w * 0.24,
          h * 0.72,
          cx + side * w * 0.34,
          h * 0.76,
        );
      canvas.drawPath(ribbon, stroke);
    }

    // Central eternity ring & rising crown
    canvas.drawCircle(Offset(cx, cy), w * 0.12, accentFill);
    canvas.drawCircle(Offset(cx, cy), w * 0.12, stroke);
    canvas.drawLine(
      Offset(cx, cy - w * 0.12),
      Offset(cx, h * 0.16),
      stroke,
    );
    // Tail fan
    final tail = Path()
      ..moveTo(cx - w * 0.08, cy + h * 0.12)
      ..lineTo(cx - w * 0.14, h * 0.84)
      ..lineTo(cx + w * 0.14, h * 0.84)
      ..lineTo(cx + w * 0.08, cy + h * 0.12);
    canvas.drawPath(tail, fillSoft);
    canvas.drawPath(tail, stroke);
  }

  /// 12-petal Persepolis Apadana Lotus Rosette.
  void _paintLotusRosette(
    Canvas canvas,
    Size s,
    Paint stroke,
    Paint fillSoft,
    Paint accentFill,
  ) {
    final center = Offset(s.width / 2, s.height / 2);
    final outerR = math.min(s.width, s.height) * 0.44;
    final innerR = outerR * 0.45;
    const petals = 12;

    for (var i = 0; i < petals; i++) {
      final a = (i * 2 * math.pi) / petals;
      final tip = Offset(
        center.dx + outerR * math.cos(a),
        center.dy + outerR * math.sin(a),
      );
      final left = Offset(
        center.dx + innerR * math.cos(a - 0.24),
        center.dy + innerR * math.sin(a - 0.24),
      );
      final right = Offset(
        center.dx + innerR * math.cos(a + 0.24),
        center.dy + innerR * math.sin(a + 0.24),
      );
      final p = Path()
        ..moveTo(left.dx, left.dy)
        ..quadraticBezierTo(tip.dx, tip.dy, right.dx, right.dy);
      canvas.drawPath(p, fillSoft);
      canvas.drawPath(p, stroke..strokeWidth = strokeWidth * 0.78);
    }
    stroke.strokeWidth = strokeWidth;
    canvas.drawCircle(center, outerR * 0.34, accentFill);
    canvas.drawCircle(center, outerR * 0.34, stroke);
  }

  /// Persepolis fluted column with double-volute capital and bell lotus base.
  void _paintColumn(Canvas canvas, Size s, Paint stroke, Paint fillSoft) {
    final w = s.width;
    final h = s.height;
    final cx = w * 0.5;

    // Double-bull / volute capital top
    final capital = Path()
      ..moveTo(w * 0.18, h * 0.24)
      ..quadraticBezierTo(w * 0.16, h * 0.12, w * 0.30, h * 0.14)
      ..lineTo(w * 0.70, h * 0.14)
      ..quadraticBezierTo(w * 0.84, h * 0.12, w * 0.82, h * 0.24)
      ..lineTo(w * 0.64, h * 0.30)
      ..lineTo(w * 0.36, h * 0.30)
      ..close();
    canvas.drawPath(capital, fillSoft);
    canvas.drawPath(capital, stroke);

    // Fluted column shaft
    final shaft = Rect.fromLTRB(w * 0.36, h * 0.30, w * 0.64, h * 0.76);
    canvas.drawRect(shaft, fillSoft);
    canvas.drawRect(shaft, stroke);
    canvas.drawLine(Offset(cx - w * 0.05, h * 0.32), Offset(cx - w * 0.05, h * 0.74), stroke..strokeWidth = strokeWidth * 0.65);
    canvas.drawLine(Offset(cx + w * 0.05, h * 0.32), Offset(cx + w * 0.05, h * 0.74), stroke);
    stroke.strokeWidth = strokeWidth;

    // Bell-shaped lotus pedestal base
    final base = Path()
      ..moveTo(w * 0.32, h * 0.76)
      ..lineTo(w * 0.68, h * 0.76)
      ..lineTo(w * 0.80, h * 0.88)
      ..lineTo(w * 0.20, h * 0.88)
      ..close();
    canvas.drawPath(base, fillSoft);
    canvas.drawPath(base, stroke);
  }

  /// Old Persian Cuneiform wedge strokes (Cyrus Cylinder inscription style).
  void _paintCuneiform(Canvas canvas, Size s, Paint stroke, Color fg) {
    final w = s.width;
    final h = s.height;
    final wedgeFill = Paint()
      ..style = PaintingStyle.fill
      ..color = fg;

    void drawWedge(double x, double y, double len, bool horizontal) {
      final path = Path();
      final head = math.max(1.8, w * 0.085);
      if (horizontal) {
        path
          ..moveTo(x, y - head * 0.6)
          ..lineTo(x + head * 0.9, y)
          ..lineTo(x, y + head * 0.6)
          ..close();
        canvas.drawPath(path, wedgeFill);
        canvas.drawLine(Offset(x + head * 0.6, y), Offset(x + len, y), stroke);
      } else {
        path
          ..moveTo(x - head * 0.6, y)
          ..lineTo(x + head * 0.6, y)
          ..lineTo(x, y + head * 0.9)
          ..close();
        canvas.drawPath(path, wedgeFill);
        canvas.drawLine(Offset(x, y + head * 0.6), Offset(x, y + len), stroke);
      }
    }

    // Clay tablet frame lines
    canvas.drawLine(Offset(w * 0.12, h * 0.18), Offset(w * 0.88, h * 0.18), stroke..strokeWidth = strokeWidth * 0.7);
    canvas.drawLine(Offset(w * 0.12, h * 0.84), Offset(w * 0.88, h * 0.84), stroke);
    stroke.strokeWidth = strokeWidth;

    // 3 rows of authentic Persian cuneiform strokes
    drawWedge(w * 0.18, h * 0.34, w * 0.28, true);
    drawWedge(w * 0.58, h * 0.28, h * 0.18, false);
    drawWedge(w * 0.74, h * 0.28, h * 0.18, false);

    drawWedge(w * 0.22, h * 0.52, h * 0.18, false);
    drawWedge(w * 0.36, h * 0.58, w * 0.26, true);
    drawWedge(w * 0.74, h * 0.52, h * 0.18, false);

    drawWedge(w * 0.18, h * 0.74, w * 0.22, true);
    drawWedge(w * 0.52, h * 0.74, w * 0.30, true);
  }

  /// Achaemenid Immortal Guard scalloped shield & spear.
  void _paintImmortalShield(
    Canvas canvas,
    Size s,
    Paint stroke,
    Paint fillSoft,
    Paint accentFill,
  ) {
    final w = s.width;
    final h = s.height;
    final cx = w * 0.5;

    // Diagonal royal spear behind shield
    canvas.drawLine(Offset(w * 0.16, h * 0.86), Offset(w * 0.84, h * 0.14), stroke);
    final spearHead = Path()
      ..moveTo(w * 0.76, h * 0.14)
      ..lineTo(w * 0.86, h * 0.12)
      ..lineTo(w * 0.84, h * 0.22)
      ..close();
    canvas.drawPath(spearHead, accentFill);
    canvas.drawPath(spearHead, stroke);

    // Figure-eight scalloped Achaemenid shield (Dipylon / Immortal style)
    final shield = Path()
      ..moveTo(cx, h * 0.18)
      ..quadraticBezierTo(w * 0.78, h * 0.20, w * 0.74, h * 0.42)
      ..quadraticBezierTo(w * 0.66, h * 0.50, w * 0.74, h * 0.58)
      ..quadraticBezierTo(w * 0.78, h * 0.80, cx, h * 0.84)
      ..quadraticBezierTo(w * 0.22, h * 0.80, w * 0.26, h * 0.58)
      ..quadraticBezierTo(w * 0.34, h * 0.50, w * 0.26, h * 0.42)
      ..quadraticBezierTo(w * 0.22, h * 0.20, cx, h * 0.18)
      ..close();
    canvas.drawPath(shield, fillSoft);
    canvas.drawPath(shield, stroke);

    // Central bronze shield boss
    canvas.drawCircle(Offset(cx, h * 0.51), w * 0.11, accentFill);
    canvas.drawCircle(Offset(cx, h * 0.51), w * 0.11, stroke);
  }

  @override
  bool shouldRepaint(covariant AchaemenidSymbolPainter old) =>
      old.symbol != symbol ||
      old.color != color ||
      old.accentColor != accentColor ||
      old.strokeWidth != strokeWidth;
}

/// Authentic Persepolis 3-stepped crenellated merlon frieze (کنگره پلکانی تخت جمشید).
class PersepolisMerlonFriezePainter extends CustomPainter {
  PersepolisMerlonFriezePainter({
    required this.color,
    this.inverted = false,
  });

  final Color color;
  final bool inverted;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = color;

    final fill = Paint()
      ..style = PaintingStyle.fill
      ..color = color.withValues(alpha: color.a * 0.28);

    const unit = 32.0;
    final h = size.height;
    final path = Path();
    double yOf(double frac) => inverted ? h * frac : h * (1.0 - frac);

    path.moveTo(0, yOf(0.08));
    for (double x = 0; x < size.width + unit; x += unit) {
      path
        ..lineTo(x + 4, yOf(0.08))
        ..lineTo(x + 4, yOf(0.38))
        ..lineTo(x + 8, yOf(0.38))
        ..lineTo(x + 8, yOf(0.68))
        ..lineTo(x + 12, yOf(0.68))
        ..lineTo(x + 12, yOf(0.95))
        ..lineTo(x + 20, yOf(0.95))
        ..lineTo(x + 20, yOf(0.68))
        ..lineTo(x + 24, yOf(0.68))
        ..lineTo(x + 24, yOf(0.38))
        ..lineTo(x + 28, yOf(0.38))
        ..lineTo(x + 28, yOf(0.08))
        ..lineTo(x + unit, yOf(0.08));
    }
    canvas.drawPath(path, fill);
    canvas.drawPath(path, p);
  }

  @override
  bool shouldRepaint(covariant PersepolisMerlonFriezePainter old) =>
      old.color != color || old.inverted != inverted;
}

/// Calm, eye-comfort 2,500-year-old Persepolis palace stone backdrop with:
/// - Warm muted basalt (dark) or matte travertine limestone (light) surface
/// - Subtle carved ashlar stone courses & side column fluting
/// - Stepped merlon cornice along the top edge
/// - Low-contrast carved stone watermark of a Persian mythological guardian
///   (Shir-e Dal, Simurgh, Arash, Derafsh Kaviani, Zahhak, or Faravahar).
class AchaemenidBackdrop extends StatelessWidget {
  const AchaemenidBackdrop({
    super.key,
    required this.child,
    this.watermark = AchaemenidSymbol.shirdal,
    this.secondaryWatermark = AchaemenidSymbol.simurgh,
    this.enabled = true,
    this.topColor,
    this.bottomColor,
    this.accentColor,
  });

  final Widget child;
  final AchaemenidSymbol watermark;
  final AchaemenidSymbol? secondaryWatermark;
  final bool enabled;
  final Color? topColor;
  final Color? bottomColor;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final top = topColor ?? theme.scaffoldBackgroundColor;
    final bottom = bottomColor ??
        (isDark ? const Color(0xFF13110F) : const Color(0xFFD5C9B4));
    final bronze = accentColor ?? theme.colorScheme.primary;
    final stoneLine = isDark
        ? const Color(0xFF3A3127).withValues(alpha: 0.24)
        : const Color(0xFF8C7B63).withValues(alpha: 0.18);

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [top, bottom],
        ),
      ),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          // Subtle carved Persepolis stone courses & merlon cornice
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _PersepolisWallPainter(
                  stoneLine: stoneLine,
                  bronze: bronze.withValues(alpha: isDark ? 0.14 : 0.18),
                  isDark: isDark,
                ),
              ),
            ),
          ),
          // Subtle monumental bas-relief watermark (top-right / far corner)
          Positioned(
            top: 44,
            right: -28,
            child: IgnorePointer(
              child: Opacity(
                opacity: isDark ? 0.055 : 0.065,
                child: AchaemenidSymbolIcon(
                  symbol: watermark,
                  size: 210,
                  color: bronze,
                  accentColor: theme.colorScheme.secondary,
                  strokeWidth: 2.2,
                ),
              ),
            ),
          ),
          if (secondaryWatermark != null)
            Positioned(
              bottom: 36,
              left: -24,
              child: IgnorePointer(
                child: Opacity(
                  opacity: isDark ? 0.045 : 0.055,
                  child: AchaemenidSymbolIcon(
                    symbol: secondaryWatermark!,
                    size: 180,
                    color: bronze,
                    accentColor: theme.colorScheme.secondary,
                    strokeWidth: 2.0,
                  ),
                ),
              ),
            ),
          child,
        ],
      ),
    );
  }
}

class _PersepolisWallPainter extends CustomPainter {
  _PersepolisWallPainter({
    required this.stoneLine,
    required this.bronze,
    required this.isDark,
  });

  final Color stoneLine;
  final Color bronze;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Subtle horizontal ashlar stone block seams (very low contrast for eye comfort)
    final coursePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.75
      ..color = stoneLine;

    const rowHeight = 68.0;
    for (var y = 36.0, row = 0; y < size.height; y += rowHeight, row++) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), coursePaint);
      final offset = (row.isOdd ? 72.0 : 28.0);
      for (var x = offset; x < size.width; x += 144.0) {
        canvas.drawLine(
          Offset(x, y),
          Offset(x, math.min(y + rowHeight, size.height)),
          coursePaint,
        );
      }
    }

    // 2. Stepped merlon cornice along the very top
    final merlonPainter = PersepolisMerlonFriezePainter(
      color: bronze,
      inverted: true,
    );
    canvas.save();
    merlonPainter.paint(canvas, Size(size.width, 12));
    canvas.restore();

    // 3. Soft warm Persepolis torchlight vignette (calm, zero neon glare)
    final vignette = Paint()
      ..shader = RadialGradient(
        center: const Alignment(0, -0.55),
        radius: 1.05,
        colors: [
          bronze.withValues(alpha: isDark ? 0.065 : 0.05),
          Colors.transparent,
        ],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, vignette);
  }

  @override
  bool shouldRepaint(covariant _PersepolisWallPainter old) =>
      old.stoneLine != stoneLine || old.bronze != bronze || old.isDark != isDark;
}
