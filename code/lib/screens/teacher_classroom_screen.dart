import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../api/models.dart';
import '../app_services.dart';
import '../util/attendance_band.dart';
import 'teacher_assignments_tab.dart';
import 'teacher_session_screen.dart';
import 'teacher_student_screen.dart';
import 'brand.dart';
import 'widgets.dart';

/// One classroom: start attendance, students by attendance, past sessions.
class TeacherClassroomScreen extends StatefulWidget {
  final Classroom classroom;
  const TeacherClassroomScreen({super.key, required this.classroom});

  @override
  State<TeacherClassroomScreen> createState() => _TeacherClassroomScreenState();
}

class _TeacherClassroomScreenState extends State<TeacherClassroomScreen> {
  Future<List<StudentStats>>? _students;
  Future<List<PastSession>>? _sessions;
  bool _exporting = false;

  Classroom get room => widget.classroom;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_students == null) _load();
  }

  void _load() {
    final api = AppScope.of(context).api;
    _students = api.classroomStudents(room.id);
    _sessions = api.pastSessions(room.id);
  }

  Future<void> _reload() async {
    setState(_load);
    await Future.wait([
      _students!.catchError((_) => <StudentStats>[]),
      _sessions!.catchError((_) => <PastSession>[]),
    ]);
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
    if (mounted) await _reload();
  }

  Future<void> _export() async {
    setState(() => _exporting = true);
    try {
      final bytes = await AppScope.of(context).api.exportClassroomXlsx(room.id);
      await shareXlsx(bytes, room.name, subject: 'Attendance: ${room.name}');
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message);
    } catch (e) {
      if (mounted) showSnack(context, 'Export failed: $e');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(room.name),
          actions: [
            IconButton(
              tooltip: 'Export Excel',
              icon: _exporting
                  ? const SizedBox.square(
                      dimension: 20,
                      child: ClassLinkMark(animate: true),
                    )
                  : const Icon(Icons.file_download_outlined),
              onPressed: _exporting ? null : _export,
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Students'),
              Tab(text: 'Sessions'),
              Tab(text: 'Assignments'),
            ],
          ),
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: FilledButton.icon(
              icon: const Icon(Icons.play_arrow),
              label: const Text('Start attendance'),
              onPressed: () => _open(TeacherSessionScreen(classroom: room)),
            ),
          ),
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Card(
                child: ListTile(
                  title: Text(
                    'JOIN CODE',
                    style: theme.textTheme.labelSmall?.copyWith(
                      letterSpacing: 1.4,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  subtitle: Text(
                    room.joinCode,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      letterSpacing: 4,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                  trailing: IconButton(
                    tooltip: 'Copy join code',
                    icon: const Icon(Icons.copy_outlined, size: 20),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: room.joinCode));
                      showSnack(context, 'Join code copied');
                    },
                  ),
                ),
              ),
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _studentsTab(),
                  _sessionsTab(),
                  TeacherAssignmentsTab(classroom: room),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _loadError(Object? e) => ListView(
    children: [
      CenteredMessage(
        icon: Icons.cloud_off,
        message: e is ApiException ? e.message : '$e',
        actions: [FilledButton(onPressed: _reload, child: const Text('Retry'))],
      ),
    ],
  );

  Widget _studentsTab() => RefreshIndicator(
    onRefresh: _reload,
    child: FutureBuilder<List<StudentStats>>(
      future: _students,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const CenteredMessage(message: 'Loading…', loading: true);
        }
        if (snap.hasError) return _loadError(snap.error);
        final students = snap.data!;
        if (students.isEmpty) {
          return ListView(
            children: const [
              CenteredMessage(
                icon: Icons.group_outlined,
                message:
                    'No students yet. Share the join code with your class.',
              ),
            ],
          );
        }
        final short = students
            .where((s) => bandFor(s.stats.pct) == AttendanceBand.shortage)
            .length;
        return ListView(
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                short == 0
                    ? '${students.length} students · none below '
                          '${requiredPercent.toInt()}%'
                    : '${students.length} students · $short below '
                          '${requiredPercent.toInt()}%',
                style: Theme.of(context).textTheme.labelLarge,
              ),
            ),
            for (final s in students)
              ListTile(
                title: Text(s.fullName, style: nameStyle(context, s.stats.pct)),
                subtitle: Text(
                  [
                    if (s.rollNumber != null) s.rollNumber!,
                    '${s.stats.attended} of ${s.stats.held} classes',
                  ].join(' · '),
                ),
                trailing: AttendanceBadge(s.stats.pct),
                onTap: () =>
                    _open(TeacherStudentScreen(classroom: room, student: s)),
              ),
          ],
        );
      },
    ),
  );

  Widget _sessionsTab() => RefreshIndicator(
    onRefresh: _reload,
    child: FutureBuilder<List<PastSession>>(
      future: _sessions,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const CenteredMessage(message: 'Loading…', loading: true);
        }
        if (snap.hasError) return _loadError(snap.error);
        final sessions = snap.data!;
        if (sessions.isEmpty) {
          return ListView(
            children: const [
              CenteredMessage(
                icon: Icons.event_note_outlined,
                message: 'Ended sessions show up here.',
              ),
            ],
          );
        }
        return ListView(
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            for (final s in sessions)
              ListTile(
                title: Text(formatWhen(context, s.startedAt)),
                subtitle: Text('${s.present} of ${s.enrolled} present'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () =>
                    _open(TeacherSessionScreen(classroom: room, past: s)),
              ),
          ],
        );
      },
    ),
  );
}
