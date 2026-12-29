import 'package:flutter/material.dart';

/// Clean Minimalist design tokens inspired by Notion & Raycast:
/// Light-first with crisp hairline borders, soft surfaces, generous spacing,
/// and a balanced Dark mode counterpart.
@immutable
class DbDeckColors extends ThemeExtension<DbDeckColors> {
  const DbDeckColors({
    required this.canvas,
    required this.surface,
    required this.surfaceSubtle,
    required this.surfaceElevated,
    required this.border,
    required this.borderStrong,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.accent,
    required this.accentSoft,
    required this.success,
    required this.successSoft,
    required this.warning,
    required this.warningSoft,
    required this.danger,
    required this.dangerSoft,
    required this.editorBg,
    required this.nullBadgeBg,
    required this.nullBadgeText,
  });

  final Color canvas;
  final Color surface;
  final Color surfaceSubtle;
  final Color surfaceElevated;
  final Color border;
  final Color borderStrong;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color accent;
  final Color accentSoft;
  final Color success;
  final Color successSoft;
  final Color warning;
  final Color warningSoft;
  final Color danger;
  final Color dangerSoft;
  final Color editorBg;
  final Color nullBadgeBg;
  final Color nullBadgeText;

  static const light = DbDeckColors(
    canvas: Color(0xFFF7F8FA),
    surface: Color(0xFFFFFFFF),
    surfaceSubtle: Color(0xFFF1F3F6),
    surfaceElevated: Color(0xFFFFFFFF),
    border: Color(0xFFE6E8EE),
    borderStrong: Color(0xFFD0D5DD),
    textPrimary: Color(0xFF14171F),
    textSecondary: Color(0xFF4B5565),
    textMuted: Color(0xFF8A94A6),
    accent: Color(0xFF2563EB),
    accentSoft: Color(0xFFEFF4FF),
    success: Color(0xFF15803D),
    successSoft: Color(0xFFECFDF3),
    warning: Color(0xFFB45309),
    warningSoft: Color(0xFFFFFBEB),
    danger: Color(0xFFDC2626),
    dangerSoft: Color(0xFFFEF2F2),
    editorBg: Color(0xFFFCFCFD),
    nullBadgeBg: Color(0xFFF2F4F7),
    nullBadgeText: Color(0xFF98A2B3),
  );

  static const dark = DbDeckColors(
    canvas: Color(0xFF101216),
    surface: Color(0xFF161920),
    surfaceSubtle: Color(0xFF1E222B),
    surfaceElevated: Color(0xFF232833),
    border: Color(0xFF282E3A),
    borderStrong: Color(0xFF394150),
    textPrimary: Color(0xFFF3F4F6),
    textSecondary: Color(0xFFB3BCCB),
    textMuted: Color(0xFF778296),
    accent: Color(0xFF60A5FA),
    accentSoft: Color(0xFF1A2842),
    success: Color(0xFF4ADE80),
    successSoft: Color(0xFF122B1E),
    warning: Color(0xFFFBBF24),
    warningSoft: Color(0xFF2F2310),
    danger: Color(0xFFF87171),
    dangerSoft: Color(0xFF311618),
    editorBg: Color(0xFF13161C),
    nullBadgeBg: Color(0xFF252A35),
    nullBadgeText: Color(0xFF7D8799),
  );

  @override
  DbDeckColors copyWith({
    Color? canvas,
    Color? surface,
    Color? surfaceSubtle,
    Color? surfaceElevated,
    Color? border,
    Color? borderStrong,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? accent,
    Color? accentSoft,
    Color? success,
    Color? successSoft,
    Color? warning,
    Color? warningSoft,
    Color? danger,
    Color? dangerSoft,
    Color? editorBg,
    Color? nullBadgeBg,
    Color? nullBadgeText,
  }) {
    return DbDeckColors(
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      surfaceSubtle: surfaceSubtle ?? this.surfaceSubtle,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      border: border ?? this.border,
      borderStrong: borderStrong ?? this.borderStrong,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      accent: accent ?? this.accent,
      accentSoft: accentSoft ?? this.accentSoft,
      success: success ?? this.success,
      successSoft: successSoft ?? this.successSoft,
      warning: warning ?? this.warning,
      warningSoft: warningSoft ?? this.warningSoft,
      danger: danger ?? this.danger,
      dangerSoft: dangerSoft ?? this.dangerSoft,
      editorBg: editorBg ?? this.editorBg,
      nullBadgeBg: nullBadgeBg ?? this.nullBadgeBg,
      nullBadgeText: nullBadgeText ?? this.nullBadgeText,
    );
  }

  @override
  DbDeckColors lerp(ThemeExtension<DbDeckColors>? other, double t) {
    if (other is! DbDeckColors) return this;
    return DbDeckColors(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceSubtle: Color.lerp(surfaceSubtle, other.surfaceSubtle, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      success: Color.lerp(success, other.success, t)!,
      successSoft: Color.lerp(successSoft, other.successSoft, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningSoft: Color.lerp(warningSoft, other.warningSoft, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      dangerSoft: Color.lerp(dangerSoft, other.dangerSoft, t)!,
      editorBg: Color.lerp(editorBg, other.editorBg, t)!,
      nullBadgeBg: Color.lerp(nullBadgeBg, other.nullBadgeBg, t)!,
      nullBadgeText: Color.lerp(nullBadgeText, other.nullBadgeText, t)!,
    );
  }
}

class DbDeckTheme {
  static const String uiFontFamily = 'Roboto';
  static const String monoFontFamily = 'monospace';

  static ThemeData light() => _build(Brightness.light, DbDeckColors.light);
  static ThemeData dark() => _build(Brightness.dark, DbDeckColors.dark);

  static ThemeData _build(Brightness brightness, DbDeckColors colors) {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: colors.accent,
      brightness: brightness,
      surface: colors.surface,
    ).copyWith(
      primary: colors.accent,
      onPrimary: Colors.white,
      surface: colors.surface,
      onSurface: colors.textPrimary,
      onSurfaceVariant: colors.textSecondary,
      outline: colors.borderStrong,
      error: colors.danger,
    );

    final baseTextTheme =
        (brightness == Brightness.dark
                ? Typography.material2021().white
                : Typography.material2021().black)
            .apply(
              fontFamily: uiFontFamily,
              bodyColor: colors.textPrimary,
              displayColor: colors.textPrimary,
            );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: uiFontFamily,
      textTheme: baseTextTheme,
      primaryTextTheme: baseTextTheme,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: colors.canvas,
      dividerColor: colors.border,
      iconTheme: IconThemeData(color: colors.textSecondary),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: colors.textSecondary),
      ),
      extensions: [colors],
      appBarTheme: AppBarTheme(
        backgroundColor: colors.surface,
        foregroundColor: colors.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardThemeData(
        color: colors.surface,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: colors.border),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.surfaceSubtle,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: colors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: colors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: colors.accent, width: 1.5),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: colors.accent,
          foregroundColor: Colors.white,
          minimumSize: const Size(44, 40),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: const TextStyle(
            fontFamily: uiFontFamily,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: colors.textPrimary,
          side: BorderSide(color: colors.borderStrong),
          minimumSize: const Size(44, 40),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: const TextStyle(
            fontFamily: uiFontFamily,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: colors.textSecondary,
          minimumSize: const Size(40, 38),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
          textStyle: const TextStyle(
            fontFamily: uiFontFamily,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          textStyle: const WidgetStatePropertyAll(
            TextStyle(
              fontFamily: uiFontFamily,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return colors.accent;
            }
            return colors.textSecondary;
          }),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return colors.accentSoft;
            }
            return colors.surface;
          }),
          side: WidgetStatePropertyAll(BorderSide(color: colors.borderStrong)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }
}

extension DbDeckThemeX on BuildContext {
  DbDeckColors get deckColors =>
      Theme.of(this).extension<DbDeckColors>() ?? DbDeckColors.light;
}
