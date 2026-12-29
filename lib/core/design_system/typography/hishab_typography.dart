import 'package:material_ui/material_ui.dart';

import '../tokens/hishab_colors.dart';

/// Typography hierarchy combining Inter for Latin/numerals and NotoSansBengali
/// fallback for Bangla text and the Taka (৳) currency sign.
abstract final class HishabTypography {
  static const String primaryFont = 'Inter';
  static const List<String> fontFallbacks = <String>['NotoSansBengali'];

  static const List<FontFeature> tabularFeatures = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  static TextStyle baseStyle({
    required double fontSize,
    required FontWeight fontWeight,
    required double height,
    Color color = HishabPalette.textDark,
    double letterSpacing = 0,
    bool tabular = false,
  }) {
    return TextStyle(
      fontFamily: primaryFont,
      fontFamilyFallback: fontFallbacks,
      fontSize: fontSize,
      fontWeight: fontWeight,
      height: height,
      color: color,
      letterSpacing: letterSpacing,
      fontFeatures: tabular ? tabularFeatures : null,
    );
  }

  static final TextStyle displayTotal = baseStyle(
    fontSize: 24,
    fontWeight: FontWeight.w700,
    height: 1.25,
    letterSpacing: -0.3,
    tabular: true,
  );

  static final TextStyle pageTitle = baseStyle(
    fontSize: 20,
    fontWeight: FontWeight.w600,
    height: 1.3,
    letterSpacing: -0.2,
  );

  static final TextStyle sectionHeader = baseStyle(
    fontSize: 16,
    fontWeight: FontWeight.w600,
    height: 1.35,
  );

  static final TextStyle bodyPrimary = baseStyle(
    fontSize: 14,
    fontWeight: FontWeight.w400,
    height: 1.45,
  );

  static final TextStyle bodyStrong = baseStyle(
    fontSize: 14,
    fontWeight: FontWeight.w600,
    height: 1.45,
  );

  static final TextStyle bodyCompact = baseStyle(
    fontSize: 13,
    fontWeight: FontWeight.w400,
    height: 1.4,
  );

  static final TextStyle numericCell = baseStyle(
    fontSize: 13,
    fontWeight: FontWeight.w600,
    height: 1.4,
    tabular: true,
  );

  static final TextStyle captionMeta = baseStyle(
    fontSize: 12,
    fontWeight: FontWeight.w500,
    height: 1.35,
    color: HishabPalette.textMuted,
  );

  static TextTheme buildTextTheme() {
    return TextTheme(
      headlineMedium: displayTotal,
      titleLarge: pageTitle,
      titleMedium: sectionHeader,
      titleSmall: bodyStrong,
      bodyLarge: bodyPrimary,
      bodyMedium: bodyPrimary,
      bodySmall: bodyCompact,
      labelLarge: bodyStrong,
      labelMedium: captionMeta,
      labelSmall: captionMeta.copyWith(fontSize: 11),
    );
  }
}
