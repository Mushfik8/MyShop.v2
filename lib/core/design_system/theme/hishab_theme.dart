import 'package:material_ui/material_ui.dart';

import '../tokens/hishab_colors.dart';
import '../tokens/hishab_spacing.dart';
import '../typography/hishab_typography.dart';

/// Builds the restrained, high-contrast HishabFlow Material 3 ThemeData.
abstract final class HishabTheme {
  static ThemeData light() {
    final textTheme = HishabTypography.buildTextTheme();
    const tokens = HishabColorTokens.light;

    const colorScheme = ColorScheme.light(
      primary: HishabPalette.primaryBlue,
      onPrimary: HishabPalette.white,
      primaryContainer: HishabPalette.primaryTint,
      onPrimaryContainer: HishabPalette.primaryBlue,
      secondary: HishabPalette.textDark,
      onSecondary: HishabPalette.white,
      secondaryContainer: HishabPalette.canvasGray,
      onSecondaryContainer: HishabPalette.textDark,
      surface: HishabPalette.white,
      onSurface: HishabPalette.textDark,
      surfaceContainerHighest: HishabPalette.canvasGray,
      onSurfaceVariant: HishabPalette.textMuted,
      error: HishabPalette.error,
      onError: HishabPalette.white,
      errorContainer: HishabPalette.errorTint,
      onErrorContainer: HishabPalette.error,
      outline: HishabPalette.borderStrong,
      outlineVariant: HishabPalette.borderSubtle,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: HishabPalette.canvasGray,
      fontFamily: HishabTypography.primaryFont,
      fontFamilyFallback: HishabTypography.fontFallbacks,
      textTheme: textTheme,
      extensions: const <ThemeExtension<dynamic>>[tokens],
      dividerTheme: const DividerThemeData(
        color: HishabPalette.borderSubtle,
        thickness: 1,
        space: 1,
      ),
      cardTheme: CardThemeData(
        color: HishabPalette.white,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(HishabRadius.md),
          side: const BorderSide(color: HishabPalette.borderSubtle),
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: HishabPalette.white,
        foregroundColor: HishabPalette.textDark,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: HishabTypography.sectionHeader,
        shape: const Border(
          bottom: BorderSide(color: HishabPalette.borderSubtle),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: HishabPalette.white,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: HishabSpacing.sm,
          vertical: HishabSpacing.sm,
        ),
        hintStyle: HishabTypography.bodyCompact.copyWith(
          color: HishabPalette.textMuted,
        ),
        labelStyle: HishabTypography.bodyCompact.copyWith(
          color: HishabPalette.textMuted,
        ),
        errorStyle: HishabTypography.captionMeta.copyWith(
          color: HishabPalette.error,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(HishabRadius.sm),
          borderSide: const BorderSide(color: HishabPalette.borderStrong),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(HishabRadius.sm),
          borderSide: const BorderSide(color: HishabPalette.borderStrong),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(HishabRadius.sm),
          borderSide: const BorderSide(
            color: HishabPalette.primaryBlue,
            width: 1.5,
          ),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(HishabRadius.sm),
          borderSide: const BorderSide(color: HishabPalette.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(HishabRadius.sm),
          borderSide: const BorderSide(color: HishabPalette.error, width: 1.5),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: HishabPalette.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(HishabRadius.lg),
          side: const BorderSide(color: HishabPalette.borderSubtle),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: HishabPalette.white,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(HishabRadius.lg),
          ),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: HishabPalette.white,
        surfaceTintColor: Colors.transparent,
        indicatorColor: HishabPalette.primaryTint,
        elevation: 0,
        height: 64,
        labelTextStyle: WidgetStateProperty.resolveWith<TextStyle>((states) {
          final isSelected = states.contains(WidgetState.selected);
          return HishabTypography.captionMeta.copyWith(
            fontSize: 11,
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
            color: isSelected
                ? HishabPalette.primaryBlue
                : HishabPalette.textMuted,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith<IconThemeData>((states) {
          final isSelected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 20,
            color: isSelected
                ? HishabPalette.primaryBlue
                : HishabPalette.textMuted,
          );
        }),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: HishabPalette.white,
        indicatorColor: HishabPalette.primaryTint,
        selectedIconTheme: const IconThemeData(
          size: 20,
          color: HishabPalette.primaryBlue,
        ),
        unselectedIconTheme: const IconThemeData(
          size: 20,
          color: HishabPalette.textMuted,
        ),
        selectedLabelTextStyle: HishabTypography.captionMeta.copyWith(
          color: HishabPalette.primaryBlue,
          fontWeight: FontWeight.w600,
        ),
        unselectedLabelTextStyle: HishabTypography.captionMeta,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: HishabPalette.textDark,
        contentTextStyle: HishabTypography.bodyCompact.copyWith(
          color: HishabPalette.white,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(HishabRadius.sm),
        ),
      ),
    );
  }
}
