import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../api/models.dart';
import '../theme.dart';
import '../util/attendance_band.dart';
import 'brand.dart';

void showSnack(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

class ErrorText extends StatelessWidget {
  final String message;
  const ErrorText(this.message, {super.key});

  @override
  Widget build(BuildContext context) => Text(
    message,
    style: TextStyle(color: Theme.of(context).colorScheme.error),
  );
}

/// Full screen message with an optional action, for loading and errors.
class CenteredMessage extends StatelessWidget {
  final IconData? icon;
  final String message;
  final List<Widget> actions;
  final bool loading;

  const CenteredMessage({
    super.key,
    this.icon,
    required this.message,
    this.actions = const [],
    this.loading = false,
  });

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: loading
            ? [Loader(caption: message), ...actions]
            : [
                if (icon != null)
                  Icon(
                    icon,
                    size: 40,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                const SizedBox(height: 16),
                FadeIn(child: Text(message, textAlign: TextAlign.center)),
                const SizedBox(height: 16),
                ...actions,
              ],
      ),
    ),
  );
}

/// A small pill with the attendance percentage in its band colour.
class AttendanceBadge extends StatelessWidget {
  final double? pct;
  const AttendanceBadge(this.pct, {super.key});

  @override
  Widget build(BuildContext context) {
    final band = bandFor(pct);
    final (bg, fg) = BandColors.resolve(context).colorsFor(context, band);
    final label = switch (band) {
      AttendanceBand.none => 'No classes held yet',
      AttendanceBand.shortage =>
        'Attendance ${formatPercent(pct)}, below the ${requiredPercent.toInt()} percent requirement',
      AttendanceBand.warning =>
        'Attendance ${formatPercent(pct)}, close to the ${requiredPercent.toInt()} percent requirement',
      AttendanceBand.ok => 'Attendance ${formatPercent(pct)}',
    };
    final neutral = band == AttendanceBand.ok || band == AttendanceBand.none;
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Container(
        constraints: const BoxConstraints(minWidth: 56),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(8),
          border: neutral
              ? Border.all(color: Theme.of(context).colorScheme.outlineVariant)
              : null,
        ),
        child: Text(
          formatPercent(pct),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
            color: fg,
            fontWeight: FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

/// Text style for a student's name: red when below the requirement.
TextStyle? nameStyle(BuildContext context, double? pct, {TextStyle? base}) {
  final style = base ?? Theme.of(context).textTheme.bodyLarge;
  if (bandFor(pct) != AttendanceBand.shortage) return style;
  return style?.copyWith(
    color: BandColors.resolve(context).onShortage,
    fontWeight: FontWeight.w600,
  );
}

/// The percentage as a large thin figure, with held and attended beneath.
/// The figure takes a band colour only for the 75% warnings.
class StatRow extends StatelessWidget {
  final AttendanceStats stats;
  final String label;
  const StatRow(this.stats, {super.key, this.label = 'Attendance'});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final band = bandFor(stats.pct);
    final warn =
        band == AttendanceBand.shortage || band == AttendanceBand.warning;
    final pctColor = warn
        ? BandColors.resolve(context).colorsFor(context, band).$2
        : null;
    Widget cell(String value, String label) => Expanded(
      child: Column(
        children: [
          CountUp(
            value: double.tryParse(value) ?? 0,
            format: (v) => v.round().toString(),
            style: theme.textTheme.titleLarge?.copyWith(
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          SectionLabel(label, padding: EdgeInsets.zero),
        ],
      ),
    );
    return Column(
      children: [
        BigFigure(
          value: formatPercent(stats.pct),
          countTo: stats.pct,
          format: (v) => formatPercent(v.roundToDouble()),
          label: label,
          color: pctColor,
        ),
        const SizedBox(height: 20),
        const Divider(),
        const SizedBox(height: 16),
        Row(
          children: [
            cell('${stats.held}', 'Held'),
            cell('${stats.attended}', 'Attended'),
            cell('${stats.held - stats.attended}', 'Missed'),
          ],
        ),
      ],
    );
  }
}

/// Small uppercase grey label above a group, with an optional action.
class SectionLabel extends StatelessWidget {
  final String text;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;
  const SectionLabel(
    this.text, {
    super.key,
    this.trailing,
    this.padding = const EdgeInsets.fromLTRB(4, 24, 4, 10),
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = Text(
      text.toUpperCase(),
      style: theme.textTheme.labelSmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
        letterSpacing: 1.4,
        fontWeight: FontWeight.w500,
      ),
    );
    return Padding(
      padding: padding,
      child: trailing == null
          ? label
          : Row(children: [label, const Spacer(), trailing!]),
    );
  }
}

/// Large light page title with an optional grey line under it.
class PageTitle extends StatelessWidget {
  final String title;
  final String? subtitle;
  const PageTitle(this.title, {super.key, this.subtitle});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FadeIn(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: theme.textTheme.headlineLarge?.copyWith(height: 1.15),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 4),
              Text(
                subtitle!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A huge thin centred number with a small label under it.
class BigFigure extends StatelessWidget {
  final String value;
  final String label;
  final Color? color;

  /// When set, the figure counts up from 0 to this number on first show,
  /// rendered with [format]. The final frame shows [value].
  final double? countTo;
  final String Function(double)? format;
  const BigFigure({
    super.key,
    required this.value,
    required this.label,
    this.color,
    this.countTo,
    this.format,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: '$label $value',
      excludeSemantics: true,
      child: Column(
        children: [
          Builder(
            builder: (context) {
              final style = theme.textTheme.displayLarge?.copyWith(
                fontWeight: FontWeight.w300,
                fontSize: 64,
                letterSpacing: -2,
                height: 1.05,
                color: color,
                fontFeatures: const [FontFeature.tabularFigures()],
              );
              final target = countTo;
              if (target == null || format == null) {
                return Text(value, style: style);
              }
              return CountUp(
                value: target,
                format: (v) => v >= target ? value : format!(v),
                style: style,
              );
            },
          ),
          const SizedBox(height: 6),
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// The app mark and name, for the home screen app bars.
class BrandTitle extends StatelessWidget {
  const BrandTitle({super.key});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const ClassLinkTile(size: 28),
        const SizedBox(width: 10),
        TypeIn(
          'ClassLink',
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

/// Square bordered icon button for app bars, as in the reference design.
class SquareIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  const SquareIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, size: 20),
        style: IconButton.styleFrom(
          fixedSize: const Size(44, 44),
          backgroundColor: scheme.surfaceContainerLowest,
          foregroundColor: scheme.onSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: scheme.outlineVariant),
          ),
        ),
      ),
    );
  }
}

/// A small status dot: solid ink when on, outline grey when off.
class StatusDot extends StatelessWidget {
  final bool on;
  const StatusDot({super.key, required this.on});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: on ? scheme.onSurface : scheme.outline,
      ),
    );
  }
}

/// Present / not present icon in ink and grey.
Widget presenceIcon(BuildContext context, bool present) => Icon(
  present ? Icons.check_circle : Icons.radio_button_unchecked,
  color: present
      ? Theme.of(context).colorScheme.onSurface
      : Theme.of(context).colorScheme.outline,
  semanticLabel: present ? 'Present' : 'Not present',
);

/// One line under the stats: what the student needs to do, if anything.
String? requirementNote(AttendanceStats s, {bool self = false}) {
  if (s.held == 0) return null;
  final who = self ? 'You need' : 'Needs';
  switch (bandFor(s.pct)) {
    case AttendanceBand.shortage:
      final n = classesNeeded(held: s.held, attended: s.attended);
      return '$who to attend the next $n ${n == 1 ? 'class' : 'classes'} '
          'in a row to reach ${requiredPercent.toInt()}%.';
    case AttendanceBand.warning:
      final n = classesCanMiss(held: s.held, attended: s.attended);
      return n == 0
          ? 'Missing the next class drops below ${requiredPercent.toInt()}%.'
          : 'Can miss $n more before dropping below ${requiredPercent.toInt()}%.';
    case AttendanceBand.ok:
    case AttendanceBand.none:
      return null;
  }
}

/// "Direct", "Relay via Ada" or "Manual: reason" for a present or corrected mark.
String markedVia({
  required String? status,
  required String? source,
  required int relayHop,
  String? relayedByName,
  String? correctionReason,
}) {
  if (status == null || source == null) return '';
  if (source == 'manual_correction') {
    return correctionReason == null ? 'Manual' : 'Manual: $correctionReason';
  }
  if (relayHop > 0) {
    return relayedByName == null ? 'Relay' : 'Relay via $relayedByName';
  }
  return 'Direct';
}

/// "Fingerprint or face", "Screen lock" or "Not verified" for an auth method.
String authMethodLabel(String? method) => switch (method) {
  'biometric' => 'Fingerprint or face',
  'device_credential' => 'Screen lock',
  'none' => 'Not verified (dev build)',
  _ => '',
};

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// "4 Dec, 09:30" in the phone's local time.
String formatWhen(BuildContext context, DateTime utc) {
  final t = utc.toLocal();
  final time = TimeOfDay.fromDateTime(t).format(context);
  return '${t.day} ${_months[t.month - 1]}, $time';
}

const xlsxMimeType =
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

/// Save workbook bytes from the server to a temp file and open the share sheet.
Future<void> shareXlsx(
  Uint8List bytes,
  String baseName, {
  String? subject,
}) async {
  final dir = await getTemporaryDirectory();
  final safe = baseName.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_');
  final stamp = DateTime.now().toIso8601String().substring(0, 10);
  final file = File('${dir.path}/attendance_${safe}_$stamp.xlsx');
  await file.writeAsBytes(bytes, flush: true);
  await Share.shareXFiles([
    XFile(file.path, mimeType: xlsxMimeType),
  ], subject: subject);
}

/// Writes evaluation CSV text to a temporary file and opens the share sheet.
Future<void> shareCsv(String csv, String baseName, {String? subject}) async {
  final dir = await getTemporaryDirectory();
  final stamp = DateTime.now()
      .toUtc()
      .toIso8601String()
      .replaceAll(RegExp(r'[^0-9T]'), '')
      .substring(0, 15);
  final file = File('${dir.path}/${baseName}_$stamp.csv');
  await file.writeAsString(csv, flush: true);
  await Share.shareXFiles([
    XFile(file.path, mimeType: 'text/csv'),
  ], subject: subject);
}
