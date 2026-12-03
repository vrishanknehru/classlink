import 'package:material_ui/material_ui.dart';

import '../api/models.dart';
import '../theme.dart';
import '../util/attendance_band.dart';
import 'teacher_student_screen.dart' show HistoryTile;
import 'widgets.dart';

/// The student's own attendance in one classroom.
class StudentClassroomScreen extends StatelessWidget {
  final ClassroomAttendance attendance;
  const StudentClassroomScreen({super.key, required this.attendance});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final stats = attendance.stats;
    final band = bandFor(stats.pct);
    final note = requirementNote(stats, self: true);
    final (bg, fg) = BandColors.resolve(context).colorsFor(context, band);
    return Scaffold(
      appBar: AppBar(title: Text(attendance.classroomName)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: StatRow(stats),
            ),
          ),
          if (note != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Icon(
                    band == AttendanceBand.shortage
                        ? Icons.warning_amber_rounded
                        : Icons.info_outline,
                    color: fg,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      band == AttendanceBand.shortage
                          ? 'Below the ${requiredPercent.toInt()}% '
                                'requirement. $note'
                          : note,
                      style: TextStyle(color: fg),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 20),
          Text('Sessions', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          if (attendance.history.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('No classes held since you joined.'),
            )
          else
            Card(
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (final (i, h) in attendance.history.indexed) ...[
                    if (i > 0) const Divider(height: 1),
                    HistoryTile(row: h),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}
