import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../api/models.dart';
import '../app_services.dart';
import 'correction_sheet.dart';
import 'widgets.dart';

/// A student's attendance in one classroom, with every held session.
/// Tapping a session corrects the mark.
class TeacherStudentScreen extends StatefulWidget {
  final Classroom classroom;
  final StudentStats student;
  const TeacherStudentScreen({
    super.key,
    required this.classroom,
    required this.student,
  });

  @override
  State<TeacherStudentScreen> createState() => _TeacherStudentScreenState();
}

class _TeacherStudentScreenState extends State<TeacherStudentScreen> {
  Future<StudentReport>? _report;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _report ??= _fetch();
  }

  Future<StudentReport> _fetch() =>
      AppScope.of(context).api
          .studentReport(widget.classroom.id, widget.student.studentId);

  Future<void> _reload() async {
    final next = _fetch();
    setState(() {
      _report = next;
    });
    await next.catchError((_) => _empty);
  }

  StudentReport get _empty =>
      StudentReport(student: widget.student, history: const []);

  Future<void> _correct(HistoryRow h) async {
    final result = await showCorrectionSheet(
      context,
      studentName: widget.student.fullName,
      present: !h.isPresent,
      when: formatWhen(context, h.startedAt),
    );
    if (result == null || !mounted) return;
    try {
      await AppScope.of(context).api.correct(
        sessionId: h.sessionId,
        studentId: widget.student.studentId,
        present: result.$1,
        reason: result.$2,
      );
      if (!mounted) return;
      showSnack(context, 'Saved.');
      await _reload();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.student.fullName)),
      body: RefreshIndicator(
        onRefresh: _reload,
        child: FutureBuilder<StudentReport>(
          future: _report,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const CenteredMessage(message: 'Loading…', loading: true);
            }
            if (snap.hasError) {
              final e = snap.error;
              return ListView(
                children: [
                  CenteredMessage(
                    icon: Icons.cloud_off,
                    message: e is ApiException ? e.message : '$e',
                    actions: [
                      FilledButton(
                        onPressed: _reload,
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ],
              );
            }
            final report = snap.data!;
            final s = report.student;
            final note = requirementNote(s.stats);
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (s.rollNumber != null)
                  Text(
                    'Roll ${s.rollNumber}',
                    style: theme.textTheme.bodyMedium,
                  ),
                const SizedBox(height: 12),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 28, 16, 20),
                    child: StatRow(s.stats),
                  ),
                ),
                if (note != null) ...[
                  const SizedBox(height: 8),
                  Text(note, style: nameStyle(context, s.stats.pct)),
                ],
                SectionLabel(
                  'Sessions',
                  padding: const EdgeInsets.fromLTRB(4, 24, 4, 2),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                  child: Text(
                    'Tap a session to change the mark.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                if (report.history.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('No sessions held since this student joined.'),
                  )
                else
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        for (final (i, h) in report.history.indexed) ...[
                          if (i > 0) const Divider(height: 1),
                          HistoryTile(row: h, onTap: () => _correct(h)),
                        ],
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// One held session in a student's history.
class HistoryTile extends StatelessWidget {
  final HistoryRow row;
  final VoidCallback? onTap;
  const HistoryTile({super.key, required this.row, this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final via = markedVia(
      status: row.status,
      source: row.source,
      relayHop: row.relayHop,
      relayedByName: row.relayedByName,
      correctionReason: row.correctionReason,
    );
    return ListTile(
      onTap: onTap,
      leading: Icon(
        row.isPresent ? Icons.check_circle : Icons.cancel_outlined,
        color: row.isPresent ? scheme.onSurface : scheme.outline,
        semanticLabel: row.isPresent ? 'Present' : 'Absent',
      ),
      title: Text(formatWhen(context, row.startedAt)),
      subtitle: Text(
        [
          row.isPresent ? 'Present' : 'Absent',
          if (via.isNotEmpty) via,
          if (authMethodLabel(row.authMethod).isNotEmpty)
            authMethodLabel(row.authMethod),
        ].join(' · '),
      ),
      trailing: onTap == null ? null : const Icon(Icons.edit_outlined),
    );
  }
}
