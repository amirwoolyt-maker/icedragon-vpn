import 'package:flutter/material.dart';

/// Theme 1 (Signature): Cyber Slate Cockpit — deep charcoal obsidian surface,
/// crisp sapphire-blue primary (#3B82F6), frost-teal accent (#2DD4BF), emerald connected.
abstract final class DarkGlassPalette {
  static const bgTop = Color(0xFF070A10);
  static const bgMid = Color(0xFF0C121E);
  static const bgBottom = Color(0xFF05070C);

  static const purple = Color(0xFF3B82F6); // Cobalt Sapphire Primary
  static const cyan = Color(0xFF2DD4BF);   // Frost Teal Accent
  static const mint = Color(0xFF10B981);
  static const amber = Color(0xFFF59E0B);
  static const coral = Color(0xFFF43F5E);

  static const text = Color(0xFFF8FAFC);
  static const muted = Color(0xFF94A3B8);

  static const glassFill = Color(0x14FFFFFF);
  static const glassFillElevated = Color(0x1EFFFFFF);
  static const glassBorder = Color(0x2294A3B8);
  static const glassBorderBright = Color(0x4060A5FA);

  static const cardSurface = Color(0xFF101726);
  static const cardBorder = Color(0xFF1E293B);
}

/// Theme 2 (Classic Dark): Pure Carbon AMOLED Dark — zero blue tint, ultra-clean
/// obsidian contrast with emerald-mint & cool steel accents.
abstract final class ClassicDarkPalette {
  static const bgTop = Color(0xFF090B0E);
  static const bgMid = Color(0xFF0E1117);
  static const bgBottom = Color(0xFF000000);
  static const primary = Color(0xFF60A5FA);
  static const secondary = Color(0xFF34D399);
  static const cardSurface = Color(0xFF11141B);
  static const cardBorder = Color(0xFF232733);
  static const muted = Color(0xFF94A3B8);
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
    seedColor: const Color(0xFF2563EB),
    brightness: Brightness.light,
  ).copyWith(
    primary: const Color(0xFF2563EB),
    secondary: const Color(0xFF0D9488),
    tertiary: const Color(0xFF059669),
    surface: const Color(0xFFF4F7FB),
    surfaceContainer: Colors.white,
    surfaceContainerHigh: const Color(0xFFEDF2F8),
    surfaceContainerHighest: const Color(0xFFE2E8F0),
    outlineVariant: const Color(0xFFDCE4F0),
  );
  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    colorScheme: scheme,
    fontFamily: fontFamily,
    scaffoldBackgroundColor: const Color(0xFFF4F7FB),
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
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: Color(0xFFE2E8F0)),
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
        borderSide: const BorderSide(color: Color(0xFFDCE4F0)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: Color(0xFFDCE4F0)),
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
          borderRadius: BorderRadius.circular(22),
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
