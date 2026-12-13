import 'package:flutter/material.dart';

/// Theme 1 (Signature Redesign): IceDragon Aurora — deep abyssal glass with
/// electric ice-cyan & luminous mint/violet accents.
abstract final class DarkGlassPalette {
  static const bgTop = Color(0xFF06101E);
  static const bgMid = Color(0xFF0A172B);
  static const bgBottom = Color(0xFF040812);

  static const purple = Color(0xFF00D8FF); // Ice-cyan signature primary
  static const cyan = Color(0xFF38F2C0);   // Aurora emerald-cyan secondary
  static const mint = Color(0xFF00E5A3);
  static const amber = Color(0xFFFFB547);
  static const coral = Color(0xFFFF5C7A);

  static const text = Colors.white;
  static const muted = Color(0xFF9CB4D4);

  static const glassFill = Color(0x16E8F9FF);
  static const glassFillElevated = Color(0x22E8F9FF);
  static const glassBorder = Color(0x2A7CEFFF);
  static const glassBorderBright = Color(0x4D7CEFFF);

  static const cardSurface = Color(0xFF0D1A2E);
  static const cardBorder = Color(0xFF1D3554);
}

/// Theme 2 (Classic Dark): calm high-contrast charcoal slate without neon glare.
abstract final class ClassicDarkPalette {
  static const bgTop = Color(0xFF11161E);
  static const bgMid = Color(0xFF141A24);
  static const bgBottom = Color(0xFF0B0E14);
  static const primary = Color(0xFF6B8AFF);
  static const secondary = Color(0xFF47C1BF);
  static const cardSurface = Color(0xFF161D28);
  static const cardBorder = Color(0xFF283242);
  static const muted = Color(0xFF98A4B8);
}

/// Builds Theme 1 (IceDragon Aurora), Theme 2 (Classic Dark), or Theme 3 (Crisp Light)
/// preserving the resolved language font family cleanly.
ThemeData buildDarkGlassTheme(String? fontFamily) =>
    buildAuroraTheme(fontFamily);

ThemeData buildAuroraTheme(String? fontFamily) {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: DarkGlassPalette.purple,
        brightness: Brightness.dark,
      ).copyWith(
        primary: DarkGlassPalette.purple,
        secondary: DarkGlassPalette.cyan,
        tertiary: const Color(0xFF8C7AFF),
        surface: DarkGlassPalette.bgBottom,
        surfaceContainer: DarkGlassPalette.cardSurface,
        surfaceContainerHigh: const Color(0xFF12233C),
        surfaceContainerHighest: const Color(0xFF1A3152),
        onSurface: Colors.white,
        onSurfaceVariant: DarkGlassPalette.muted,
        outline: const Color(0xFF27456B),
        outlineVariant: DarkGlassPalette.cardBorder,
        secondaryContainer: DarkGlassPalette.purple.withValues(alpha: 0.20),
        onSecondaryContainer: Colors.white,
        primaryContainer: DarkGlassPalette.purple.withValues(alpha: 0.22),
        onPrimaryContainer: const Color(0xFFE0FBFF),
        onPrimary: const Color(0xFF031924),
      );
  return _decorateTheme(
    ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      fontFamily: fontFamily,
      scaffoldBackgroundColor: DarkGlassPalette.bgBottom,
    ),
    appBarBg: DarkGlassPalette.bgTop,
    cardBg: DarkGlassPalette.cardSurface,
    cardBorder: DarkGlassPalette.cardBorder,
    navBg: const Color(0xF0050C1A),
    focusBorder: DarkGlassPalette.purple,
    indicatorColor: DarkGlassPalette.purple.withValues(alpha: 0.24),
    muted: DarkGlassPalette.muted,
  );
}

ThemeData buildClassicDarkTheme(String? fontFamily) {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: ClassicDarkPalette.primary,
        brightness: Brightness.dark,
      ).copyWith(
        primary: ClassicDarkPalette.primary,
        secondary: ClassicDarkPalette.secondary,
        tertiary: DarkGlassPalette.mint,
        surface: ClassicDarkPalette.bgBottom,
        surfaceContainer: ClassicDarkPalette.cardSurface,
        surfaceContainerHigh: const Color(0xFF1D2634),
        surfaceContainerHighest: const Color(0xFF242F40),
        onSurface: const Color(0xFFF1F5F9),
        onSurfaceVariant: ClassicDarkPalette.muted,
        outline: const Color(0xFF334155),
        outlineVariant: ClassicDarkPalette.cardBorder,
        secondaryContainer: ClassicDarkPalette.primary.withValues(alpha: 0.22),
        onSecondaryContainer: Colors.white,
        primaryContainer: ClassicDarkPalette.primary.withValues(alpha: 0.24),
        onPrimaryContainer: const Color(0xFFE6ECFF),
      );
  return _decorateTheme(
    ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      fontFamily: fontFamily,
      scaffoldBackgroundColor: ClassicDarkPalette.bgBottom,
    ),
    appBarBg: ClassicDarkPalette.bgTop,
    cardBg: ClassicDarkPalette.cardSurface,
    cardBorder: ClassicDarkPalette.cardBorder,
    navBg: const Color(0xF00F131B),
    focusBorder: ClassicDarkPalette.primary,
    indicatorColor: ClassicDarkPalette.primary.withValues(alpha: 0.24),
    muted: ClassicDarkPalette.muted,
  );
}

ThemeData buildCrispLightTheme(String? fontFamily) {
  final scheme = ColorScheme.fromSeed(
    seedColor: const Color(0xFF4338CA),
    brightness: Brightness.light,
  ).copyWith(
    primary: const Color(0xFF4338CA),
    secondary: const Color(0xFF0891B2),
    tertiary: const Color(0xFF059669),
    surface: const Color(0xFFF3F6FC),
    surfaceContainer: Colors.white,
    surfaceContainerHigh: const Color(0xFFF0F4FA),
    surfaceContainerHighest: const Color(0xFFE5ECF8),
    outlineVariant: const Color(0xFFD5DFF0),
  );
  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    colorScheme: scheme,
    fontFamily: fontFamily,
    scaffoldBackgroundColor: const Color(0xFFF3F6FC),
  );
  return base.copyWith(
    appBarTheme: AppBarTheme(
      backgroundColor: const Color(0xFFF3F6FC),
      surfaceTintColor: Colors.transparent,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: base.textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w700,
        color: scheme.onSurface,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: Color(0xFFD5DFF0)),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: const Color(0xF5FFFFFF),
      surfaceTintColor: Colors.transparent,
      indicatorColor: scheme.primary.withValues(alpha: 0.14),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFD5DFF0)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFD5DFF0)),
      ),
    ),
  );
}

ThemeData _decorateTheme(
  ThemeData base, {
  required Color appBarBg,
  required Color cardBg,
  required Color cardBorder,
  required Color navBg,
  required Color focusBorder,
  required Color indicatorColor,
  required Color muted,
}) =>
    base.copyWith(
      appBarTheme: AppBarTheme(
        backgroundColor: appBarBg,
        surfaceTintColor: Colors.transparent,
        foregroundColor: Colors.white,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: base.textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: cardBg,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: cardBorder),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: Color(0x1FFFFFFF),
        thickness: 1,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: navBg,
        surfaceTintColor: Colors.transparent,
        indicatorColor: indicatorColor,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(color: selected ? Colors.white : muted);
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return base.textTheme.labelMedium?.copyWith(
            color: selected ? Colors.white : muted,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          );
        }),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: cardBg,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: cardBg,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: cardBorder),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.05),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: cardBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: cardBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: focusBorder, width: 1.5),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: cardBg,
        contentTextStyle: base.textTheme.bodyMedium?.copyWith(
          color: Colors.white,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: cardBorder),
        ),
      ),
    );

/// Translucent glassmorphic card with hairline border and subtle depth.
class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(14),
    this.radius = 22,
    this.borderColor,
    this.fillColor,
    this.dark = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? borderColor;
  final Color? fillColor;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final bg =
        fillColor ??
        (dark ? DarkGlassPalette.glassFill : const Color(0xD9FFFFFF));
    final border =
        borderColor ??
        (dark ? DarkGlassPalette.glassBorder : const Color(0x16202A66));
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: dark && fillColor == null
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0x19FFFFFF), Color(0x0BFFFFFF)],
              )
            : null,
        boxShadow: dark
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.28),
                  blurRadius: 20,
                  offset: const Offset(0, 8),
                ),
              ]
            : [
                BoxShadow(
                  color: const Color(0xFF2A3375).withValues(alpha: 0.08),
                  blurRadius: 22,
                  offset: const Offset(0, 8),
                ),
              ],
      ),
      child: Material(
        color: dark && fillColor == null ? Colors.transparent : bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(color: border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}
