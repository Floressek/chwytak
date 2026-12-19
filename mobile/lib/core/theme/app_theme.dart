import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';

class AppTheme {
  const AppTheme._();

  static ThemeData light() => _theme(Brightness.light);
  static ThemeData dark() => _theme(Brightness.dark);

  static ThemeData _theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final background = dark ? AppColors.ink : const Color(0xFFF3F4F2);
    final surface = dark ? const Color(0xFF1C1F22) : Colors.white;
    final text = dark ? const Color(0xFFF8FAF6) : AppColors.ink;
    final muted = dark ? const Color(0xFFB4BBC0) : const Color(0xFF535A60);
    final line = dark ? const Color(0xFF35393C) : const Color(0xFFDCE0DE);
    final primary = dark ? AppColors.accent : const Color(0xFF3B6400);
    final scheme =
        ColorScheme.fromSeed(
          seedColor: AppColors.accent,
          brightness: brightness,
          surface: surface,
        ).copyWith(
          primary: primary,
          onPrimary: dark ? AppColors.ink : Colors.white,
          primaryContainer: AppColors.accent,
          onPrimaryContainer: AppColors.ink,
          secondaryContainer: AppColors.accent,
          onSecondaryContainer: AppColors.ink,
          surfaceContainerHighest: dark
              ? const Color(0xFF292D30)
              : const Color(0xFFE7EAE7),
          surfaceContainerLow: surface,
          onSurface: text,
          onSurfaceVariant: muted,
          outlineVariant: line,
        );
    final theme = ThemeData(useMaterial3: true, colorScheme: scheme);
    final radius = BorderRadius.circular(16);
    final shape = RoundedRectangleBorder(borderRadius: radius);
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: line),
    );
    return theme.copyWith(
      scaffoldBackgroundColor: background,
      dividerColor: line,
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: shape,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        foregroundColor: text,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleSpacing: 18,
        titleTextStyle: TextStyle(
          color: text,
          fontWeight: FontWeight.w800,
          fontSize: 23,
          letterSpacing: -.6,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 54),
          backgroundColor: AppColors.accent,
          foregroundColor: AppColors.ink,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          shape: shape,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 50),
          foregroundColor: text,
          side: BorderSide(color: scheme.outline),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          shape: shape,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        helperMaxLines: 3,
        errorMaxLines: 3,
        border: border,
        enabledBorder: border,
        focusedBorder: border.copyWith(
          borderSide: BorderSide(color: primary, width: 2),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        height: 72,
        indicatorColor: AppColors.accent,
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected)
                ? AppColors.ink
                : muted,
            size: 24,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: states.contains(WidgetState.selected) ? text : muted,
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        selectedColor: AppColors.accent,
        checkmarkColor: AppColors.ink,
        labelStyle: TextStyle(
          fontWeight: FontWeight.w600,
          color: WidgetStateColor.resolveWith(
            (states) =>
                states.contains(WidgetState.selected) ? AppColors.ink : text,
          ),
        ),
        secondaryLabelStyle: const TextStyle(
          color: AppColors.ink,
          fontWeight: FontWeight.w700,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      textTheme: theme.textTheme.copyWith(
        headlineLarge: TextStyle(
          fontSize: 34,
          height: 1.08,
          fontWeight: FontWeight.w900,
          letterSpacing: -1.1,
          color: text,
        ),
        headlineMedium: TextStyle(
          fontSize: 27,
          height: 1.12,
          fontWeight: FontWeight.w800,
          letterSpacing: -.7,
          color: text,
        ),
        titleLarge: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w800,
          letterSpacing: -.4,
          color: text,
        ),
        titleMedium: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w700,
          letterSpacing: -.2,
          color: text,
        ),
        bodyMedium: TextStyle(fontSize: 15, height: 1.4, color: text),
        bodySmall: TextStyle(fontSize: 13, height: 1.4, color: muted),
      ),
    );
  }
}
