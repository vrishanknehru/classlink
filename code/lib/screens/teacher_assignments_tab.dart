import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../api/assignment_models.dart';
import '../api/models.dart';
import '../app_services.dart';
import 'assignment_widgets.dart';
import 'new_assignment_screen.dart';
import 'submissions_screen.dart';
import 'widgets.dart';

/// The assignments of one classroom, as its teacher sees them.
class TeacherAssignmentsTab extends StatefulWidget {
  final Classroom classroom;
  const TeacherAssignmentsTab({super.key, required this.classroom});

  @override
  State<TeacherAssignmentsTab> createState() => _TeacherAssignmentsTabState();
}

class _TeacherAssignmentsTabState extends State<TeacherAssignmentsTab> {
  Future<List<AssignmentSummary>>? _assignments;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_assignments == null) _load();
  }

  void _load() {
    _assignments = AppScope.of(context).api
        .classroomAssignments(widget.classroom.id);
  }

  Future<void> _reload() async {
    setState(_load);
    await _assignments!.catchError((_) => <AssignmentSummary>[]);
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
    if (mounted) await _reload();
  }

  @override
  Widget build(BuildContext context) => LoadedList<AssignmentSummary>(
    future: _assignments!,
    onReload: _reload,
    emptyIcon: Icons.assignment_outlined,
    emptyMessage: 'No assignments yet.',
    header: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: OutlinedButton.icon(
          icon: const Icon(Icons.add),
          label: const Text('New assignment'),
          onPressed: () =>
              _open(NewAssignmentScreen(classroom: widget.classroom)),
        ),
      ),
    ],
    item: (context, a) => ListTile(
      title: Text(a.title),
      subtitle: Text(
        'Due ${formatWhen(context, a.dueAt)}\n'
        '${a.submitted} of ${a.enrolled} submitted · ${a.graded} marked',
      ),
      isThreeLine: true,
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _open(SubmissionsScreen(assignment: a)),
    ),
  );
}
