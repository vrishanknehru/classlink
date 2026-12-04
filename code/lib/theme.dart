import 'package:material_ui/material_ui.dart';

import 'util/attendance_band.dart';

/// Monochrome theme: grey canvas, white tiles, black actions. Colour is kept
/// for one job only, the attendance warnings (red below 75%, amber 75–79%).
ThemeData buildTheme(Brightness brightness) {
  final light = brightness == Brightness.light;
  final ink = light ? const Color(0xFF111111) : const Color(0xFFF2F2F2);
  final paper = light ? const Color(0xFFFFFFFF) : const Color(0xFF000000);
  final scheme = ColorScheme(
    brightness: brightness,
    primary: ink,
    onPrimary: paper,
    primaryContainer: light ? const Color(0xFFE4E4E4) : const Color(0xFF2A2A2A),
    onPrimaryContainer: ink,
    secondary: ink,
    onSecondary: paper,
    secondaryContainer: light
        ? const Color(0xFFE4E4E4)
        : const Color(0xFF2A2A2A),
    onSecondaryContainer: ink,
    tertiary: ink,
    onTertiary: paper,
    error: light ? const Color(0xFFC62828) : const Color(0xFFFF8A80),
    onError: paper,
    surface: light ? const Color(0xFFF1F1F1) : const Color(0xFF0D0D0D),
    onSurface: ink,
    onSurfaceVariant: light ? const Color(0xFF6E6E6E) : const Color(0xFF9E9E9E),
    surfaceContainerLowest: light
        ? const Color(0xFFFFFFFF)
        : const Color(0xFF161616),
    surfaceContainerLow: light
        ? const Color(0xFFF8F8F8)
        : const Color(0xFF1A1A1A),
    surfaceContainer: light ? const Color(0xFFEDEDED) : const Color(0xFF1F1F1F),
    surfaceContainerHigh: light
        ? const Color(0xFFE7E7E7)
        : const Color(0xFF252525),
    surfaceContainerHighest: light
        ? const Color(0xFFE0E0E0)
        : const Color(0xFF2C2C2C),
    outline: light ? const Color(0xFF9A9A9A) : const Color(0xFF6A6A6A),
    outlineVariant: light ? const Color(0xFFE2E2E2) : const Color(0xFF2A2A2A),
    inverseSurface: ink,
    onInverseSurface: paper,
    surfaceTint: Colors.transparent,
  );

  final base = ThemeData(
    brightness: brightness,
    useMaterial3: true,
    fontFamily: 'Outfit',
  ).textTheme;
  final text = base
      .copyWith(
        displayLarge: base.displayLarge?.copyWith(fontWeight: FontWeight.w300),
        displayMedium: base.displayMedium?.copyWith(
          fontWeight: FontWeight.w300,
          letterSpacing: -1,
        ),
        displaySmall: base.displaySmall?.copyWith(
          fontWeight: FontWeight.w300,
          letterSpacing: -0.5,
        ),
        headlineLarge: base.headlineLarge?.copyWith(
          fontWeight: FontWeight.w300,
        ),
        headlineMedium: base.headlineMedium?.copyWith(
          fontWeight: FontWeight.w300,
          letterSpacing: -0.5,
        ),
        headlineSmall: base.headlineSmall?.copyWith(
          fontWeight: FontWeight.w400,
        ),
        titleLarge: base.titleLarge?.copyWith(fontWeight: FontWeight.w400),
        titleMedium: base.titleMedium?.copyWith(fontWeight: FontWeight.w500),
        labelLarge: base.labelLarge?.copyWith(fontWeight: FontWeight.w500),
      )
      .apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface);

  final tile = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(14),
    side: BorderSide(color: scheme.outlineVariant),
  );
  final control = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(12),
  );

  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    fontFamily: 'Outfit',
    textTheme: text,
    scaffoldBackgroundColor: scheme.surface,
    extensions: [BandColors.of(brightness)],
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: AppBarTheme(
      centerTitle: false,
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: 64,
      titleSpacing: 20,
      titleTextStyle: text.titleLarge,
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: scheme.surfaceContainerLowest,
      shape: tile,
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      space: 1,
      thickness: 1,
    ),
    listTileTheme: ListTileThemeData(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      minVerticalPadding: 12,
      iconColor: scheme.onSurface,
      titleTextStyle: text.bodyLarge,
      subtitleTextStyle: text.bodySmall?.copyWith(
        color: scheme.onSurfaceVariant,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerLowest,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.onSurface, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 52),
        shape: control,
        textStyle: text.labelLarge?.copyWith(fontSize: 15),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 52),
        shape: control,
        foregroundColor: scheme.onSurface,
        side: BorderSide(color: scheme.outlineVariant),
        backgroundColor: scheme.surfaceContainerLowest,
        textStyle: text.labelLarge?.copyWith(fontSize: 15),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: scheme.onSurface,
        minimumSize: const Size(48, 44),
        shape: control,
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: scheme.primary,
      foregroundColor: scheme.onPrimary,
      elevation: 0,
      focusElevation: 0,
      hoverElevation: 0,
      highlightElevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: scheme.onSurface,
      unselectedLabelColor: scheme.onSurfaceVariant,
      labelStyle: text.labelLarge?.copyWith(fontSize: 15),
      unselectedLabelStyle: text.labelLarge?.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w400,
      ),
      indicatorSize: TabBarIndicatorSize.label,
      indicator: UnderlineTabIndicator(
        borderSide: BorderSide(color: scheme.onSurface, width: 1.5),
      ),
      dividerColor: Colors.transparent,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        selectedBackgroundColor: scheme.primary,
        selectedForegroundColor: scheme.onPrimary,
        side: BorderSide(color: scheme.outlineVariant),
        shape: control,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: scheme.inverseSurface,
      contentTextStyle: text.bodyMedium?.copyWith(
        color: scheme.onInverseSurface,
      ),
      shape: control,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      shape: tile,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.onSurface,
      linearTrackColor: scheme.surfaceContainerHighest,
    ),
  );
}

/// Colours for the attendance bands. Only shortage and warning carry colour;
/// a healthy percentage is shown in plain ink.
@immutable
class BandColors extends ThemeExtension<BandColors> {
  final Color shortage;
  final Color onShortage;
  final Color warning;
  final Color onWarning;

  const BandColors({
    required this.shortage,
    required this.onShortage,
    required this.warning,
    required this.onWarning,
  });

  factory BandColors.of(Brightness b) => b == Brightness.light
      ? const BandColors(
          shortage: Color(0xFFFBE3E1),
          onShortage: Color(0xFFB3261E),
          warning: Color(0xFFFFF0C7),
          onWarning: Color(0xFF7A5300),
        )
      : const BandColors(
          shortage: Color(0xFF4A1A16),
          onShortage: Color(0xFFFFB4AB),
          warning: Color(0xFF3F3000),
          onWarning: Color(0xFFFFD873),
        );

  static BandColors resolve(BuildContext context) =>
      Theme.of(context).extension<BandColors>() ??
      BandColors.of(Theme.of(context).brightness);

  /// Background and foreground for a band.
  (Color, Color) colorsFor(BuildContext context, AttendanceBand band) {
    final scheme = Theme.of(context).colorScheme;
    return switch (band) {
      AttendanceBand.shortage => (shortage, onShortage),
      AttendanceBand.warning => (warning, onWarning),
      AttendanceBand.ok => (scheme.surfaceContainerLowest, scheme.onSurface),
      AttendanceBand.none => (
        scheme.surfaceContainerLowest,
        scheme.onSurfaceVariant,
      ),
    };
  }

  @override
  BandColors copyWith() => this;

  @override
  BandColors lerp(BandColors? other, double t) =>
      t < 0.5 || other == null ? this : other;
}
