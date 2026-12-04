import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../api/assignment_models.dart';
import '../app_services.dart';
import 'assignment_widgets.dart';
import 'grade_sheet.dart';
import 'widgets.dart';

/// Who has handed in one assignment, for its teacher to mark and export.
class SubmissionsScreen extends StatefulWidget {
  final AssignmentSummary assignment;
  const SubmissionsScreen({super.key, required this.assignment});

  @override
  State<SubmissionsScreen> createState() => _SubmissionsScreenState();
}

class _SubmissionsScreenState extends State<SubmissionsScreen> {
  Future<List<SubmissionRow>>? _rows;
  bool _exporting = false;

  AssignmentSummary get assignment => widget.assignment;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_rows == null) _load();
  }

  void _load() {
    _rows = AppScope.of(context).api.submissions(assignment.id);
  }

  Future<void> _reload() async {
    setState(_load);
    await _rows!.catchError((_) => <SubmissionRow>[]);
  }

  Future<void> _export() async {
    setState(() => _exporting = true);
    try {
      final bytes = await AppScope.of(context).api
          .exportAssignmentXlsx(assignment.id);
      final safe = assignment.title.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_');
      await shareDownload(bytes, 'assignment_$safe.xlsx');
    } catch (e) {
      if (mounted) showSnack(context, actionError(e));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _mark(SubmissionRow row) async {
    await showGradeSheet(context, assignment: assignment, row: row);
    if (mounted) await _reload();
  }

  String _status(BuildContext context, Submission? s) {
    if (s == null) return 'Not submitted';
    final when =
        '${s.late ? 'Late' : 'On time'} · ${formatWhen(context, s.submittedAt)}';
    if (!s.isGraded) return '$when · not marked';
    return '$when · ${formatMarks(s.marks!)} of ${assignment.maxMarks}';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(assignment.title),
      actions: [
        IconButton(
          tooltip: 'Export Excel',
          icon: const Icon(Icons.table_view_outlined),
          onPressed: _exporting ? null : _export,
        ),
      ],
    ),
    body: LoadedList<SubmissionRow>(
      future: _rows!,
      onReload: _reload,
      emptyIcon: Icons.group_outlined,
      emptyMessage: 'No students in this classroom yet.',
      header: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(
            'Due ${formatWhen(context, assignment.dueAt)} · '
            '${assignment.maxMarks} marks',
          ),
        ),
        if (assignment.attachment != null)
          DownloadTile(
            label: 'Your attachment',
            file: assignment.attachment!,
            fetch: () => AppScope.of(context).api.assignmentFile(assignment.id),
          ),
        const Divider(),
      ],
      item: (context, row) => ListTile(
        title: Text(row.fullName),
        subtitle: Text(
          [
            if (row.rollNumber != null) row.rollNumber!,
            _status(context, row.submission),
          ].join('\n'),
        ),
        isThreeLine: row.rollNumber != null,
        trailing: row.submission == null
            ? null
            : const Icon(Icons.chevron_right),
        onTap: row.submission == null ? null : () => _mark(row),
      ),
    ),
  );
}
