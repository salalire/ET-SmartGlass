import 'package:material_ui/material_ui.dart';

/// Central theme for ET-SmartGlass.
/// Designed for accessibility: high contrast, large text, clear focus indicators.
class AppTheme {
  AppTheme._();

  // Standard dark brand colours
  static const Color primaryColor = Color(0xFF1565C0); // deep blue
  static const Color secondaryColor = Color(0xFF00897B); // teal
  static const Color errorColor = Color(0xFFD32F2F);
  static const Color backgroundDark = Color(0xFF121212);
  static const Color surfaceDark = Color(0xFF1E1E1E);
  static const Color onSurfaceDark = Color(0xFFE0E0E0);

  // High-contrast mode colours
  static const Color highContrastPrimary = Color(
    0xFFFFD54F,
  ); // high-visibility amber
  static const Color highContrastSecondary = Color(0xFF4FC3F7); // cyan
  static const Color highContrastError = Color(0xFFFF6E6E);
  static const Color highContrastBackground = Color(0xFF000000);
  static const Color highContrastSurface = Color(0xFF0A0A0A);
  static const Color highContrastOnSurface = Color(0xFFFFFFFF);

  static ThemeData themeFor({required bool highContrast}) =>
      highContrast ? highContrastDarkTheme : darkTheme;

  static ThemeData get darkTheme => _buildTheme(
    primary: primaryColor,
    onPrimary: Colors.white,
    secondary: secondaryColor,
    error: errorColor,
    background: backgroundDark,
    surface: surfaceDark,
    onSurface: onSurfaceDark,
    borderSide: BorderSide.none,
  );

  static ThemeData get highContrastDarkTheme => _buildTheme(
    primary: highContrastPrimary,
    onPrimary: Colors.black,
    secondary: highContrastSecondary,
    error: highContrastError,
    background: highContrastBackground,
    surface: highContrastSurface,
    onSurface: highContrastOnSurface,
    borderSide: const BorderSide(color: highContrastOnSurface, width: 2),
  );

  static ThemeData _buildTheme({
    required Color primary,
    required Color onPrimary,
    required Color secondary,
    required Color error,
    required Color background,
    required Color surface,
    required Color onSurface,
    required BorderSide borderSide,
  }) {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: ColorScheme.dark(
        primary: primary,
        onPrimary: onPrimary,
        secondary: secondary,
        error: error,
        surface: surface,
        onSurface: onSurface,
      ),
      scaffoldBackgroundColor: background,

      // Large, readable text throughout
      textTheme: TextTheme(
        displayLarge: TextStyle(
          fontSize: 32,
          fontWeight: FontWeight.bold,
          color: onSurface,
        ),
        displayMedium: TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.bold,
          color: onSurface,
        ),
        headlineMedium: TextStyle(
          fontSize: 24,
          fontWeight: FontWeight.w600,
          color: onSurface,
        ),
        titleLarge: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w600,
          color: onSurface,
        ),
        bodyLarge: TextStyle(fontSize: 18, color: onSurface),
        bodyMedium: TextStyle(fontSize: 16, color: onSurface),
        labelLarge: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: onSurface,
        ),
      ),

      // Large touch targets (minimum 48x48 dp per accessibility guidelines)
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          minimumSize: const Size(double.infinity, 64),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          side: borderSide,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),

      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(double.infinity, 56),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          side: borderSide == BorderSide.none
              ? BorderSide(color: onSurface.withValues(alpha: 0.5))
              : borderSide,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),

      appBarTheme: AppBarTheme(
        backgroundColor: surface,
        foregroundColor: onSurface,
        titleTextStyle: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w600,
          color: onSurface,
        ),
        elevation: 0,
      ),

      cardTheme: CardThemeData(
        color: surface,
        elevation: 2,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: borderSide,
        ),
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      ),

      iconTheme: IconThemeData(size: 32, color: onSurface),
      focusColor: primary,
    );
  }
}
