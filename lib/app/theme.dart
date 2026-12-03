/// Visual design: warm peach, coral and charcoal, white rounded cards.
library;

import 'package:material_ui/material_ui.dart';

class Palette {
  static const coral = Color(0xFFF0663A);
  static const coralSoft = Color(0xFFF79A74);
  static const peach = Color(0xFFFCE3D4);
  static const cream = Color(0xFFFBEEE3);
  static const charcoal = Color(0xFF3A2F3D);
  static const ink = Color(0xFF2A2230);
  static const muted = Color(0xFFA0979C);
  static const paper = Color(0xFFFFFAF6);
  static const success = Color(0xFF4CAF7A);

  /// Goal reached.
  static const gold = Color(0xFFE9B425);
  static const goldLight = Color(0xFFF8DC7E);

  /// Gold dark enough for text on light backgrounds.
  static const goldDeep = Color(0xFFC08A00);

  // Dark mode counterparts.
  static const nightBg = Color(0xFF1D1820);
  static const nightCard = Color(0xFF2A232E);
  static const nightPeach = Color(0xFF3B2C2C);
  static const nightMuted = Color(0xFF9C9198);
}

/// Extra colours the widgets need that ColorScheme doesn't cover well.
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.card,
    required this.softFill,
    required this.muted,
    required this.strong,
    required this.onStrong,
    required this.shadow,
    required this.track,
  });

  final Color card;
  final Color softFill;
  final Color muted;

  /// The deep charcoal used for highlight cards and primary dark buttons.
  final Color strong;
  final Color onStrong;
  final Color shadow;
  final Color track;

  static AppColors of(BuildContext context) => Theme.of(context).extension<AppColors>()!;

  @override
  AppColors copyWith() => this;

  @override
  AppColors lerp(AppColors? other, double t) => t < 0.5 ? this : (other ?? this);
}

const _font = 'Montserrat';

ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final colors = dark
      ? const AppColors(
          card: Palette.nightCard,
          softFill: Palette.nightPeach,
          muted: Palette.nightMuted,
          strong: Color(0xFFF3E7E0),
          onStrong: Palette.ink,
          shadow: Color(0x66000000),
          track: Color(0xFF3A3140),
        )
      : const AppColors(
          card: Colors.white,
          softFill: Palette.peach,
          muted: Palette.muted,
          strong: Palette.charcoal,
          onStrong: Colors.white,
          shadow: Color(0x1FE07A50),
          track: Palette.cream,
        );

  final scheme = ColorScheme.fromSeed(
    seedColor: Palette.coral,
    brightness: brightness,
  ).copyWith(
    primary: Palette.coral,
    onPrimary: Colors.white,
    surface: dark ? Palette.nightBg : Palette.paper,
    onSurface: dark ? const Color(0xFFF5ECE7) : Palette.ink,
    secondary: colors.strong,
    onSecondary: colors.onStrong,
    error: const Color(0xFFD64545),
  );

  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    fontFamily: _font,
    scaffoldBackgroundColor: scheme.surface,
    extensions: [colors],
  );

  final text = base.textTheme.apply(
    fontFamily: _font,
    bodyColor: scheme.onSurface,
    displayColor: scheme.onSurface,
  );

  return base.copyWith(
    textTheme: text.copyWith(
      headlineMedium: text.headlineMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.5),
      headlineSmall: text.headlineSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.3),
      titleLarge: text.titleLarge?.copyWith(fontWeight: FontWeight.w700),
      titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      bodyMedium: text.bodyMedium?.copyWith(height: 1.4),
      labelLarge: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      foregroundColor: scheme.onSurface,
      titleTextStyle: text.titleLarge?.copyWith(fontWeight: FontWeight.w700),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colors.softFill.withValues(alpha: dark ? 1 : 0.6),
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: Palette.coral, width: 1.5),
      ),
      labelStyle: TextStyle(color: colors.muted),
      floatingLabelStyle: const TextStyle(color: Palette.coral),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: colors.strong,
        foregroundColor: colors.onStrong,
        minimumSize: const Size.fromHeight(56),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        textStyle: const TextStyle(fontFamily: _font, fontWeight: FontWeight.w600, fontSize: 16),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: Palette.coral,
        textStyle: const TextStyle(fontFamily: _font, fontWeight: FontWeight.w600),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? Colors.white : colors.muted),
      trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? Palette.coral : colors.softFill),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: colors.strong,
      contentTextStyle: TextStyle(fontFamily: _font, color: colors.onStrong),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    dividerTheme: DividerThemeData(color: colors.track, thickness: 1),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: Palette.coral),
  );
}
