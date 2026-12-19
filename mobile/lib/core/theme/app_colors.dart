import 'package:material_ui/material_ui.dart';

/// Brand palette used by the theme and by surfaces the theme cannot style,
/// such as custom painters and fixed dark cards.
class AppColors {
  const AppColors._();

  static const accent = Color(0xFFC1FA51);
  static const ink = Color(0xFF101214);

  /// Matches `launch_bg` of the native Android launch screen.
  static const launchBackground = Color(0xFF0D0E10);

  /// Dark card behind the featured plan and the idle workout clock.
  static const darkPanel = Color(0xFF202527);
  static const onDarkPanelMuted = Color(0xFFDBDEDC);

  /// Outlines drawn over the board photo, which looks the same in both themes.
  static const selectedHoldOutline = Color(0xFF17310D);
  static const holdOutline = Color(0xAA30220E);
}
