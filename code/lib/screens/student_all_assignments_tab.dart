import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../api/assignment_models.dart';
import '../app_services.dart';
import 'assignment_widgets.dart';
import 'student_assignment_screen.dart';
import 'widgets.dart';

/// One assignment with the name of the classroom it belongs to.
typedef _Row = ({String classroom, MyAssignment assignment});

/// Every assignment across the student's classrooms. Work still to hand in
/// comes first, soonest due at the top.
class StudentAllAssignmentsTab extends StatefulWidget {
  const StudentAllAssignmentsTab({super.key});

  @override
  State<StudentAllAssignmentsTab> createState() =>
      _StudentAllAssignmentsTabState();
}

class _StudentAllAssignmentsTabState extends State<StudentAllAssignmentsTab> {
  Future<List<_Row>>? _rows;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rows ??= _fetch();
  }

  Future<List<_Row>> _fetch() async {
    final api = AppScope.of(context).api;
    final rooms = await api.myAttendance();
    final lists = await Future.wait(
      rooms.map(
        (room) async => [
          for (final a in await api.myAssignments(room.classroomId))
            (classroom: room.classroomName, assignment: a),
        ],
      ),
    );
    final rows = lists.expand((l) => l).toList();
    rows.sort((x, y) {
      final xDone = x.assignment.submission != null ? 1 : 0;
      final yDone = y.assignment.submission != null ? 1 : 0;
      if (xDone != yDone) return xDone - yDone;
      final byDue = x.assignment.dueAt.compareTo(y.assignment.dueAt);
      // Handed-in work reads newest first.
      return xDone == 1 ? -byDue : byDue;
    });
    return rows;
  }

  Future<void> _reload() async {
    final next = _fetch();
    setState(() => _rows = next);
    await next.catchError((_) => <_Row>[]);
  }

  @override
  Widget build(BuildContext context) => LoadedList<_Row>(
    future: _rows!,
    onReload: _reload,
    emptyIcon: Icons.assignment_outlined,
    emptyMessage: 'No assignments yet.',
    header: const [
      Padding(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: PageTitle('Assignments'),
      ),
    ],
    item: (context, row) {
      final a = row.assignment;
      return ListTile(
        title: Text(a.title),
        subtitle: Text(
          '${row.classroom}\n'
          'Due ${formatWhen(context, a.dueAt)} · '
          '${a.statusText(DateTime.now())}',
        ),
        isThreeLine: true,
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => StudentAssignmentScreen(assignment: a),
            ),
          );
          if (mounted) await _reload();
        },
      );
    },
  );
}
