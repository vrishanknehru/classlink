import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../api/models.dart';
import '../app_services.dart';
import '../attendance/relay_controller.dart';
import 'student_all_assignments_tab.dart';
import 'student_checkin_screen.dart';
import 'student_classroom_screen.dart';
import 'brand.dart';
import 'widgets.dart';

class StudentHomeScreen extends StatefulWidget {
  final Profile profile;
  const StudentHomeScreen({super.key, required this.profile});

  @override
  State<StudentHomeScreen> createState() => _StudentHomeScreenState();
}

class _StudentHomeScreenState extends State<StudentHomeScreen> {
  Future<List<ClassroomAttendance>>? _rooms;
  int _tab = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rooms ??= AppScope.of(context).api.myAttendance();
  }

  Future<void> _reload() async {
    final next = AppScope.of(context).api.myAttendance();
    setState(() {
      _rooms = next;
    });
    await next.catchError((_) => <ClassroomAttendance>[]);
  }

  Future<void> _join() async {
    final code = await showDialog<String>(
      context: context,
      builder: (_) => const _JoinDialog(),
    );
    if (code == null || code.trim().isEmpty || !mounted) return;
    try {
      final room = await AppScope.of(context).api.joinClassroom(code.trim());
      if (!mounted) return;
      showSnack(context, 'Joined ${room.name}');
      await _reload();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final services = AppScope.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const BrandTitle(),
        actions: [
          SquareIconButton(
            tooltip: 'Join a classroom',
            icon: Icons.add,
            onPressed: _join,
          ),
          SquareIconButton(
            tooltip: 'Sign out',
            icon: Icons.logout,
            onPressed: services.signOut,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _tab == 1
          ? const StudentAllAssignmentsTab()
          : RefreshIndicator(
              onRefresh: _reload,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  PageTitle(
                    widget.profile.fullName,
                    subtitle: widget.profile.rollNumber == null
                        ? null
                        : 'Roll ${widget.profile.rollNumber}',
                  ),
                  FutureBuilder<List<ClassroomAttendance>>(
                    future: _rooms,
                    builder: (context, snap) {
                      final rooms = snap.data;
                      if (rooms == null || rooms.isEmpty) {
                        return const SizedBox(height: 24);
                      }
                      final held = rooms.fold(0, (n, r) => n + r.stats.held);
                      final attended = rooms.fold(
                        0,
                        (n, r) => n + r.stats.attended,
                      );
                      final overall = AttendanceStats(
                        held: held,
                        attended: attended,
                        pct: held == 0 ? null : attended * 100 / held,
                      );
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 28),
                        child: StatRow(overall, label: 'Overall attendance'),
                      );
                    },
                  ),
                  const _RelayStatus(),
                  FilledButton.icon(
                    icon: const Icon(Icons.bluetooth_searching),
                    label: const Text('Check in to class'),
                    onPressed: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const StudentCheckInScreen(),
                        ),
                      );
                      if (mounted) await _reload();
                    },
                  ),
                  SectionLabel(
                    'My classrooms',
                    trailing: TextButton.icon(
                      onPressed: _join,
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Join'),
                    ),
                    padding: const EdgeInsets.fromLTRB(4, 20, 0, 4),
                  ),
                  FutureBuilder<List<ClassroomAttendance>>(
                    future: _rooms,
                    builder: (context, snap) {
                      if (snap.connectionState != ConnectionState.done) {
                        return const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(child: Loader()),
                        );
                      }
                      if (snap.hasError) {
                        final e = snap.error;
                        return ErrorText(e is ApiException ? e.message : '$e');
                      }
                      final rooms = snap.data!;
                      if (rooms.isEmpty) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 16,
                            horizontal: 4,
                          ),
                          child: Text(
                            'You have not joined any classroom. Ask your teacher '
                            'for the join code and tap Join.',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        );
                      }
                      return Card(
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            for (final (i, room) in rooms.indexed) ...[
                              if (i > 0) const Divider(height: 1),
                              ListTile(
                                title: Text(
                                  room.classroomName,
                                  style: nameStyle(context, room.stats.pct),
                                ),
                                subtitle: Text(
                                  room.stats.held == 0
                                      ? 'No classes held yet'
                                      : '${room.stats.attended} of '
                                            '${room.stats.held} classes',
                                ),
                                trailing: AttendanceBadge(room.stats.pct),
                                onTap: () async {
                                  await Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => StudentClassroomScreen(
                                        attendance: room,
                                      ),
                                    ),
                                  );
                                  if (mounted) await _reload();
                                },
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) {
          setState(() => _tab = i);
          if (i == 0) _reload();
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.how_to_reg_outlined),
            selectedIcon: Icon(Icons.how_to_reg),
            label: 'Attendance',
          ),
          NavigationDestination(
            icon: Icon(Icons.assignment_outlined),
            selectedIcon: Icon(Icons.assignment),
            label: 'Assignments',
          ),
        ],
      ),
    );
  }
}

class _JoinDialog extends StatefulWidget {
  const _JoinDialog();

  @override
  State<_JoinDialog> createState() => _JoinDialogState();
}

class _JoinDialogState extends State<_JoinDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Join a classroom'),
    content: TextField(
      controller: _controller,
      autofocus: true,
      textCapitalization: TextCapitalization.characters,
      decoration: const InputDecoration(
        labelText: 'Join code from your teacher',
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
        child: const Text('Join'),
      ),
    ],
  );
}

/// A one line note while this phone relays for classmates, so the student
/// knows the radio is still on after leaving the check in screen.
class _RelayStatus extends StatelessWidget {
  const _RelayStatus();

  @override
  Widget build(BuildContext context) {
    final services = AppScope.of(context);
    return ValueListenableBuilder<RelayController?>(
      valueListenable: services.relay,
      builder: (context, relay, _) {
        if (relay == null) return const SizedBox.shrink();
        return ListenableBuilder(
          listenable: relay,
          builder: (context, _) {
            if (!relay.isActive) return const SizedBox.shrink();
            final theme = Theme.of(context);
            final n = relay.readsServed;
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  const ClassLinkMark(size: 18, animate: true),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Helping classmates check in · '
                      '$n ${n == 1 ? 'read' : 'reads'}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
