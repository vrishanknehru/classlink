import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../api/assignment_models.dart';
import '../app_services.dart';
import 'assignment_widgets.dart';
import 'student_assignment_screen.dart';
import 'widgets.dart';

/// A student's assignments in one classroom.
class StudentAssignmentsScreen extends StatefulWidget {
  final String classroomId;
  final String classroomName;

  const StudentAssignmentsScreen({
    super.key,
    required this.classroomId,
    required this.classroomName,
  });

  @override
  State<StudentAssignmentsScreen> createState() =>
      _StudentAssignmentsScreenState();
}

class _StudentAssignmentsScreenState extends State<StudentAssignmentsScreen> {
  Future<List<MyAssignment>>? _assignments;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_assignments == null) _load();
  }

  void _load() {
    _assignments = AppScope.of(context).api.myAssignments(widget.classroomId);
  }

  Future<void> _reload() async {
    setState(_load);
    await _assignments!.catchError((_) => <MyAssignment>[]);
  }

  Future<void> _open(MyAssignment a) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => StudentAssignmentScreen(assignment: a)),
    );
    if (mounted) await _reload();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('${widget.classroomName} assignments')),
    body: LoadedList<MyAssignment>(
      future: _assignments!,
      onReload: _reload,
      emptyIcon: Icons.assignment_outlined,
      emptyMessage: 'No assignments yet.',
      item: (context, a) => ListTile(
        title: Text(a.title),
        subtitle: Text(
          'Due ${formatWhen(context, a.dueAt)}\n'
          '${a.statusText(DateTime.now())}',
        ),
        isThreeLine: true,
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _open(a),
      ),
    ),
  );
}
