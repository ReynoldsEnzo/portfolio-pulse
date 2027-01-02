import 'package:material_ui/material_ui.dart';

/// Shared typography primitives for the Editorial Swiss Wealth design system.
/// Uses platform serif (`Georgia` on iOS, built-in `Noto Serif` on Android) for
/// editorial headings and hero balances, paired with tabular numerals everywhere
/// so financial figures never jitter horizontally.
class AppTypography {
  static const String serifFamily = 'serif';
  static const List<String> serifFallback = <String>[
    'Georgia',
    'Noto Serif',
    'Times New Roman',
  ];
  static const List<FontFeature> tabularNums = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  static TextStyle heroNumber(BuildContext context, {Color? color}) {
    final base = Theme.of(context).textTheme.headlineLarge;
    return (base ?? const TextStyle(fontSize: 34)).copyWith(
      fontFamily: serifFamily,
      fontFamilyFallback: serifFallback,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.9,
      height: 1.08,
      fontFeatures: tabularNums,
      color: color ?? base?.color,
    );
  }

  static TextStyle sectionLabel(BuildContext context, {Color? color}) {
    final theme = Theme.of(context);
    return TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.75,
      color: color ?? theme.textTheme.bodySmall?.color,
    );
  }

  static TextStyle tabular(TextStyle? base, {FontWeight? fontWeight, Color? color, double? fontSize}) {
    return (base ?? const TextStyle()).copyWith(
      fontWeight: fontWeight,
      color: color,
      fontSize: fontSize,
      fontFeatures: tabularNums,
    );
  }
}

class AppColors {
  // Brand & Accent — Swiss Private Bank Forest & Antique Brass
  static const primary = Color(0xFF1F5E4A); // Deep Pine Forest
  static const primaryLight = Color(0xFF5FA88E); // Muted Sage (legible on dark charcoal)
  static const secondary = Color(0xFF9E7A47); // Brushed Antique Brass

  // Semantic Financial Colors — Refined, Non-Neon, High-Contrast
  static const gain = Color(0xFF248F64); // Refined Pine Emerald
  static const gainSoft = Color(0x16248F64);
  static const loss = Color(0xFFCE4B44); // Editorial Crimson
  static const lossSoft = Color(0x16CE4B44);
  static const warning = Color(0xFFB87D2B); // Warm Ochre

  // Dark Mode Palette (Matte Warm Charcoal — Zero Blue/Navy Tint)
  static const darkBg = Color(0xFF111110);
  static const darkSurface = Color(0xFF181816);
  static const darkCard = Color(0xFF1D1C1A);
  static const darkBorder = Color(0xFF2D2B27);
  static const darkTextPrimary = Color(0xFFF4F1EA);
  static const darkTextSecondary = Color(0xFF9C978C);

  // Light Mode Palette (Warm Editorial Paper)
  static const lightBg = Color(0xFFF6F4EE);
  static const lightSurface = Color(0xFFFDFCF9);
  static const lightCard = Color(0xFFFFFFFF);
  static const lightBorder = Color(0xFFE4E0D6);
  static const lightTextPrimary = Color(0xFF171614);
  static const lightTextSecondary = Color(0xFF6B675E);

  /// Brightness-aware accent color that reads crisply on both warm paper and matte charcoal.
  static Color accentFor(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? primaryLight : primary;

  /// Brightness-aware gain color with strong contrast on both light paper and dark charcoal.
  static Color gainFor(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? const Color(0xFF3FB683)
          : const Color(0xFF1A7450);

  /// Brightness-aware loss color with strong contrast on both light paper and dark charcoal.
  static Color lossFor(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? const Color(0xFFE06C65)
          : const Color(0xFFB83B34);

  // Chart Series Palette — Restrained Swiss Editorial Print Hues
  static const List<Color> chartPalette = [
    Color(0xFF1F5E4A), // Pine Forest
    Color(0xFF3D5A73), // Prussian Slate
    Color(0xFF9E7A47), // Brushed Brass
    Color(0xFF8A4F48), // Oxblood Terracotta
    Color(0xFF5C7667), // Sage Moss
    Color(0xFF6D5A78), // Muted Plum
    Color(0xFF3F7275), // Deep Petrol
    Color(0xFFB06F42), // Burnt Sienna
    Color(0xFF6E7175), // Warm Pewter
    Color(0xFF8C8253), // Olive Ochre
  ];

  /// Picks whichever of warm ivory or deep ink gives the higher WCAG contrast ratio
  /// against a translucent [cellColor] composited over [surfaceColor].
  static Color contrastingTextOn(Color cellColor, Color surfaceColor) {
    final blended = Color.alphaBlend(cellColor, surfaceColor);
    final lum = blended.computeLuminance();
    final whiteContrast = (1.0 + 0.05) / (lum + 0.05);
    final darkContrast = (lum + 0.05) / (lightTextPrimary.computeLuminance() + 0.05);
    return whiteContrast >= darkContrast ? Colors.white : lightTextPrimary;
  }
}

class AppTheme {
  static ThemeData get darkTheme {
    final base = ThemeData.dark(useMaterial3: true);
    return base.copyWith(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: AppColors.darkBg,
      colorScheme: const ColorScheme.dark(
        primary: AppColors.primaryLight,
        secondary: AppColors.secondary,
        surface: AppColors.darkSurface,
        error: AppColors.loss,
        onPrimary: Color(0xFF0E1A15),
        onSecondary: AppColors.darkTextPrimary,
        onSurface: AppColors.darkTextPrimary,
        outline: AppColors.darkBorder,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.darkBg,
        foregroundColor: AppColors.darkTextPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontFamily: AppTypography.serifFamily,
          fontFamilyFallback: AppTypography.serifFallback,
          color: AppColors.darkTextPrimary,
          fontSize: 21,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.3,
        ),
      ),
      cardTheme: CardThemeData(
        color: AppColors.darkCard,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: AppColors.darkBorder, width: 0.8),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: AppColors.darkSurface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: AppColors.primaryLight.withValues(alpha: 0.14),
        height: 66,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11,
            letterSpacing: 0.15,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? AppColors.darkTextPrimary : AppColors.darkTextSecondary,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 21,
            color: selected ? AppColors.primaryLight : AppColors.darkTextSecondary,
          );
        }),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: AppColors.primary,
        foregroundColor: AppColors.darkTextPrimary,
        elevation: 2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: AppColors.primaryLight.withValues(alpha: 0.35), width: 0.8),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.primary,
          foregroundColor: AppColors.darkTextPrimary,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, letterSpacing: 0.1),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.darkTextPrimary,
          side: const BorderSide(color: AppColors.darkBorder),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return AppColors.darkCard;
            }
            return Colors.transparent;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return AppColors.darkTextPrimary;
            }
            return AppColors.darkTextSecondary;
          }),
          side: WidgetStateProperty.all(
            const BorderSide(color: AppColors.darkBorder, width: 0.8),
          ),
          shape: WidgetStateProperty.all(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          ),
          textStyle: WidgetStateProperty.all(
            const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.darkSurface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: AppColors.darkBorder, width: 0.8),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: AppColors.darkBorder, width: 0.8),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: AppColors.primaryLight, width: 1.2),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      ),
      dividerTheme: const DividerThemeData(
        color: AppColors.darkBorder,
        thickness: 0.7,
        space: 1,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: AppColors.darkSurface,
        selectedColor: AppColors.primary.withValues(alpha: 0.28),
        side: const BorderSide(color: AppColors.darkBorder, width: 0.8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        labelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.darkCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: AppColors.darkBorder, width: 0.8),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.darkSurface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
      ),
      textTheme: base.textTheme.copyWith(
        headlineLarge: const TextStyle(
          fontFamily: AppTypography.serifFamily,
          fontFamilyFallback: AppTypography.serifFallback,
          fontSize: 34,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.9,
          fontFeatures: AppTypography.tabularNums,
          color: AppColors.darkTextPrimary,
        ),
        headlineMedium: const TextStyle(
          fontFamily: AppTypography.serifFamily,
          fontFamilyFallback: AppTypography.serifFallback,
          fontSize: 24,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.4,
          fontFeatures: AppTypography.tabularNums,
          color: AppColors.darkTextPrimary,
        ),
        titleLarge: const TextStyle(
          fontFamily: AppTypography.serifFamily,
          fontFamilyFallback: AppTypography.serifFallback,
          fontSize: 18,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
          fontFeatures: AppTypography.tabularNums,
          color: AppColors.darkTextPrimary,
        ),
        titleMedium: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.1,
          fontFeatures: AppTypography.tabularNums,
          color: AppColors.darkTextPrimary,
        ),
        bodyMedium: const TextStyle(
          fontSize: 14,
          fontFeatures: AppTypography.tabularNums,
          color: AppColors.darkTextPrimary,
        ),
        bodySmall: const TextStyle(
          fontSize: 12,
          fontFeatures: AppTypography.tabularNums,
          color: AppColors.darkTextSecondary,
        ),
      ),
    );
  }

  static ThemeData get lightTheme {
    final base = ThemeData.light(useMaterial3: true);
    return base.copyWith(
      brightness: Brightness.light,
      scaffoldBackgroundColor: AppColors.lightBg,
      colorScheme: const ColorScheme.light(
        primary: AppColors.primary,
        secondary: AppColors.secondary,
        surface: AppColors.lightSurface,
        error: AppColors.loss,
        onPrimary: Colors.white,
        onSecondary: Colors.white,
        onSurface: AppColors.lightTextPrimary,
        outline: AppColors.lightBorder,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.lightBg,
        foregroundColor: AppColors.lightTextPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontFamily: AppTypography.serifFamily,
          fontFamilyFallback: AppTypography.serifFallback,
          color: AppColors.lightTextPrimary,
          fontSize: 21,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.3,
        ),
      ),
      cardTheme: CardThemeData(
        color: AppColors.lightCard,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: AppColors.lightBorder, width: 0.8),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: AppColors.lightSurface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: AppColors.primary.withValues(alpha: 0.11),
        height: 66,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11,
            letterSpacing: 0.15,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? AppColors.lightTextPrimary : AppColors.lightTextSecondary,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 21,
            color: selected ? AppColors.primary : AppColors.lightTextSecondary,
          );
        }),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        elevation: 2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.primary,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, letterSpacing: 0.1),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.lightTextPrimary,
          side: const BorderSide(color: AppColors.lightBorder),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return AppColors.lightCard;
            }
            return Colors.transparent;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return AppColors.lightTextPrimary;
            }
            return AppColors.lightTextSecondary;
          }),
          side: WidgetStateProperty.all(
            const BorderSide(color: AppColors.lightBorder, width: 0.8),
          ),
          shape: WidgetStateProperty.all(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          ),
          textStyle: WidgetStateProperty.all(
            const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.lightCard,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: AppColors.lightBorder, width: 0.8),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: AppColors.lightBorder, width: 0.8),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: AppColors.primary, width: 1.2),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      ),
      dividerTheme: const DividerThemeData(
        color: AppColors.lightBorder,
        thickness: 0.7,
        space: 1,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: AppColors.lightCard,
        selectedColor: AppColors.primary.withValues(alpha: 0.12),
        side: const BorderSide(color: AppColors.lightBorder, width: 0.8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        labelStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.lightCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: AppColors.lightBorder, width: 0.8),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.lightSurface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
        ),
      ),
      textTheme: base.textTheme.copyWith(
        headlineLarge: const TextStyle(
          fontFamily: AppTypography.serifFamily,
          fontFamilyFallback: AppTypography.serifFallback,
          fontSize: 34,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.9,
          fontFeatures: AppTypography.tabularNums,
          color: AppColors.lightTextPrimary,
        ),
        headlineMedium: const TextStyle(
          fontFamily: AppTypography.serifFamily,
          fontFamilyFallback: AppTypography.serifFallback,
          fontSize: 24,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.4,
          fontFeatures: AppTypography.tabularNums,
          color: AppColors.lightTextPrimary,
        ),
        titleLarge: const TextStyle(
          fontFamily: AppTypography.serifFamily,
          fontFamilyFallback: AppTypography.serifFallback,
          fontSize: 18,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
          fontFeatures: AppTypography.tabularNums,
          color: AppColors.lightTextPrimary,
        ),
        titleMedium: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.1,
          fontFeatures: AppTypography.tabularNums,
          color: AppColors.lightTextPrimary,
        ),
        bodyMedium: const TextStyle(
          fontSize: 14,
          fontFeatures: AppTypography.tabularNums,
          color: AppColors.lightTextPrimary,
        ),
        bodySmall: const TextStyle(
          fontSize: 12,
          fontFeatures: AppTypography.tabularNums,
          color: AppColors.lightTextSecondary,
        ),
      ),
    );
  }
}
