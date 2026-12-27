import 'package:flutter/material.dart';

/// Vaka's Nordic palette.
///
/// Mist and birch-paper surfaces, deep spruce ink, fjord blue for action, muted
/// pine for static presence and falu red — used sparingly — for motion.
class VakaPalette {
  VakaPalette._();

  static const Color mist = Color(0xFFF1F4F3);
  static const Color paper = Color(0xFFFBFCFB);
  static const Color paperMuted = Color(0xFFF5F8F7);

  static const Color ink = Color(0xFF122422);
  static const Color inkSoft = Color(0xFF556863);
  static const Color inkFaint = Color(0xFF85958F);

  static const Color hairline = Color(0xFFDCE4E1);
  static const Color hairlineStrong = Color(0xFFC3D0CC);

  static const Color fjord = Color(0xFF265D6E);
  static const Color fjordDeep = Color(0xFF1A434F);
  static const Color fjordWash = Color(0xFFE4EDEE);

  static const Color pine = Color(0xFF527868);
  static const Color pineWash = Color(0xFFE7EFEB);

  static const Color falu = Color(0xFFAF4A3C);
  static const Color faluWash = Color(0xFFF5E8E5);

  static const Color wheat = Color(0xFFA98145);
  static const Color wheatWash = Color(0xFFF4EDE1);

  static const Color white = Color(0xFFFFFFFF);
}

class VakaType {
  VakaType._();

  static const List<String> monoFallback = <String>[
    'SF Mono',
    'Menlo',
    'Roboto Mono',
    'Courier New',
    'Courier',
  ];

  static TextStyle mono({
    double size = 13,
    FontWeight weight = FontWeight.w500,
    Color color = VakaPalette.ink,
    double letterSpacing = 0.2,
  }) {
    return TextStyle(
      fontFamily: 'monospace',
      fontFamilyFallback: monoFallback,
      fontSize: size,
      fontWeight: weight,
      color: color,
      letterSpacing: letterSpacing,
      height: 1.15,
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
    );
  }
}

class VakaTheme {
  VakaTheme._();

  static ThemeData light() {
    const scheme = ColorScheme.light(
      primary: VakaPalette.fjord,
      onPrimary: VakaPalette.paper,
      secondary: VakaPalette.pine,
      onSecondary: VakaPalette.paper,
      tertiary: VakaPalette.falu,
      onTertiary: VakaPalette.paper,
      surface: VakaPalette.paper,
      onSurface: VakaPalette.ink,
      surfaceContainerHighest: VakaPalette.mist,
      outline: VakaPalette.hairlineStrong,
      outlineVariant: VakaPalette.hairline,
      error: VakaPalette.falu,
      onError: VakaPalette.paper,
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: scheme,
      scaffoldBackgroundColor: VakaPalette.mist,
      canvasColor: VakaPalette.mist,
      splashFactory: InkSparkle.splashFactory,
      visualDensity: VisualDensity.standard,
    );

    return base.copyWith(
      textTheme: base.textTheme
          .apply(bodyColor: VakaPalette.ink, displayColor: VakaPalette.ink)
          .copyWith(
            displayLarge: const TextStyle(
              fontSize: 44,
              fontWeight: FontWeight.w300,
              letterSpacing: -1.2,
              height: 1.02,
              color: VakaPalette.ink,
            ),
            displaySmall: const TextStyle(
              fontSize: 34,
              fontWeight: FontWeight.w300,
              letterSpacing: -0.7,
              height: 1.08,
              color: VakaPalette.ink,
            ),
            headlineMedium: const TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.5,
              height: 1.15,
              color: VakaPalette.ink,
            ),
            headlineSmall: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.3,
              height: 1.2,
              color: VakaPalette.ink,
            ),
            titleLarge: const TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.2,
              height: 1.25,
              color: VakaPalette.ink,
            ),
            titleMedium: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.1,
              height: 1.3,
              color: VakaPalette.ink,
            ),
            titleSmall: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              height: 1.3,
              color: VakaPalette.ink,
            ),
            bodyLarge: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w400,
              height: 1.45,
              color: VakaPalette.inkSoft,
            ),
            bodyMedium: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w400,
              height: 1.45,
              color: VakaPalette.inkSoft,
            ),
            bodySmall: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w400,
              height: 1.4,
              color: VakaPalette.inkSoft,
            ),
            labelLarge: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.1,
              height: 1.2,
            ),
            labelMedium: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
              height: 1.2,
            ),
            labelSmall: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.4,
              height: 1.2,
              color: VakaPalette.inkFaint,
            ),
          ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: VakaPalette.ink,
      ),
      dividerTheme: const DividerThemeData(
        color: VakaPalette.hairline,
        thickness: 1,
        space: 1,
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: VakaPalette.fjord,
        inactiveTrackColor: VakaPalette.hairline,
        disabledActiveTrackColor: VakaPalette.hairlineStrong,
        disabledInactiveTrackColor: VakaPalette.hairline,
        trackHeight: 3,
        thumbColor: VakaPalette.fjord,
        overlayColor: VakaPalette.fjord.withValues(alpha: 0.12),
        thumbShape: const RoundSliderThumbShape(
          enabledThumbRadius: 8,
          elevation: 0,
          pressedElevation: 0,
        ),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
        tickMarkShape: SliderTickMarkShape.noTickMark,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return VakaPalette.paper;
          }
          return VakaPalette.inkFaint;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return VakaPalette.fjord;
          }
          return VakaPalette.hairline;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return VakaPalette.fjord;
          }
          return VakaPalette.hairlineStrong;
        }),
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: VakaPalette.paperMuted,
        hintStyle: const TextStyle(color: VakaPalette.inkFaint),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 13,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: VakaPalette.hairline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: VakaPalette.fjord, width: 1.4),
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: VakaPalette.hairline),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: VakaPalette.ink,
        contentTextStyle: const TextStyle(
          color: VakaPalette.paper,
          fontSize: 14,
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      textSelectionTheme: const TextSelectionThemeData(
        cursorColor: VakaPalette.fjord,
        selectionColor: VakaPalette.fjordWash,
        selectionHandleColor: VakaPalette.fjord,
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: VakaPalette.fjord,
        linearTrackColor: VakaPalette.hairline,
        linearMinHeight: 3,
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: VakaPalette.paper,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
    );
  }
}
