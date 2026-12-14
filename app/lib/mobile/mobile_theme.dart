import 'package:flutter/material.dart';
import '../ui/persian_theme_widgets.dart';

/// Theme 1 (Obsidian Night Basalt): 2,500-year Persepolis carved stone dark palette
/// with burnished Achaemenid gold (#D4AF37), royal lapis (#2855A8), emerald connected.
abstract final class DarkGlassPalette {
  static const bgTop = Color(0xFF171310);
  static const bgMid = Color(0xFF14110E);
  static const bgBottom = Color(0xFF12100E);

  static const purple = Color(0xFFD4AF37); // Burnished Achaemenid Gold Primary
  static const cyan = Color(0xFF2855A8); // Royal Lapis Secondary
  static const mint = Color(0xFF3E9C73);
  static const amber = Color(0xFFD99B26);
  static const coral = Color(0xFFA82C2E);

  static const text = Color(0xFFF3E9D8);
  static const muted = Color(0xFFB7AA96);

  static const glassFill = Color(0x14F3E5C8);
  static const glassFillElevated = Color(0x1EF3E5C8);
  static const glassBorder = Color(0x30B08D57);
  static const glassBorderBright = Color(0x60D4AF37);

  static const cardSurface = Color(0xFF1C1815);
  static const cardBorder = Color(0xFF4A3D2B);
}

/// Theme 2 (Classic Basalt): Deeper charcoal basalt contrast with bronze accents.
abstract final class ClassicDarkPalette {
  static const bgTop = Color(0xFF14110F);
  static const bgMid = Color(0xFF110E0C);
  static const bgBottom = Color(0xFF0C0A09);
  static const primary = Color(0xFFD4AF37);
  static const secondary = Color(0xFF3E9C73);
  static const cardSurface = Color(0xFF1A1613);
  static const cardBorder = Color(0xFF3E3324);
  static const muted = Color(0xFFB7AA96);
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
        tertiary: PersianColors.obsidian.bronzeAccent,
        surface: PersianColors.obsidian.stoneCanvas,
        surfaceContainer: PersianColors.obsidian.stoneSurface,
        surfaceContainerHigh: PersianColors.obsidian.stoneElevated,
        surfaceContainerHighest: const Color(0xFF312922),
        onSurface: PersianColors.obsidian.textPrimary,
        onSurfaceVariant: DarkGlassPalette.muted,
        outline: PersianColors.obsidian.stoneBorder,
        outlineVariant: DarkGlassPalette.cardBorder,
        secondaryContainer: DarkGlassPalette.cyan.withValues(alpha: 0.24),
        onSecondaryContainer: PersianColors.obsidian.textPrimary,
        primaryContainer: DarkGlassPalette.purple.withValues(alpha: 0.22),
        onPrimaryContainer: PersianColors.obsidian.parchmentLight,
        onPrimary: const Color(0xFF1A140B),
      );
  return _decorateTheme(
    ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      fontFamily: fontFamily,
      scaffoldBackgroundColor: DarkGlassPalette.bgBottom,
      extensions: const [PersianColors.obsidian],
    ),
    appBarBg: DarkGlassPalette.bgTop,
    cardBg: DarkGlassPalette.cardSurface,
    cardBorder: DarkGlassPalette.cardBorder,
    navBg: DarkGlassPalette.bgTop,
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
        surfaceContainerHigh: const Color(0xFF231D18),
        surfaceContainerHighest: const Color(0xFF2C251F),
        onSurface: DarkGlassPalette.text,
        onSurfaceVariant: ClassicDarkPalette.muted,
        outline: ClassicDarkPalette.cardBorder,
        outlineVariant: ClassicDarkPalette.cardBorder,
        secondaryContainer: ClassicDarkPalette.primary.withValues(alpha: 0.22),
        onSecondaryContainer: DarkGlassPalette.text,
        primaryContainer: ClassicDarkPalette.primary.withValues(alpha: 0.24),
        onPrimaryContainer: DarkGlassPalette.text,
      );
  return _decorateTheme(
    ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      fontFamily: fontFamily,
      scaffoldBackgroundColor: ClassicDarkPalette.bgBottom,
      extensions: const [PersianColors.obsidian],
    ),
    appBarBg: ClassicDarkPalette.bgTop,
    cardBg: ClassicDarkPalette.cardSurface,
    cardBorder: ClassicDarkPalette.cardBorder,
    navBg: ClassicDarkPalette.bgTop,
    focusBorder: ClassicDarkPalette.primary,
    indicatorColor: ClassicDarkPalette.primary.withValues(alpha: 0.24),
    muted: ClassicDarkPalette.muted,
  );
}

ThemeData buildCrispLightTheme(String? fontFamily) {
  final p = PersianColors.sunlit;
  final scheme = ColorScheme.fromSeed(
    seedColor: p.goldAccent,
    brightness: Brightness.light,
  ).copyWith(
    primary: p.goldAccent,
    secondary: p.lapisAccent,
    tertiary: p.crimsonAccent,
    surface: p.stoneCanvas,
    surfaceContainer: p.stoneSurface,
    surfaceContainerHigh: p.stoneElevated,
    surfaceContainerHighest: p.parchmentDark,
    onSurface: p.textPrimary,
    onSurfaceVariant: p.textMuted,
    outline: p.stoneBorder,
    outlineVariant: p.stoneBorder,
  );
  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    colorScheme: scheme,
    fontFamily: fontFamily,
    scaffoldBackgroundColor: p.stoneCanvas,
    extensions: const [PersianColors.sunlit],
  );
  return base.copyWith(
    appBarTheme: AppBarTheme(
      backgroundColor: p.stoneElevated,
      surfaceTintColor: Colors.transparent,
      foregroundColor: p.textPrimary,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: base.textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w700,
        color: p.textPrimary,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: p.stoneSurface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: p.stoneBorder),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: p.stoneSurface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: p.goldAccent.withValues(alpha: 0.16),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.stoneSurface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: p.stoneBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: p.stoneBorder),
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
