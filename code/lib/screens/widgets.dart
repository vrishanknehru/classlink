import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../api/models.dart';
import '../theme.dart';
import '../util/attendance_band.dart';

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
        children: [
          if (loading) const CircularProgressIndicator(),
          if (icon != null) Icon(icon, size: 48),
          const SizedBox(height: 16),
          Text(message, textAlign: TextAlign.center),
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
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Container(
        constraints: const BoxConstraints(minWidth: 52),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          formatPercent(pct),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
            color: fg,
            fontWeight: FontWeight.w600,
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

/// Held, attended and percentage side by side.
class StatRow extends StatelessWidget {
  final AttendanceStats stats;
  const StatRow(this.stats, {super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final band = bandFor(stats.pct);
    final pctColor = band == AttendanceBand.none
        ? null
        : BandColors.resolve(context).colorsFor(context, band).$2;
    Widget cell(String value, String label, {Color? color}) => Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: theme.textTheme.headlineSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(label, style: theme.textTheme.bodySmall),
        ],
      ),
    );
    return Row(
      children: [
        cell('${stats.held}', 'Classes held'),
        cell('${stats.attended}', 'Attended'),
        cell(formatPercent(stats.pct), 'Attendance', color: pctColor),
      ],
    );
  }
}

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
