/// 4dp baseline spacing, corner radius, and motion duration tokens.
abstract final class HishabSpacing {
  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
  static const double xxl = 48;
}

abstract final class HishabRadius {
  static const double sm = 6;
  static const double md = 10;
  static const double lg = 14;
  static const double pill = 999;
}

abstract final class HishabSizes {
  static const double touchMinHeight = 48;
  static const double desktopButtonHeight = 40;
  static const double sidebarExpandedWidth = 240;
  static const double sidebarCollapsedWidth = 72;
  static const double tabletRailWidth = 72;
  static const double maxPageContentWidth = 1440;
  static const Duration fastTransition = Duration(milliseconds: 140);
}
