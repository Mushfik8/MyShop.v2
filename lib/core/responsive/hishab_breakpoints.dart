import 'package:material_ui/material_ui.dart';

import '../design_system/tokens/hishab_spacing.dart';

/// Five mandated responsive viewport tiers matching RESPONSIVE_DESIGN_SYSTEM.md.
enum HishabScreenTier {
  smallPhone,
  largePhone,
  tablet,
  smallDesktop,
  largeDesktop,
}

/// Breakpoint thresholds and responsive layout utilities.
abstract final class HishabBreakpoints {
  static const double smallPhoneMax = 380;
  static const double phoneMax = 600;
  static const double tabletMax = 1024;
  static const double smallDesktopMax = 1366;

  static HishabScreenTier tierForWidth(double width) {
    if (width < smallPhoneMax) {
      return HishabScreenTier.smallPhone;
    }
    if (width < phoneMax) {
      return HishabScreenTier.largePhone;
    }
    if (width < tabletMax) {
      return HishabScreenTier.tablet;
    }
    if (width < smallDesktopMax) {
      return HishabScreenTier.smallDesktop;
    }
    return HishabScreenTier.largeDesktop;
  }

  static HishabScreenTier tierOf(BuildContext context) {
    return tierForWidth(MediaQuery.sizeOf(context).width);
  }

  static bool isPhone(BuildContext context) {
    final tier = tierOf(context);
    return tier == HishabScreenTier.smallPhone ||
        tier == HishabScreenTier.largePhone;
  }

  static bool isTablet(BuildContext context) =>
      tierOf(context) == HishabScreenTier.tablet;

  static bool isDesktop(BuildContext context) {
    final tier = tierOf(context);
    return tier == HishabScreenTier.smallDesktop ||
        tier == HishabScreenTier.largeDesktop;
  }

  static double pagePadding(HishabScreenTier tier) {
    return switch (tier) {
      HishabScreenTier.smallPhone => HishabSpacing.sm,
      HishabScreenTier.largePhone => HishabSpacing.md,
      HishabScreenTier.tablet => HishabSpacing.lg,
      HishabScreenTier.smallDesktop => HishabSpacing.lg,
      HishabScreenTier.largeDesktop => HishabSpacing.lg,
    };
  }

  static double controlMinHeight(BuildContext context) {
    return isDesktop(context)
        ? HishabSizes.desktopButtonHeight
        : HishabSizes.touchMinHeight;
  }

  static int kpiColumnsForWidth(double availableWidth) {
    if (availableWidth < 520) {
      return 1;
    }
    if (availableWidth < 960) {
      return 2;
    }
    return 4;
  }
}

/// Builds layout variants cleanly using local constraint width (or screen width).
class HishabResponsiveBuilder extends StatelessWidget {
  const HishabResponsiveBuilder({
    super.key,
    required this.builder,
    this.useScreenSize = false,
  });

  final Widget Function(
    BuildContext context,
    HishabScreenTier tier,
    double width,
  )
  builder;
  final bool useScreenSize;

  @override
  Widget build(BuildContext context) {
    if (useScreenSize) {
      final width = MediaQuery.sizeOf(context).width;
      return builder(context, HishabBreakpoints.tierForWidth(width), width);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        return builder(context, HishabBreakpoints.tierForWidth(width), width);
      },
    );
  }
}
