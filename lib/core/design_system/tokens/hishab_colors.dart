import 'package:material_ui/material_ui.dart';

/// Semantic and brand color tokens mandated by HishabFlow's restrained
/// retail design system.
abstract final class HishabPalette {
  static const Color primaryBlue = Color(0xFF1769D2);
  static const Color primaryBlueHover = Color(0xFF1358B2);
  static const Color primaryTint = Color(0xFFEBF3FD);

  static const Color white = Color(0xFFFFFFFF);
  static const Color canvasGray = Color(0xFFF1F3F5);
  static const Color surfaceSubtle = Color(0xFFF8F9FA);
  static const Color borderSubtle = Color(0xFFDDE2E8);
  static const Color borderStrong = Color(0xFFC5CDD7);

  static const Color textDark = Color(0xFF252D3A);
  static const Color textMuted = Color(0xFF77808F);

  static const Color success = Color(0xFF219653);
  static const Color successTint = Color(0xFFEAF7EF);

  static const Color warning = Color(0xFFF2994A);
  static const Color warningTint = Color(0xFFFEF4E8);
  static const Color warningText = Color(0xFF9A5513);

  static const Color error = Color(0xFFD64545);
  static const Color errorTint = Color(0xFFFCECEC);
}

/// ThemeExtension exposing HishabFlow semantic surface and status colors.
@immutable
class HishabColorTokens extends ThemeExtension<HishabColorTokens> {
  const HishabColorTokens({
    required this.primary,
    required this.primaryTint,
    required this.surface,
    required this.canvas,
    required this.surfaceSubtle,
    required this.borderSubtle,
    required this.borderStrong,
    required this.textDark,
    required this.textMuted,
    required this.success,
    required this.successTint,
    required this.warning,
    required this.warningTint,
    required this.warningText,
    required this.error,
    required this.errorTint,
  });

  static const HishabColorTokens light = HishabColorTokens(
    primary: HishabPalette.primaryBlue,
    primaryTint: HishabPalette.primaryTint,
    surface: HishabPalette.white,
    canvas: HishabPalette.canvasGray,
    surfaceSubtle: HishabPalette.surfaceSubtle,
    borderSubtle: HishabPalette.borderSubtle,
    borderStrong: HishabPalette.borderStrong,
    textDark: HishabPalette.textDark,
    textMuted: HishabPalette.textMuted,
    success: HishabPalette.success,
    successTint: HishabPalette.successTint,
    warning: HishabPalette.warning,
    warningTint: HishabPalette.warningTint,
    warningText: HishabPalette.warningText,
    error: HishabPalette.error,
    errorTint: HishabPalette.errorTint,
  );

  final Color primary;
  final Color primaryTint;
  final Color surface;
  final Color canvas;
  final Color surfaceSubtle;
  final Color borderSubtle;
  final Color borderStrong;
  final Color textDark;
  final Color textMuted;
  final Color success;
  final Color successTint;
  final Color warning;
  final Color warningTint;
  final Color warningText;
  final Color error;
  final Color errorTint;

  @override
  HishabColorTokens copyWith({
    Color? primary,
    Color? primaryTint,
    Color? surface,
    Color? canvas,
    Color? surfaceSubtle,
    Color? borderSubtle,
    Color? borderStrong,
    Color? textDark,
    Color? textMuted,
    Color? success,
    Color? successTint,
    Color? warning,
    Color? warningTint,
    Color? warningText,
    Color? error,
    Color? errorTint,
  }) {
    return HishabColorTokens(
      primary: primary ?? this.primary,
      primaryTint: primaryTint ?? this.primaryTint,
      surface: surface ?? this.surface,
      canvas: canvas ?? this.canvas,
      surfaceSubtle: surfaceSubtle ?? this.surfaceSubtle,
      borderSubtle: borderSubtle ?? this.borderSubtle,
      borderStrong: borderStrong ?? this.borderStrong,
      textDark: textDark ?? this.textDark,
      textMuted: textMuted ?? this.textMuted,
      success: success ?? this.success,
      successTint: successTint ?? this.successTint,
      warning: warning ?? this.warning,
      warningTint: warningTint ?? this.warningTint,
      warningText: warningText ?? this.warningText,
      error: error ?? this.error,
      errorTint: errorTint ?? this.errorTint,
    );
  }

  @override
  HishabColorTokens lerp(ThemeExtension<HishabColorTokens>? other, double t) {
    if (other is! HishabColorTokens) {
      return this;
    }
    return HishabColorTokens(
      primary: Color.lerp(primary, other.primary, t) ?? primary,
      primaryTint: Color.lerp(primaryTint, other.primaryTint, t) ?? primaryTint,
      surface: Color.lerp(surface, other.surface, t) ?? surface,
      canvas: Color.lerp(canvas, other.canvas, t) ?? canvas,
      surfaceSubtle:
          Color.lerp(surfaceSubtle, other.surfaceSubtle, t) ?? surfaceSubtle,
      borderSubtle:
          Color.lerp(borderSubtle, other.borderSubtle, t) ?? borderSubtle,
      borderStrong:
          Color.lerp(borderStrong, other.borderStrong, t) ?? borderStrong,
      textDark: Color.lerp(textDark, other.textDark, t) ?? textDark,
      textMuted: Color.lerp(textMuted, other.textMuted, t) ?? textMuted,
      success: Color.lerp(success, other.success, t) ?? success,
      successTint: Color.lerp(successTint, other.successTint, t) ?? successTint,
      warning: Color.lerp(warning, other.warning, t) ?? warning,
      warningTint: Color.lerp(warningTint, other.warningTint, t) ?? warningTint,
      warningText: Color.lerp(warningText, other.warningText, t) ?? warningText,
      error: Color.lerp(error, other.error, t) ?? error,
      errorTint: Color.lerp(errorTint, other.errorTint, t) ?? errorTint,
    );
  }
}

extension HishabThemeContextExt on BuildContext {
  HishabColorTokens get hishabColors =>
      Theme.of(this).extension<HishabColorTokens>() ?? HishabColorTokens.light;
}
