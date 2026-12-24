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

  /// Jamshid's celestial divining goblet (جام جمشید — DNS و مسیر).
  jamshidCup,

  /// Achaemenid winged messenger falcon with sealed scroll (چاپار / پروکسی تلگرام).
  royalMessenger,

  /// Darius the Great's stepped crown inlaid with turquoise (تاج داریوش / اشتراک ویژه).
  royalCrown,

  /// Triple-arch ancient stone bridge emblem (پل و پروکسی بالادست).
  khajuBridge,

  /// Golden Persian directional astrolabe compass (اسطرلاب / مسیریابی).
  compassAstrolabe,

  /// Persepolis carved subterranean tunnel arch (تونل قنات / حالت سراسری TUN).
  qanatTunnel,

  /// Gate of All Nations guarded portal (دروازه ملل / افزونه مرورگر).
  persepolisGate,

  /// Bronze lotus cogwheel gear (چرخ‌دنده هخامنشی / ابزار پیشرفته).
  goldenGearRosette,

  /// Imperial unrolled scroll with hanging royal seal (طومار راهنمای قابلیت‌ها).
  scrollParchment,

  /// Sacred Persepolis fire altar chalice (آتش‌دان مهر / آموزش برنامه).
  mithraTorch,

  /// Cyrus Cylinder cuneiform decree cylinder (منشور کورش / مدیریت حساب‌ها).
  cyrusCylinder,

  /// Winged Homa bird cradling turquoise healing orb (مرغ هما / عیب‌یاب هوشمند).
  homaWing,

  /// Rostam's bull-headed golden mace with wind ribbons (گرز رستم / ویندسکرایب).
  rostamMace,
}

/// Maps each [AchaemenidSymbol] to its sculpted embossed gold transparent PNG asset.
String achaemenidSymbolAssetPath(AchaemenidSymbol symbol) => switch (symbol) {
  AchaemenidSymbol.shirdal => 'assets/persian/symbols/shirdal.png',
  AchaemenidSymbol.simurgh => 'assets/persian/symbols/simurgh.png',
  AchaemenidSymbol.arash => 'assets/persian/symbols/arash.png',
  AchaemenidSymbol.zahhak => 'assets/persian/symbols/zahhak.png',
  AchaemenidSymbol.derafsh => 'assets/persian/symbols/derafsh.png',
  AchaemenidSymbol.faravahar => 'assets/persian/symbols/faravahar.png',
  AchaemenidSymbol.lotusRosette => 'assets/persian/symbols/lotusRosette.png',
  AchaemenidSymbol.column => 'assets/persian/symbols/column.png',
  AchaemenidSymbol.cuneiform => 'assets/persian/symbols/cuneiform.png',
  AchaemenidSymbol.immortalShield =>
    'assets/persian/symbols/immortalShield.png',
  AchaemenidSymbol.jamshidCup => 'assets/persian/symbols/jamshidCup.png',
  AchaemenidSymbol.royalMessenger =>
    'assets/persian/symbols/royalMessenger.png',
  AchaemenidSymbol.royalCrown => 'assets/persian/symbols/royalCrown.png',
  AchaemenidSymbol.khajuBridge => 'assets/persian/symbols/khajuBridge.png',
  AchaemenidSymbol.compassAstrolabe =>
    'assets/persian/symbols/compassAstrolabe.png',
  AchaemenidSymbol.qanatTunnel => 'assets/persian/symbols/qanatTunnel.png',
  AchaemenidSymbol.persepolisGate =>
    'assets/persian/symbols/persepolisGate.png',
  AchaemenidSymbol.goldenGearRosette =>
    'assets/persian/symbols/goldenGearRosette.png',
  AchaemenidSymbol.scrollParchment =>
    'assets/persian/symbols/scrollParchment.png',
  AchaemenidSymbol.mithraTorch => 'assets/persian/symbols/mithraTorch.png',
  AchaemenidSymbol.cyrusCylinder => 'assets/persian/symbols/cyrusCylinder.png',
  AchaemenidSymbol.homaWing => 'assets/persian/symbols/homaWing.png',
  AchaemenidSymbol.rostamMace => 'assets/persian/symbols/rostamMace.png',
};

/// Renders any [AchaemenidSymbol] using sculpted Persepolis antique-gold
/// transparent relief artwork with automatic vector fallback if assets aren't bundled.
class AchaemenidSymbolIcon extends StatelessWidget {
  const AchaemenidSymbolIcon({
    super.key,
    required this.symbol,
    this.size = 22,
    this.color,
    this.accentColor,
    this.strokeWidth,
    this.tintColor,
  });

  final AchaemenidSymbol symbol;
  final double size;
  final Color? color;
  final Color? accentColor;
  final double? strokeWidth;
  final Color? tintColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = color ?? scheme.primary;
    final accent = accentColor ?? scheme.secondary;
    return SizedBox(
      width: size,
      height: size,
      child: Image.asset(
        achaemenidSymbolAssetPath(symbol),
        width: size,
        height: size,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        color: tintColor,
        colorBlendMode: tintColor != null ? BlendMode.modulate : null,
        errorBuilder: (_, _, _) => CustomPaint(
          painter: AchaemenidSymbolPainter(
            symbol: symbol,
            color: fg,
            accentColor: accent,
            strokeWidth: strokeWidth ?? math.max(1.2, size * 0.068),
          ),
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
      case AchaemenidSymbol.rostamMace:
        _paintImmortalShield(canvas, size, stroke, fillSoft, accentFill);
      case AchaemenidSymbol.jamshidCup:
      case AchaemenidSymbol.mithraTorch:
      case AchaemenidSymbol.goldenGearRosette:
        _paintLotusRosette(canvas, size, stroke, fillSoft, accentFill);
      case AchaemenidSymbol.royalMessenger:
      case AchaemenidSymbol.homaWing:
        _paintSimurgh(canvas, size, stroke, fillSoft, accentFill);
      case AchaemenidSymbol.royalCrown:
      case AchaemenidSymbol.scrollParchment:
        _paintDerafsh(canvas, size, stroke, fillSoft, accentFill);
      case AchaemenidSymbol.khajuBridge:
      case AchaemenidSymbol.qanatTunnel:
      case AchaemenidSymbol.persepolisGate:
        _paintColumn(canvas, size, stroke, fillSoft);
      case AchaemenidSymbol.compassAstrolabe:
        _paintArash(canvas, size, stroke, fillSoft, accentFill);
      case AchaemenidSymbol.cyrusCylinder:
        _paintCuneiform(canvas, size, stroke, color);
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

  /// Mythical Simurgh / Huma (سیمرغ / هما): royal Persian bird of fortune &
  /// freedom with arched crest plumes, multi-layered pinions, and triple tail.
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

    // Symmetrical 3-tiered soaring Simurgh/Huma wings
    for (final side in [-1.0, 1.0]) {
      final wingOuter = Path()
        ..moveTo(cx + side * w * 0.08, h * 0.46)
        ..cubicTo(
          cx + side * w * 0.22,
          h * 0.16,
          cx + side * w * 0.48,
          h * 0.12,
          cx + side * w * 0.47,
          h * 0.30,
        )
        ..quadraticBezierTo(
          cx + side * w * 0.38,
          h * 0.44,
          cx + side * w * 0.11,
          h * 0.53,
        )
        ..close();
      canvas.drawPath(wingOuter, fillSoft);
      canvas.drawPath(wingOuter, stroke);

      // Second & third carved Persepolis feather tiers
      for (var tier = 1; tier <= 2; tier++) {
        final fPath = Path()
          ..moveTo(cx + side * w * 0.10, h * (0.48 + tier * 0.04))
          ..quadraticBezierTo(
            cx + side * w * (0.30 - tier * 0.03),
            h * (0.34 + tier * 0.08),
            cx + side * w * (0.43 - tier * 0.06),
            h * (0.38 + tier * 0.09),
          );
        canvas.drawPath(fPath, stroke..strokeWidth = strokeWidth * 0.82);
      }
      stroke.strokeWidth = strokeWidth;
    }

    // Graceful arched Huma neck, falcon beak & 3-plume royal crown
    final head = Path()
      ..moveTo(cx, h * 0.54)
      ..quadraticBezierTo(cx - w * 0.02, h * 0.32, cx + w * 0.04, h * 0.20)
      ..quadraticBezierTo(cx + w * 0.11, h * 0.20, cx + w * 0.12, h * 0.25)
      ..quadraticBezierTo(cx + w * 0.06, h * 0.26, cx + w * 0.04, h * 0.31);
    canvas.drawPath(head, stroke);
    for (var i = 0; i < 3; i++) {
      canvas.drawLine(
        Offset(cx + w * 0.02, h * 0.20),
        Offset(cx - w * (0.04 + i * 0.045), h * (0.10 + i * 0.03)),
        stroke..strokeWidth = strokeWidth * 0.78,
      );
    }
    stroke.strokeWidth = strokeWidth;

    // Solar medallion on chest
    canvas.drawCircle(Offset(cx, h * 0.50), w * 0.085, accentFill);
    canvas.drawCircle(Offset(cx, h * 0.50), w * 0.085, stroke);

    // Three flowing Shahnameh royal tail ribbons
    for (final dx in [-0.16, 0.0, 0.16]) {
      final tail = Path()
        ..moveTo(cx + dx * w * 0.25, h * 0.58)
        ..cubicTo(
          cx + dx * w * 0.55,
          h * 0.72,
          cx + dx * w * 1.05,
          h * 0.80,
          cx + dx * w * 0.85,
          h * 0.91,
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

  /// Authentic Persepolis Winged Solar Disk / Faravahar (فروهر تخت جمشید):
  /// 3-tiered carved stone feather rows, central solar ring of sovereignty,
  /// 5-pleated tail fan, and twin curled Farr scrolls.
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
    final ringR = w * 0.135;

    // 3-tiered architectural Persepolis wings with individual feather notches
    for (final side in [-1.0, 1.0]) {
      final wingOutline = Path()
        ..moveTo(cx + side * ringR, cy - h * 0.07)
        ..lineTo(cx + side * w * 0.47, cy - h * 0.09)
        ..quadraticBezierTo(
          cx + side * w * 0.48,
          cy + h * 0.03,
          cx + side * w * 0.41,
          cy + h * 0.08,
        )
        ..quadraticBezierTo(
          cx + side * w * 0.36,
          cy + h * 0.15,
          cx + side * ringR * 0.9,
          cy + h * 0.12,
        )
        ..close();
      canvas.drawPath(wingOutline, fillSoft);
      canvas.drawPath(wingOutline, stroke);

      // Horizontal Persepolis relief feather tiers
      for (var tier = 1; tier <= 2; tier++) {
        final y = cy - h * 0.07 + tier * h * 0.065;
        final reach = w * (0.45 - tier * 0.045);
        canvas.drawLine(
          Offset(cx + side * ringR, y),
          Offset(cx + side * reach, y),
          stroke..strokeWidth = strokeWidth * 0.78,
        );
      }
      // Vertical feather segment cuts
      for (var seg = 1; seg <= 3; seg++) {
        final fx = cx + side * (ringR + seg * w * 0.078);
        canvas.drawLine(
          Offset(fx, cy - h * 0.075),
          Offset(fx, cy + h * (0.11 - seg * 0.012)),
          stroke..strokeWidth = strokeWidth * 0.65,
        );
      }
      stroke.strokeWidth = strokeWidth;

      // Twin descending curled Farr ribbons
      final ribbon = Path()
        ..moveTo(cx + side * w * 0.08, cy + ringR * 0.85)
        ..cubicTo(
          cx + side * w * 0.18,
          h * 0.68,
          cx + side * w * 0.34,
          h * 0.72,
          cx + side * w * 0.34,
          h * 0.80,
        )
        ..arcToPoint(
          Offset(cx + side * w * 0.27, h * 0.79),
          radius: Radius.circular(w * 0.04),
          clockwise: side > 0,
        );
      canvas.drawPath(ribbon, stroke);
    }

    // Pleated Persepolis tail fan below central ring
    final tail = Path()
      ..moveTo(cx - w * 0.075, cy + ringR * 0.85)
      ..lineTo(cx - w * 0.145, h * 0.83)
      ..quadraticBezierTo(cx, h * 0.87, cx + w * 0.145, h * 0.83)
      ..lineTo(cx + w * 0.075, cy + ringR * 0.85)
      ..close();
    canvas.drawPath(tail, fillSoft);
    canvas.drawPath(tail, stroke);
    canvas.drawLine(
      Offset(cx, cy + ringR),
      Offset(cx, h * 0.85),
      stroke..strokeWidth = strokeWidth * 0.7,
    );
    stroke.strokeWidth = strokeWidth;

    // Central Solar Ring of Sovereignty + triple Achaemenid crown finial above
    canvas.drawCircle(Offset(cx, cy), ringR, accentFill);
    canvas.drawCircle(Offset(cx, cy), ringR, stroke);
    canvas.drawCircle(
      Offset(cx, cy),
      ringR * 0.56,
      stroke..strokeWidth = strokeWidth * 0.75,
    );
    stroke.strokeWidth = strokeWidth;

    final crown = Path()
      ..moveTo(cx - w * 0.08, cy - ringR * 0.95)
      ..lineTo(cx - w * 0.10, h * 0.17)
      ..lineTo(cx - w * 0.04, h * 0.21)
      ..lineTo(cx, h * 0.13)
      ..lineTo(cx + w * 0.04, h * 0.21)
      ..lineTo(cx + w * 0.10, h * 0.17)
      ..lineTo(cx + w * 0.08, cy - ringR * 0.95);
    canvas.drawPath(crown, fillSoft);
    canvas.drawPath(crown, stroke);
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

  /// Shahnameh Rostam's Shield (سپر رستم و گارد جاویدان): circular Persian Separ
  /// shield with central lotus boss, 4 cardinal rosette studs, and royal spear.
  void _paintImmortalShield(
    Canvas canvas,
    Size s,
    Paint stroke,
    Paint fillSoft,
    Paint accentFill,
  ) {
    final w = s.width;
    final h = s.height;
    final center = Offset(w * 0.5, h * 0.5);
    final outerR = math.min(w, h) * 0.36;

    // Crossed Achaemenid spears behind Rostam's Separ shield
    for (final dir in [-1.0, 1.0]) {
      canvas.drawLine(
        Offset(center.dx - dir * w * 0.35, h * 0.85),
        Offset(center.dx + dir * w * 0.35, h * 0.15),
        stroke..strokeWidth = strokeWidth * 0.82,
      );
    }
    stroke.strokeWidth = strokeWidth;

    // Outer engraved Persian Separ round shield + inner rim
    canvas.drawCircle(center, outerR, fillSoft);
    canvas.drawCircle(center, outerR, stroke);
    canvas.drawCircle(
      center,
      outerR * 0.78,
      stroke..strokeWidth = strokeWidth * 0.75,
    );
    stroke.strokeWidth = strokeWidth;

    // 4 Cardinal Persepolis rosette studs
    for (var i = 0; i < 4; i++) {
      final a = i * math.pi / 2;
      final pt = Offset(
        center.dx + outerR * 0.54 * math.cos(a),
        center.dy + outerR * 0.54 * math.sin(a),
      );
      canvas.drawCircle(pt, w * 0.032, accentFill);
      canvas.drawCircle(pt, w * 0.032, stroke..strokeWidth = strokeWidth * 0.7);
    }
    stroke.strokeWidth = strokeWidth;

    // Central golden shield boss
    canvas.drawCircle(center, outerR * 0.28, accentFill);
    canvas.drawCircle(center, outerR * 0.28, stroke);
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
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.drawPath(path, fill);
    canvas.drawPath(path, p);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant PersepolisMerlonFriezePainter old) =>
      old.color != color || old.inverted != inverted;
}

/// Calm, architectural Persepolis (Takht-e Jamshid) + live VPN Network backdrop:
/// - Deep Lapis Lazuli (`#0B1A2F`) midnight canvas (or sunlit Persepolis limestone in light mode)
/// - Dedicated Persepolis & Encrypted Network artwork (`persepolis_desktop.jpg` on wide screens,
///   `persepolis_mobile.jpg` on portrait mobile screens) cleanly visible under a balanced vignette
/// - Live animated glowing VPN data-tunnel arcs & drifting encrypted packets (pauses when animations disabled)
/// - Sub-8% (`4.5%`) Persepolis relief line-art & subtle corner guardian emblem.
class AchaemenidBackdrop extends StatefulWidget {
  const AchaemenidBackdrop({
    super.key,
    required this.child,
    this.watermark = AchaemenidSymbol.faravahar,
    this.secondaryWatermark = AchaemenidSymbol.lotusRosette,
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
  State<AchaemenidBackdrop> createState() => _AchaemenidBackdropState();
}

class _AchaemenidBackdropState extends State<AchaemenidBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _skyCtrl;

  @override
  void initState() {
    super.initState();
    _skyCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 16),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncSkyAnimation();
  }

  @override
  void didUpdateWidget(covariant AchaemenidBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncSkyAnimation();
  }

  void _syncSkyAnimation() {
    final disableAnims = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (!widget.enabled || disableAnims) {
      if (_skyCtrl.isAnimating) _skyCtrl.stop();
    } else if (!_skyCtrl.isAnimating) {
      _skyCtrl.repeat();
    }
  }

  @override
  void dispose() {
    _skyCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final top =
        widget.topColor ??
        (isDark ? const Color(0xFF0B1A2F) : theme.scaffoldBackgroundColor);
    final bottom =
        widget.bottomColor ??
        (isDark ? const Color(0xFF081426) : const Color(0xFFEAE0CC));
    final gold = widget.accentColor ?? theme.colorScheme.primary;
    final turquoise = isDark ? const Color(0xFF2AA6A0) : const Color(0xFF1B8680);
    // Strictly under 8% opacity for architectural relief lines.
    final stoneLine = gold.withValues(alpha: isDark ? 0.045 : 0.055);

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [top, bottom],
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 600;
          final assetPath = isWide
              ? 'assets/persian/persepolis_desktop.jpg'
              : 'assets/persian/persepolis_mobile.jpg';

          return Stack(
            fit: StackFit.passthrough,
            children: [
              // 1. Dedicated Persepolis + Encrypted Mesh VPN Background
              Positioned.fill(
                child: IgnorePointer(
                  child: Opacity(
                    opacity: isDark ? 0.72 : 0.20,
                    child: Image.asset(
                      assetPath,
                      fit: BoxFit.cover,
                      alignment: Alignment.bottomCenter,
                      filterQuality: FilterQuality.medium,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
              // 2. Balanced Vignette Mask: reveals the encrypted VPN mesh & columns while
              // preserving crisp readability for central cards and typography.
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: isWide
                          ? LinearGradient(
                              begin: Alignment.centerLeft,
                              end: Alignment.centerRight,
                              stops: const [0.0, 0.22, 0.50, 0.78, 1.0],
                              colors: [
                                top.withValues(alpha: isDark ? 0.14 : 0.42),
                                top.withValues(alpha: isDark ? 0.48 : 0.80),
                                top.withValues(alpha: isDark ? 0.62 : 0.88),
                                top.withValues(alpha: isDark ? 0.48 : 0.80),
                                top.withValues(alpha: isDark ? 0.14 : 0.42),
                              ],
                            )
                          : LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              stops: const [0.0, 0.48, 0.78, 1.0],
                              colors: [
                                top.withValues(alpha: isDark ? 0.64 : 0.90),
                                top.withValues(alpha: isDark ? 0.56 : 0.84),
                                top.withValues(alpha: isDark ? 0.30 : 0.66),
                                bottom.withValues(alpha: isDark ? 0.16 : 0.54),
                              ],
                            ),
                    ),
                  ),
                ),
              ),
              // 3. Live Animated VPN Meridian & Encrypted Packet Streams
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _skyCtrl,
                    builder: (context, _) => CustomPaint(
                      painter: _VpnSkyStreamPainter(
                        progress: _skyCtrl.value,
                        turquoise: turquoise,
                        gold: gold,
                        isDark: isDark,
                      ),
                    ),
                  ),
                ),
              ),
              // 4. Faint (< 8% opacity) Persepolis architectural cornice & margin lines
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _PersepolisWallPainter(
                      stoneLine: stoneLine,
                      bronze: gold.withValues(alpha: isDark ? 0.12 : 0.15),
                      isDark: isDark,
                    ),
                  ),
                ),
              ),
              // 5. Restrained corner relief watermark (< 5% opacity, out of text path)
              Positioned(
                top: 38,
                right: -24,
                child: IgnorePointer(
                  child: Opacity(
                    opacity: isDark ? 0.045 : 0.05,
                    child: AchaemenidSymbolIcon(
                      symbol: widget.watermark,
                      size: 188,
                      color: gold,
                      accentColor: theme.colorScheme.secondary,
                      strokeWidth: 1.8,
                    ),
                  ),
                ),
              ),
              widget.child,
            ],
          );
        },
      ),
    );
  }
}

class _VpnSkyStreamPainter extends CustomPainter {
  _VpnSkyStreamPainter({
    required this.progress,
    required this.turquoise,
    required this.gold,
    required this.isDark,
  });

  final double progress;
  final Color turquoise;
  final Color gold;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final baseAlpha = isDark ? 0.22 : 0.14;

    final arc1 = Path()
      ..moveTo(-w * 0.05, h * 0.34)
      ..quadraticBezierTo(w * 0.48, h * 0.06, w * 1.05, h * 0.28);
    final arc2 = Path()
      ..moveTo(-w * 0.05, h * 0.56)
      ..quadraticBezierTo(w * 0.52, h * 0.24, w * 1.05, h * 0.52);

    canvas.drawPath(
      arc1,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = turquoise.withValues(alpha: baseAlpha * 0.65),
    );
    canvas.drawPath(
      arc2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.85
        ..color = gold.withValues(alpha: baseAlpha * 0.5),
    );

    // Subtle animated encrypted packet pulses traveling along the tunnel arcs
    void drawPacket(Path path, double tOffset, Color col, double radius) {
      for (final metric in path.computeMetrics()) {
        final t = (progress + tOffset) % 1.0;
        final tangent = metric.getTangentForOffset(metric.length * t);
        if (tangent == null) continue;
        final pos = tangent.position;
        canvas.drawCircle(
          pos,
          radius * 3.0,
          Paint()..color = col.withValues(alpha: baseAlpha * 0.38),
        );
        canvas.drawCircle(
          pos,
          radius,
          Paint()..color = col.withValues(alpha: math.min(0.85, baseAlpha * 2.4)),
        );
      }
    }

    drawPacket(arc1, 0.0, turquoise, 2.3);
    drawPacket(arc1, 0.52, gold, 1.8);
    drawPacket(arc2, 0.28, turquoise, 2.0);
  }

  @override
  bool shouldRepaint(covariant _VpnSkyStreamPainter old) =>
      old.progress != progress ||
      old.turquoise != turquoise ||
      old.gold != gold ||
      old.isDark != isDark;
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
    // Faint cuneiform-inspired margin rules only near outer borders (< 8% opacity),
    // leaving the center text zone completely untouched.
    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = stoneLine;

    final marginW = math.min(96.0, size.width * 0.14);
    for (var y = 64.0; y < size.height - 40; y += 84.0) {
      canvas.drawLine(Offset(12, y), Offset(marginW, y), linePaint);
      canvas.drawLine(
        Offset(size.width - marginW, y),
        Offset(size.width - 12, y),
        linePaint,
      );
    }

    // Restrained Persepolis stepped cornice hairline along top edge
    final merlonPainter = PersepolisMerlonFriezePainter(
      color: bronze,
      inverted: true,
    );
    canvas.save();
    merlonPainter.paint(canvas, Size(size.width, 9));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _PersepolisWallPainter old) =>
      old.stoneLine != stoneLine || old.bronze != bronze || old.isDark != isDark;
}
