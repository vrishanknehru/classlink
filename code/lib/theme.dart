import 'package:material_ui/material_ui.dart';

import 'util/attendance_band.dart';

const _seed = Color(0xFF2F4A8A);

ThemeData buildTheme(Brightness brightness) {
  final scheme = ColorScheme.fromSeed(seedColor: _seed, brightness: brightness);
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    extensions: [BandColors.of(brightness)],
    appBarTheme: AppBarTheme(
      centerTitle: false,
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 1,
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    listTileTheme: const ListTileThemeData(
      contentPadding: EdgeInsets.symmetric(horizontal: 16),
      minVerticalPadding: 10,
    ),
    inputDecorationTheme: const InputDecorationTheme(
      border: OutlineInputBorder(),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size(64, 48)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: const Size(64, 48)),
    ),
  );
}

/// Colours for the attendance bands, readable in light and dark themes.
@immutable
class BandColors extends ThemeExtension<BandColors> {
  final Color shortage;
  final Color onShortage;
  final Color warning;
  final Color onWarning;
  final Color ok;
  final Color onOk;

  const BandColors({
    required this.shortage,
    required this.onShortage,
    required this.warning,
    required this.onWarning,
    required this.ok,
    required this.onOk,
  });

  factory BandColors.of(Brightness b) => b == Brightness.light
      ? const BandColors(
          shortage: Color(0xFFFADBD8),
          onShortage: Color(0xFFB3261E),
          warning: Color(0xFFFFEDB8),
          onWarning: Color(0xFF7A5300),
          ok: Color(0xFFD7EFDD),
          onOk: Color(0xFF1E6B34),
        )
      : const BandColors(
          shortage: Color(0xFF5C1D18),
          onShortage: Color(0xFFFFB4AB),
          warning: Color(0xFF4D3900),
          onWarning: Color(0xFFFFD873),
          ok: Color(0xFF173A22),
          onOk: Color(0xFF9AD8A8),
        );

  static BandColors resolve(BuildContext context) =>
      Theme.of(context).extension<BandColors>() ??
      BandColors.of(Theme.of(context).brightness);

  /// Background and foreground for a band. Null colours for [AttendanceBand.none].
  (Color, Color) colorsFor(BuildContext context, AttendanceBand band) {
    final scheme = Theme.of(context).colorScheme;
    return switch (band) {
      AttendanceBand.shortage => (shortage, onShortage),
      AttendanceBand.warning => (warning, onWarning),
      AttendanceBand.ok => (ok, onOk),
      AttendanceBand.none => (
        scheme.surfaceContainerHighest,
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
