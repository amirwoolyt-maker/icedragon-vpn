import 'package:flutter/material.dart';
import '../app_settings.dart';
import '../ui/persian_theme_widgets.dart';

/// Eye-comfort Achaemenid Obsidian Night Basalt palette (default 2,500-year Persepolis theme).
abstract final class DarkGlassPalette {
  static const bgTop = Color(0xFF1A1714);
  static const bgMid = Color(0xFF171411);
  static const bgBottom = Color(0xFF161412);

  static const purple = Color(0xFFC4A462); // Muted Antique Achaemenid Gold
  static const cyan = Color(0xFF4C73AD); // Soft Badakhshan Lapis
  static const mint = Color(0xFF4D9A7A); // Persian Malachite-Turquoise
  static const amber = Color(0xFFC69447); // Warm Torch Ochre
  static const coral = Color(0xFFB55852); // Ancient Susa Cinnabar

  static const text = Color(0xFFE6DEC8); // Soft Alabaster (zero pure-white glare)
  static const muted = Color(0xFFA39886);

  static const glassFill = Color(0x14E6DEC8);
  static const glassFillElevated = Color(0x1EE6DEC8);
  static const glassBorder = Color(0x329B7E52);
  static const glassBorderBright = Color(0x60C4A462);

  static const cardSurface = Color(0xFF1F1C19);
  static const cardBorder = Color(0xFF473D31);
}

/// Deeper Charcoal Basalt palette (Achaemenid Dark).
abstract final class ClassicDarkPalette {
  static const bgTop = Color(0xFF141210);
  static const bgMid = Color(0xFF12100E);
  static const bgBottom = Color(0xFF0E0D0B);
  static const primary = Color(0xFFC4A462);
  static const secondary = Color(0xFF4D9A7A);
  static const cardSurface = Color(0xFF1A1714);
  static const cardBorder = Color(0xFF3E352A);
  static const muted = Color(0xFFA39886);
}

/// Original IceDragon VPN classic Cyber-Slate & Sapphire palette (restored option).
abstract final class OriginalIceDragonPalette {
  static const bgTop = Color(0xFF070A10);
  static const bgMid = Color(0xFF0C121E);
  static const bgBottom = Color(0xFF05070C);
  static const primary = Color(0xFF3B82F6);
  static const secondary = Color(0xFF2DD4BF);
  static const mint = Color(0xFF10B981);
  static const cardSurface = Color(0xFF101726);
  static const cardBorder = Color(0xFF1E293B);
  static const text = Color(0xFFF8FAFC);
  static const muted = Color(0xFF94A3B8);

  static const classicBgTop = Color(0xFF090B0E);
  static const classicBgMid = Color(0xFF0E1117);
  static const classicBgBottom = Color(0xFF000000);
  static const classicPrimary = Color(0xFF60A5FA);
  static const classicSecondary = Color(0xFF34D399);
  static const classicCardSurface = Color(0xFF11141B);
  static const classicCardBorder = Color(0xFF232733);
}

/// Builds Theme 1 (Aurora / Night Basalt), Theme 2 (Classic Dark), or Theme 3 (Light)
/// for either the default 2,500-year Achaemenid design or Original IceDragon classic.
ThemeData buildDarkGlassTheme(
  String? fontFamily, {
  AppDesignTheme designTheme = AppDesignTheme.achaemenid,
}) => buildAuroraTheme(fontFamily, designTheme: designTheme);

ThemeData buildAuroraTheme(
  String? fontFamily, {
  AppDesignTheme designTheme = AppDesignTheme.achaemenid,
}) {
  if (designTheme == AppDesignTheme.original) {
    final scheme = ColorScheme.fromSeed(
      seedColor: OriginalIceDragonPalette.primary,
      brightness: Brightness.dark,
    ).copyWith(
      primary: OriginalIceDragonPalette.primary,
      secondary: OriginalIceDragonPalette.secondary,
      tertiary: const Color(0xFF8C7AFF),
      surface: OriginalIceDragonPalette.bgBottom,
      surfaceContainer: OriginalIceDragonPalette.cardSurface,
      surfaceContainerHigh: const Color(0xFF12233C),
      surfaceContainerHighest: const Color(0xFF1A3152),
      onSurface: Colors.white,
      onSurfaceVariant: OriginalIceDragonPalette.muted,
      outline: const Color(0xFF27456B),
      outlineVariant: OriginalIceDragonPalette.cardBorder,
      secondaryContainer: OriginalIceDragonPalette.primary.withValues(alpha: 0.20),
      onSecondaryContainer: Colors.white,
      primaryContainer: OriginalIceDragonPalette.primary.withValues(alpha: 0.22),
      onPrimaryContainer: const Color(0xFFE0FBFF),
      onPrimary: const Color(0xFF031924),
    );
    return _decorateTheme(
      ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: scheme,
        fontFamily: fontFamily,
        scaffoldBackgroundColor: OriginalIceDragonPalette.bgBottom,
        extensions: const [PersianColors.originalDark],
      ),
      appBarBg: OriginalIceDragonPalette.bgTop,
      cardBg: OriginalIceDragonPalette.cardSurface,
      cardBorder: OriginalIceDragonPalette.cardBorder,
      navBg: const Color(0xF0050C1A),
      focusBorder: OriginalIceDragonPalette.primary,
      indicatorColor: OriginalIceDragonPalette.primary.withValues(alpha: 0.24),
      muted: OriginalIceDragonPalette.muted,
      achaemenid: false,
    );
  }

  final p = PersianColors.obsidian;
  final scheme = ColorScheme.fromSeed(
    seedColor: p.goldAccent,
    brightness: Brightness.dark,
  ).copyWith(
    primary: p.goldAccent,
    secondary: p.lapisAccent,
    tertiary: p.bronzeAccent,
    surface: p.stoneCanvas,
    surfaceContainer: p.stoneSurface,
    surfaceContainerHigh: p.stoneElevated,
    surfaceContainerHighest: const Color(0xFF302A24),
    onSurface: p.textPrimary,
    onSurfaceVariant: p.textMuted,
    outline: p.stoneBorder,
    outlineVariant: p.stoneBorder,
    secondaryContainer: p.lapisAccent.withValues(alpha: 0.24),
    onSecondaryContainer: p.textPrimary,
    primaryContainer: p.goldAccent.withValues(alpha: 0.20),
    onPrimaryContainer: p.textPrimary,
    onPrimary: const Color(0xFF1A150E),
  );
  return _decorateTheme(
    ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      fontFamily: fontFamily,
      scaffoldBackgroundColor: p.stoneCanvas,
      extensions: const [PersianColors.obsidian],
    ),
    appBarBg: DarkGlassPalette.bgTop,
    cardBg: p.stoneSurface,
    cardBorder: p.stoneBorder,
    navBg: DarkGlassPalette.bgTop,
    focusBorder: p.goldAccent,
    indicatorColor: p.goldAccent.withValues(alpha: 0.22),
    muted: p.textMuted,
    achaemenid: true,
  );
}

ThemeData buildClassicDarkTheme(
  String? fontFamily, {
  AppDesignTheme designTheme = AppDesignTheme.achaemenid,
}) {
  if (designTheme == AppDesignTheme.original) {
    final scheme = ColorScheme.fromSeed(
      seedColor: OriginalIceDragonPalette.classicPrimary,
      brightness: Brightness.dark,
    ).copyWith(
      primary: OriginalIceDragonPalette.classicPrimary,
      secondary: OriginalIceDragonPalette.classicSecondary,
      tertiary: OriginalIceDragonPalette.mint,
      surface: OriginalIceDragonPalette.classicBgBottom,
      surfaceContainer: OriginalIceDragonPalette.classicCardSurface,
      surfaceContainerHigh: const Color(0xFF1D2634),
      surfaceContainerHighest: const Color(0xFF242F40),
      onSurface: const Color(0xFFF1F5F9),
      onSurfaceVariant: OriginalIceDragonPalette.muted,
      outline: const Color(0xFF334155),
      outlineVariant: OriginalIceDragonPalette.classicCardBorder,
      secondaryContainer: OriginalIceDragonPalette.classicPrimary.withValues(alpha: 0.22),
      onSecondaryContainer: Colors.white,
      primaryContainer: OriginalIceDragonPalette.classicPrimary.withValues(alpha: 0.24),
      onPrimaryContainer: const Color(0xFFE6ECFF),
    );
    return _decorateTheme(
      ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: scheme,
        fontFamily: fontFamily,
        scaffoldBackgroundColor: OriginalIceDragonPalette.classicBgBottom,
        extensions: const [PersianColors.originalDark],
      ),
      appBarBg: OriginalIceDragonPalette.classicBgTop,
      cardBg: OriginalIceDragonPalette.classicCardSurface,
      cardBorder: OriginalIceDragonPalette.classicCardBorder,
      navBg: const Color(0xF00F131B),
      focusBorder: OriginalIceDragonPalette.classicPrimary,
      indicatorColor: OriginalIceDragonPalette.classicPrimary.withValues(alpha: 0.24),
      muted: OriginalIceDragonPalette.muted,
      achaemenid: false,
    );
  }

  final p = PersianColors.obsidian;
  final scheme = ColorScheme.fromSeed(
    seedColor: ClassicDarkPalette.primary,
    brightness: Brightness.dark,
  ).copyWith(
    primary: ClassicDarkPalette.primary,
    secondary: ClassicDarkPalette.secondary,
    tertiary: DarkGlassPalette.mint,
    surface: ClassicDarkPalette.bgBottom,
    surfaceContainer: ClassicDarkPalette.cardSurface,
    surfaceContainerHigh: const Color(0xFF231E19),
    surfaceContainerHighest: const Color(0xFF2C2620),
    onSurface: p.textPrimary,
    onSurfaceVariant: ClassicDarkPalette.muted,
    outline: ClassicDarkPalette.cardBorder,
    outlineVariant: ClassicDarkPalette.cardBorder,
    secondaryContainer: ClassicDarkPalette.primary.withValues(alpha: 0.20),
    onSecondaryContainer: p.textPrimary,
    primaryContainer: ClassicDarkPalette.primary.withValues(alpha: 0.22),
    onPrimaryContainer: p.textPrimary,
    onPrimary: const Color(0xFF1A150E),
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
    indicatorColor: ClassicDarkPalette.primary.withValues(alpha: 0.22),
    muted: ClassicDarkPalette.muted,
    achaemenid: true,
  );
}

ThemeData buildCrispLightTheme(
  String? fontFamily, {
  AppDesignTheme designTheme = AppDesignTheme.achaemenid,
}) {
  if (designTheme == AppDesignTheme.original) {
    final p = PersianColors.originalLight;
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
      extensions: const [PersianColors.originalLight],
    );
    return base.copyWith(
      appBarTheme: AppBarTheme(
        backgroundColor: p.stoneSurface,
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
        indicatorColor: p.goldAccent.withValues(alpha: 0.14),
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
    onPrimary: const Color(0xFFF6EFE0),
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
        borderRadius: BorderRadius.circular(11),
        side: BorderSide(color: p.stoneBorder),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: p.goldAccent,
        foregroundColor: const Color(0xFFF6EFE0),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
          side: BorderSide(color: p.bronzeAccent.withValues(alpha: 0.8)),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: p.textPrimary,
        backgroundColor: p.stoneSurface.withValues(alpha: 0.72),
        side: BorderSide(color: p.stoneBorder, width: 1.15),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: p.stoneSurface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: p.goldAccent.withValues(alpha: 0.16),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.stoneSurface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: p.stoneBorder, width: 1.2),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.stoneSurface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: p.stoneBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: p.stoneBorder),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: p.goldAccent, width: 1.5),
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
  required bool achaemenid,
}) {
  final cardRadius = achaemenid ? 12.0 : 22.0;
  final buttonRadius = achaemenid ? 9.0 : 14.0;
  final textFg = achaemenid ? DarkGlassPalette.text : Colors.white;
  return base.copyWith(
    appBarTheme: AppBarTheme(
      backgroundColor: appBarBg,
      surfaceTintColor: Colors.transparent,
      foregroundColor: textFg,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: base.textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w700,
        color: textFg,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: cardBg,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(cardRadius),
        side: BorderSide(color: cardBorder),
      ),
    ),
    filledButtonTheme: achaemenid
        ? FilledButtonThemeData(
            style: FilledButton.styleFrom(
              backgroundColor: focusBorder,
              foregroundColor: const Color(0xFF1A150E),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(buttonRadius),
                side: BorderSide(color: cardBorder),
              ),
            ),
          )
        : null,
    outlinedButtonTheme: achaemenid
        ? OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
              foregroundColor: textFg,
              backgroundColor: cardBg.withValues(alpha: 0.72),
              side: BorderSide(color: cardBorder, width: 1.15),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(buttonRadius),
              ),
            ),
          )
        : null,
    dividerTheme: DividerThemeData(
      color: achaemenid
          ? cardBorder.withValues(alpha: 0.55)
          : const Color(0x1FFFFFFF),
      thickness: 1,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: navBg,
      surfaceTintColor: Colors.transparent,
      indicatorColor: indicatorColor,
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(color: selected ? textFg : muted);
      }),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return base.textTheme.labelMedium?.copyWith(
          color: selected ? textFg : muted,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        );
      }),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: cardBg,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(achaemenid ? 18 : 28),
        ),
        side: achaemenid ? BorderSide(color: cardBorder) : BorderSide.none,
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: cardBg,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(achaemenid ? 14 : 24),
        side: BorderSide(color: cardBorder),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: achaemenid
          ? const Color(0xFF171411)
          : Colors.white.withValues(alpha: 0.05),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(achaemenid ? 10 : 14),
        borderSide: BorderSide(color: cardBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(achaemenid ? 10 : 14),
        borderSide: BorderSide(color: cardBorder),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(achaemenid ? 10 : 14),
        borderSide: BorderSide(color: focusBorder, width: 1.5),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: cardBg,
      contentTextStyle: base.textTheme.bodyMedium?.copyWith(color: textFg),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(achaemenid ? 10 : 14),
        side: BorderSide(color: cardBorder),
      ),
    ),
  );
}

/// Translucent glassmorphic / carved-stone card with hairline border and subtle depth.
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
    final p = PersianColors.of(context);
    final effRadius = p.isAchaemenid ? (radius > 14 ? 12.0 : radius) : radius;
    final bg = fillColor ??
        (p.isAchaemenid
            ? p.stoneSurface
            : (dark ? DarkGlassPalette.glassFill : const Color(0xD9FFFFFF)));
    final border = borderColor ??
        (p.isAchaemenid
            ? p.stoneBorder
            : (dark ? DarkGlassPalette.glassBorder : const Color(0x16202A66)));
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(effRadius),
        gradient: !p.isAchaemenid && dark && fillColor == null
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0x19FFFFFF), Color(0x0BFFFFFF)],
              )
            : null,
        boxShadow: dark
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.24),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ]
            : [
                BoxShadow(
                  color: const Color(0xFF2A3375).withValues(alpha: 0.06),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
      ),
      child: Material(
        color: !p.isAchaemenid && dark && fillColor == null ? Colors.transparent : bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(effRadius),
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
