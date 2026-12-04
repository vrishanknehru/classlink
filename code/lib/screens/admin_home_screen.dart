import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../api/models.dart';
import '../app_services.dart';
import 'widgets.dart';

/// Admin home: assign teacher and student roles, and read the audit log.
class AdminHomeScreen extends StatelessWidget {
  final Profile profile;
  const AdminHomeScreen({super.key, required this.profile});

  Future<void> _exportEvaluation(BuildContext context) async {
    final api = AppScope.of(context).api;
    try {
      final csv = await api.evaluationCsv();
      await shareCsv(csv, 'evaluation_runs', subject: 'ClassLink evaluation');
    } on ApiException catch (e) {
      if (context.mounted) showSnack(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final services = AppScope.of(context);
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const BrandTitle(),
          actions: [
            SquareIconButton(
              tooltip: 'Export evaluation CSV',
              icon: Icons.download_outlined,
              onPressed: () => _exportEvaluation(context),
            ),
            const SizedBox(width: 8),
            SquareIconButton(
              tooltip: 'Sign out',
              icon: Icons.logout,
              onPressed: services.signOut,
            ),
            const SizedBox(width: 8),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Users'),
              Tab(text: 'Activity'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _UsersTab(me: profile),
            const _ActivityTab(),
          ],
        ),
      ),
    );
  }
}

class _UsersTab extends StatefulWidget {
  final Profile me;
  const _UsersTab({required this.me});

  @override
  State<_UsersTab> createState() => _UsersTabState();
}

class _UsersTabState extends State<_UsersTab> {
  final _query = TextEditingController();
  Timer? _debounce;
  Future<List<Profile>>? _users;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _users ??= AppScope.of(context).api.searchUsers('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _search() {
    final next = AppScope.of(context).api.searchUsers(_query.text);
    setState(() => _users = next);
  }

  void _onQueryChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _search);
  }

  Future<void> _changeRole(Profile user, Role role) async {
    if (user.role == role) return;
    final api = AppScope.of(context).api;
    final result = await showDialog<_RoleChange>(
      context: context,
      builder: (_) => _RoleDialog(user: user, role: role),
    );
    if (result == null || !mounted) return;
    try {
      final updated = await api.setRole(
        user.id,
        role,
        rollNumber: result.rollNumber,
      );
      if (!mounted) return;
      showSnack(
        context,
        '${updated.fullName} is now a ${_roleName(updated.role).toLowerCase()}',
      );
      _search();
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: TextField(
            controller: _query,
            onChanged: _onQueryChanged,
            onSubmitted: (_) => _search(),
            textInputAction: TextInputAction.search,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              labelText: 'Search name, email or roll number',
            ),
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async {
              _search();
              await _users?.catchError((_) => <Profile>[]);
            },
            child: FutureBuilder<List<Profile>>(
              future: _users,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const CenteredMessage(
                    message: 'Loading accounts…',
                    loading: true,
                  );
                }
                if (snap.hasError) {
                  final e = snap.error;
                  return CenteredMessage(
                    icon: Icons.cloud_off,
                    message: e is ApiException ? e.message : '$e',
                    actions: [
                      FilledButton(
                        onPressed: _search,
                        child: const Text('Retry'),
                      ),
                    ],
                  );
                }
                final users = snap.data ?? const [];
                if (users.isEmpty) {
                  return const CenteredMessage(
                    icon: Icons.person_search_outlined,
                    message: 'No accounts match.',
                  );
                }
                return ListView.separated(
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: users.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) => _UserTile(
                    user: users[i],
                    locked: users[i].isAdmin || users[i].id == widget.me.id,
                    onRole: (role) => _changeRole(users[i], role),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

String _roleName(Role role) => switch (role) {
  Role.admin => 'Admin',
  Role.teacher => 'Teacher',
  Role.student => 'Student',
};

class _UserTile extends StatelessWidget {
  final Profile user;
  final bool locked;
  final void Function(Role role) onRole;
  const _UserTile({
    required this.user,
    required this.locked,
    required this.onRole,
  });

  @override
  Widget build(BuildContext context) {
    final details = [
      if (user.email != null) user.email!,
      if (user.rollNumber != null) user.rollNumber!,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        title: Text(user.fullName),
        subtitle: details.isEmpty ? null : Text(details),
        trailing: locked
            ? Chip(label: Text(_roleName(user.role)))
            : SegmentedButton<Role>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: Role.student, label: Text('Student')),
                  ButtonSegment(value: Role.teacher, label: Text('Teacher')),
                ],
                selected: {user.role},
                onSelectionChanged: (s) => onRole(s.first),
              ),
      ),
    );
  }
}

class _RoleChange {
  final String? rollNumber;
  const _RoleChange(this.rollNumber);
}

/// Confirms a role change. Asks for a roll number when making someone a
/// student who has none, because every student needs one.
class _RoleDialog extends StatefulWidget {
  final Profile user;
  final Role role;
  const _RoleDialog({required this.user, required this.role});

  @override
  State<_RoleDialog> createState() => _RoleDialogState();
}

class _RoleDialogState extends State<_RoleDialog> {
  final _roll = TextEditingController();

  bool get _needsRoll =>
      widget.role == Role.student &&
      (widget.user.rollNumber == null || widget.user.rollNumber!.isEmpty);

  @override
  void dispose() {
    _roll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final name = _roleName(widget.role).toLowerCase();
    return AlertDialog(
      title: Text('Make ${widget.user.fullName} a $name?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.role == Role.teacher
                ? 'They will be able to create classrooms, run sessions and '
                      'see their students\' attendance.'
                : 'They will lose teacher access and can join classrooms '
                      'as a student.',
          ),
          if (_needsRoll) ...[
            const SizedBox(height: 16),
            TextField(
              controller: _roll,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Roll number'),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _needsRoll && _roll.text.trim().isEmpty
              ? null
              : () => Navigator.pop(
                  context,
                  _RoleChange(_needsRoll ? _roll.text.trim() : null),
                ),
          child: const Text('Change role'),
        ),
      ],
    );
  }
}

class _ActivityTab extends StatefulWidget {
  const _ActivityTab();

  @override
  State<_ActivityTab> createState() => _ActivityTabState();
}

class _ActivityTabState extends State<_ActivityTab> {
  Future<List<AuditEvent>>? _events;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _events ??= AppScope.of(context).api.auditEvents();
  }

  Future<void> _reload() async {
    final next = AppScope.of(context).api.auditEvents();
    setState(() => _events = next);
    await next.catchError((_) => <AuditEvent>[]);
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: _reload,
      child: FutureBuilder<List<AuditEvent>>(
        future: _events,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const CenteredMessage(
              message: 'Loading activity…',
              loading: true,
            );
          }
          if (snap.hasError) {
            final e = snap.error;
            return CenteredMessage(
              icon: Icons.cloud_off,
              message: e is ApiException ? e.message : '$e',
              actions: [
                FilledButton(onPressed: _reload, child: const Text('Retry')),
              ],
            );
          }
          final events = snap.data ?? const [];
          if (events.isEmpty) {
            return const CenteredMessage(
              icon: Icons.history,
              message: 'No activity yet.',
            );
          }
          return ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(),
            itemCount: events.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, i) {
              final e = events[i];
              final details = auditDetails(e.details);
              return ListTile(
                title: Text(auditActionLabel(e.action)),
                subtitle: Text(
                  [
                    e.actorName ?? 'System',
                    if (details.isNotEmpty) details,
                    formatWhen(context, e.createdAt),
                  ].join(' · '),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

/// "role_changed" → "Role changed".
String auditActionLabel(String action) {
  final words = action.replaceAll('_', ' ');
  return words.isEmpty ? words : words[0].toUpperCase() + words.substring(1);
}

/// A short "key: value" summary of an audit event's details.
String auditDetails(Map<String, dynamic> details) => details.entries
    .where((e) => e.value != null)
    .map((e) => '${e.key.replaceAll('_', ' ')}: ${e.value}')
    .join(', ');
