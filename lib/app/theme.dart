import 'package:flutter/material.dart';

/// Black / white / shades-of-grey design system.
class OrbitTheme {
  static const _darkScheme = ColorScheme(
    brightness: Brightness.dark,
    primary: Color(0xFFEDEDED),
    onPrimary: Color(0xFF0A0A0A),
    primaryContainer: Color(0xFF2A2A2A),
    onPrimaryContainer: Color(0xFFF2F2F2),
    secondary: Color(0xFF9B9B9B),
    onSecondary: Color(0xFF0A0A0A),
    secondaryContainer: Color(0xFF1F1F1F),
    onSecondaryContainer: Color(0xFFD6D6D6),
    tertiary: Color(0xFFBDBDBD),
    onTertiary: Color(0xFF0A0A0A),
    error: Color(0xFFE5736F),
    onError: Color(0xFF1A0505),
    errorContainer: Color(0xFF3A1C1B),
    onErrorContainer: Color(0xFFFFDAD6),
    surface: Color(0xFF000000),
    onSurface: Color(0xFFE8E8E8),
    onSurfaceVariant: Color(0xFF9A9A9A),
    outline: Color(0xFF4A4A4A),
    outlineVariant: Color(0xFF2A2A2A),
    surfaceContainerLowest: Color(0xFF000000),
    surfaceContainerLow: Color(0xFF0C0C0C),
    surfaceContainer: Color(0xFF121212),
    surfaceContainerHigh: Color(0xFF1A1A1A),
    surfaceContainerHighest: Color(0xFF232323),
    inverseSurface: Color(0xFFE8E8E8),
    onInverseSurface: Color(0xFF111111),
  );

  static const _lightScheme = ColorScheme(
    brightness: Brightness.light,
    primary: Color(0xFF111111),
    onPrimary: Color(0xFFF5F5F5),
    primaryContainer: Color(0xFFDCDCDC),
    onPrimaryContainer: Color(0xFF111111),
    secondary: Color(0xFF666666),
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFFE6E6E6),
    onSecondaryContainer: Color(0xFF222222),
    tertiary: Color(0xFF444444),
    onTertiary: Color(0xFFFFFFFF),
    error: Color(0xFFB3261E),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFF9DEDC),
    onErrorContainer: Color(0xFF410E0B),
    surface: Color(0xFFF4F4F4),
    onSurface: Color(0xFF151515),
    onSurfaceVariant: Color(0xFF5E5E5E),
    outline: Color(0xFF9A9A9A),
    outlineVariant: Color(0xFFD0D0D0),
    surfaceContainerLowest: Color(0xFFFFFFFF),
    surfaceContainerLow: Color(0xFFEFEFEF),
    surfaceContainer: Color(0xFFE9E9E9),
    surfaceContainerHigh: Color(0xFFE2E2E2),
    surfaceContainerHighest: Color(0xFFDADADA),
    inverseSurface: Color(0xFF1A1A1A),
    onInverseSurface: Color(0xFFF0F0F0),
  );

  static ThemeData dark() => _build(_darkScheme);
  static ThemeData light() => _build(_lightScheme);

  static ThemeData _build(ColorScheme cs) {
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: cs,
      scaffoldBackgroundColor: cs.surface,
    );
    return base.copyWith(
      splashFactory: InkSparkle.splashFactory,
      appBarTheme: AppBarTheme(
        backgroundColor: cs.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: base.textTheme.titleLarge?.copyWith(
          letterSpacing: 4,
          fontWeight: FontWeight.w300,
          color: cs.onSurface,
        ),
      ),
      cardTheme: CardThemeData(
        color: cs.surfaceContainer,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: cs.outlineVariant),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: cs.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        indicatorColor: cs.surfaceContainerHighest,
        height: 68,
        labelTextStyle: WidgetStatePropertyAll(
          TextStyle(
            fontSize: 11,
            letterSpacing: 0.8,
            color: cs.onSurfaceVariant,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: cs.surfaceContainerHigh,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: cs.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: cs.outline),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: cs.surfaceContainerHigh,
        side: BorderSide(color: cs.outlineVariant),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        labelStyle: TextStyle(color: cs.onSurface, fontSize: 13),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? cs.onPrimary : cs.secondary,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? cs.primary
              : cs.surfaceContainerHighest,
        ),
        trackOutlineColor: WidgetStatePropertyAll(cs.outlineVariant),
      ),
      dividerTheme: DividerThemeData(color: cs.outlineVariant),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: cs.surfaceContainerHighest,
        contentTextStyle: TextStyle(color: cs.onSurface),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}
