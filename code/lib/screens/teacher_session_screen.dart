import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../api/models.dart';
import '../app_services.dart';
import '../teacher/session_controller.dart';
import '../util/permissions.dart';
import 'correction_sheet.dart';
import 'widgets.dart';

/// Runs a live session, or with [past] set, reviews an ended one.
class TeacherSessionScreen extends StatefulWidget {
  final Classroom classroom;
  final PastSession? past;
  const TeacherSessionScreen({super.key, required this.classroom, this.past});

  @override
  State<TeacherSessionScreen> createState() => _TeacherSessionScreenState();
}

class _TeacherSessionScreenState extends State<TeacherSessionScreen> {
  TeacherSessionController? _controller;
  String? _permissionError;
  bool _exporting = false;
  Timer? _clock;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller == null) {
      final api = AppScope.of(context).api;
      final past = widget.past;
      _controller = past == null
          ? TeacherSessionController(api: api, classroom: widget.classroom)
          : TeacherSessionController.review(
              api: api,
              classroom: widget.classroom,
              past: past,
            );
      _start();
    }
  }

  Future<void> _start() async {
    final c = _controller!;
    if (c.isReview) {
      await c.begin();
      return;
    }
    final outcome = await BlePermissions.requestForTeacher();
    if (!mounted) return;
    if (outcome != PermissionOutcome.granted) {
      setState(() {
        _permissionError = outcome == PermissionOutcome.permanentlyDenied
            ? 'Bluetooth permission is off for ClassLink. Turn it on in '
                  'system settings, then try again.'
            : 'ClassLink needs Bluetooth permission to run a session.';
      });
      return;
    }
    setState(() => _permissionError = null);
    _clock ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _controller!.phase == SessionPhase.live) setState(() {});
    });
    await c.begin();
  }

  @override
  void dispose() {
    _clock?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  Future<bool> _confirmEnd() async {
    final end = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('End this session?'),
        content: const Text('Check ins stop for good.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep running'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('End session'),
          ),
        ],
      ),
    );
    return end == true;
  }

  Future<void> _end() async {
    if (await _confirmEnd()) await _controller!.end();
  }

  Future<void> _export() async {
    setState(() => _exporting = true);
    try {
      final bytes = await _controller!.exportXlsx();
      await shareXlsx(
        bytes,
        widget.classroom.name,
        subject: 'Attendance: ${widget.classroom.name}',
      );
    } on ApiException catch (e) {
      if (mounted) showSnack(context, e.message);
    } catch (e) {
      if (mounted) showSnack(context, 'Export failed: $e');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _mark(RosterRow row, bool present) async {
    final c = _controller!;
    final result = await showCorrectionSheet(
      context,
      studentName: row.fullName,
      present: present,
    );
    if (result == null || !mounted) return;
    final error = await c.correct(row, result.$1, result.$2);
    if (mounted) showSnack(context, error ?? 'Saved ${row.fullName}.');
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller!;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final navigator = Navigator.of(context);
        if (c.phase != SessionPhase.live || await _confirmEnd()) {
          if (c.phase == SessionPhase.live) await c.end();
          navigator.pop();
        }
      },
      child: ListenableBuilder(
        listenable: c,
        builder: (context, _) => Scaffold(
          appBar: AppBar(
            title: Text(widget.classroom.name),
            actions: [
              if (c.phase == SessionPhase.ended)
                IconButton(
                  tooltip: 'Export Excel',
                  icon: _exporting
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.file_download_outlined),
                  onPressed: _exporting ? null : _export,
                ),
            ],
          ),
          body: _permissionError != null
              ? CenteredMessage(
                  icon: Icons.bluetooth_disabled,
                  message: _permissionError!,
                  actions: [
                    FilledButton(
                      onPressed: _start,
                      child: const Text('Try again'),
                    ),
                  ],
                )
              : _body(context, c),
          bottomNavigationBar: _bottomBar(c),
        ),
      ),
    );
  }

  Widget? _bottomBar(TeacherSessionController c) {
    if (_permissionError != null) return null;
    final Widget button;
    switch (c.phase) {
      case SessionPhase.live:
      case SessionPhase.ending:
        button = FilledButton.icon(
          icon: const Icon(Icons.stop),
          label: Text(
            c.phase == SessionPhase.ending ? 'Ending…' : 'End session',
          ),
          onPressed: c.phase == SessionPhase.live ? _end : null,
        );
      case SessionPhase.ended:
        button = FilledButton.icon(
          icon: const Icon(Icons.table_view_outlined),
          label: Text(_exporting ? 'Preparing…' : 'Export Excel'),
          onPressed: _exporting ? null : _export,
        );
      case SessionPhase.starting:
      case SessionPhase.failed:
        return null;
    }
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: button,
      ),
    );
  }

  Widget _body(BuildContext context, TeacherSessionController c) {
    switch (c.phase) {
      case SessionPhase.starting:
        return const CenteredMessage(
          message: 'Starting the session…',
          loading: true,
        );
      case SessionPhase.failed:
        return CenteredMessage(
          icon: Icons.error_outline,
          message: c.error ?? 'The session could not start.',
          actions: [
            FilledButton(onPressed: _start, child: const Text('Try again')),
          ],
        );
      case SessionPhase.live:
      case SessionPhase.ending:
      case SessionPhase.ended:
        return RefreshIndicator(
          onRefresh: c.refreshRoster,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            children: [
              _Header(controller: c),
              if (c.warning != null) ...[
                const SizedBox(height: 8),
                ErrorText(c.warning!),
              ],
              const SizedBox(height: 16),
              if (c.roster.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'No students have joined this classroom yet.',
                    textAlign: TextAlign.center,
                  ),
                )
              else
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      for (final (i, row) in c.roster.indexed) ...[
                        if (i > 0) const Divider(height: 1),
                        _RosterTile(
                          row: row,
                          onMark: (present) => _mark(row, present),
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        );
    }
  }
}

class _Header extends StatelessWidget {
  final TeacherSessionController controller;
  const _Header({required this.controller});

  String _elapsed(DateTime? start) {
    if (start == null) return '';
    final d = DateTime.now().toUtc().difference(start.toUtc());
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final theme = Theme.of(context);
    final live = c.phase == SessionPhase.live;
    final status = switch (c.phase) {
      SessionPhase.live => 'Live · ${_elapsed(c.startedAt)}',
      SessionPhase.ending => 'Ending…',
      _ =>
        c.startedAt == null
            ? 'Ended'
            : 'Ended · started ${formatWhen(context, c.startedAt!)}',
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: live
                              ? Colors.green
                              : theme.colorScheme.outline,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(status, style: theme.textTheme.labelLarge),
                    ],
                  ),
                  if (!c.isReview) ...[
                    const SizedBox(height: 8),
                    Text('Room code', style: theme.textTheme.bodySmall),
                    Text(
                      c.roomCode ?? '········',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        letterSpacing: 3,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${c.presentCount}/${c.roster.length}',
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text('present', style: theme.textTheme.bodySmall),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RosterTile extends StatelessWidget {
  final RosterRow row;
  final void Function(bool present) onMark;
  const _RosterTile({required this.row, required this.onMark});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final via = markedVia(
      status: row.status,
      source: row.source,
      relayHop: row.relayHop,
      relayedByName: row.relayedByName,
      correctionReason: row.correctionReason,
    );
    final details = [
      if (row.rollNumber != null) row.rollNumber!,
      if (via.isNotEmpty) via,
      if (!row.isManual && row.medianRssi != null) '${row.medianRssi} dBm',
    ].join(' · ');
    return ListTile(
      leading: Icon(
        row.isPresent ? Icons.check_circle : Icons.radio_button_unchecked,
        color: row.isPresent ? Colors.green : theme.colorScheme.outline,
        semanticLabel: row.isPresent ? 'Present' : 'Not present',
      ),
      title: Text(row.fullName, style: nameStyle(context, row.stats.pct)),
      subtitle: details.isEmpty ? null : Text(details),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AttendanceBadge(row.stats.pct),
          PopupMenuButton<bool>(
            tooltip: 'Mark ${row.fullName}',
            icon: const Icon(Icons.edit_outlined),
            onSelected: onMark,
            itemBuilder: (_) => [
              PopupMenuItem(
                value: true,
                enabled: !row.isPresent,
                child: const ListTile(
                  leading: Icon(Icons.check),
                  title: Text('Mark present'),
                ),
              ),
              PopupMenuItem(
                value: false,
                enabled: row.isPresent || row.status == null,
                child: const ListTile(
                  leading: Icon(Icons.close),
                  title: Text('Mark absent'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
