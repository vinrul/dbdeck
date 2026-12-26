import 'package:flutter/widgets.dart';

/// Responsive window size classes so Android Tablets, iPads (including Stage
/// Manager / Split View), Desktop, and future Phone layouts all behave cleanly.
enum ViewportClass {
  /// < 680dp — Phones & narrow iPad Slide Over (adaptive future focus).
  compact,

  /// 680dp..1049dp — Tablet portrait & iPad Split View.
  medium,

  /// >= 1050dp — Tablet landscape (11"+ iPad / Galaxy Tab) & Desktop.
  expanded,
}

class AdaptiveLayout {
  static const double mediumBreakpoint = 680;
  static const double expandedBreakpoint = 1050;

  static ViewportClass of(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    if (width >= expandedBreakpoint) return ViewportClass.expanded;
    if (width >= mediumBreakpoint) return ViewportClass.medium;
    return ViewportClass.compact;
  }
}
