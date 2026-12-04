import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../api/api_client.dart';
import '../api/models.dart';
import '../app_services.dart';
import '../theme.dart';
import '../util/attendance_band.dart';
import 'teacher_classroom_screen.dart';
import 'teacher_session_screen.dart';
import 'widgets.dart';

class TeacherHomeScreen extends StatefulWidget {
  final Profile profile;
  const TeacherHomeScreen({super.key, required this.profile});

  @override
  State<TeacherHomeScreen> createState() => _TeacherHomeScreenState();
}

class _TeacherHomeScreenState extends State<TeacherHomeScreen> {
  Future<List<Classroom>>? _rooms;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rooms ??= AppScope.of(context).api.classrooms();
  }

  /// Bumped on reload so each card fetches fresh attendance numbers.
  int _generation = 0;

  Future<void> _reload() async {
    final next = AppScope.of(context).api.classrooms();
    setState(() {
      _rooms = next;
      _generation++;
    });
    await next.catchError((_) => <Classroom>[]);
  }

  Future<void> _createClassroom() async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const _NameDialog(),
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    try {
      final room = await AppScope.of(context).api.createClassroom(name.trim());
      if (!mounted) return;
      showSnack(context, 'Created ${room.name}. Join code ${room.joinCode}');
      await _reload();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message);
    }
  }

  Future<void> _exportEvaluation() async {
    try {
      final csv = await AppScope.of(context).api.evaluationCsv();
      await shareCsv(csv, 'evaluation_runs', subject: 'ClassLink evaluation');
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final services = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const BrandTitle(),
        actions: [
          SquareIconButton(
            tooltip: 'Export evaluation CSV',
            icon: Icons.download_outlined,
            onPressed: _exportEvaluation,
          ),
          const SizedBox(width: 8),
          SquareIconButton(
            tooltip: 'Sign out',
            icon: Icons.logout,
            onPressed: services.signOut,
          ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createClassroom,
        icon: const Icon(Icons.add),
        label: const Text('New classroom'),
      ),
      body: RefreshIndicator(
        onRefresh: _reload,
        child: FutureBuilder<List<Classroom>>(
          future: _rooms,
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
            final rooms = snap.data!;
            if (rooms.isEmpty) {
              return ListView(
                children: const [
                  CenteredMessage(
                    icon: Icons.meeting_room_outlined,
                    message:
                        'No classrooms yet. Create one, then share its '
                        'join code with your students.',
                  ),
                ],
              );
            }
            return ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              itemCount: rooms.length + 1,
              separatorBuilder: (_, i) => SizedBox(height: i == 0 ? 0 : 10),
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      PageTitle(
                        'Classrooms',
                        subtitle: widget.profile.fullName,
                      ),
                      SectionLabel(
                        '${rooms.length} '
                        '${rooms.length == 1 ? 'classroom' : 'classrooms'}',
                      ),
                    ],
                  );
                }
                final room = rooms[i - 1];
                return _ClassroomCard(
                  key: ValueKey('${room.id}#$_generation'),
                  room: room,
                  onReturn: _reload,
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _ClassroomCard extends StatefulWidget {
  final Classroom room;
  final VoidCallback onReturn;
  const _ClassroomCard({super.key, required this.room, required this.onReturn});

  @override
  State<_ClassroomCard> createState() => _ClassroomCardState();
}

class _ClassroomCardState extends State<_ClassroomCard> {
  Future<List<StudentStats>>? _students;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _students ??= AppScope.of(context).api.classroomStudents(widget.room.id);
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
    widget.onReturn();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final room = widget.room;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _open(TeacherClassroomScreen(classroom: room)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(room.name, style: theme.textTheme.titleMedium),
                  ),
                  IconButton(
                    tooltip: 'Copy join code ${room.joinCode}',
                    icon: const Icon(Icons.copy_outlined, size: 18),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: room.joinCode));
                      showSnack(context, 'Join code copied');
                    },
                  ),
                ],
              ),
              FutureBuilder<List<StudentStats>>(
                future: _students,
                builder: (context, snap) {
                  final parts = <InlineSpan>[
                    TextSpan(text: 'Code ${room.joinCode}'),
                  ];
                  final students = snap.data;
                  if (students != null) {
                    final short = students
                        .where(
                          (s) =>
                              bandFor(s.stats.pct) == AttendanceBand.shortage,
                        )
                        .length;
                    parts.add(TextSpan(text: ' · ${students.length} students'));
                    if (short > 0) {
                      parts.add(
                        TextSpan(
                          text: ' · $short below ${requiredPercent.toInt()}%',
                          style: TextStyle(
                            color: BandColors.resolve(context).onShortage,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      );
                    }
                  }
                  return Text.rich(
                    TextSpan(children: parts),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  );
                },
              ),
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: const Text('Start attendance'),
                        onPressed: () =>
                            _open(TeacherSessionScreen(classroom: room)),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog();

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('New classroom'),
    content: TextField(
      controller: _controller,
      autofocus: true,
      decoration: const InputDecoration(
        labelText: 'Name',
        hintText: 'UCS503 Software Engineering, 3C11',
      ),
      onSubmitted: (v) => Navigator.of(context).pop(v),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(_controller.text),
        child: const Text('Create'),
      ),
    ],
  );
}
