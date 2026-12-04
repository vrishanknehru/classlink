import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../app_services.dart';
import '../attendance/check_in_controller.dart';
import '../attendance/evaluation.dart';
import '../attendance/relay_controller.dart';
import '../util/permissions.dart';
import 'brand.dart';
import 'widgets.dart';

class StudentCheckInScreen extends StatefulWidget {
  const StudentCheckInScreen({super.key});

  @override
  State<StudentCheckInScreen> createState() => _StudentCheckInScreenState();
}

class _StudentCheckInScreenState extends State<StudentCheckInScreen> {
  CheckInController? _controller;
  RelayController? _relay;
  String? _permissionError;

  /// The attempt whose evaluation run was already sent, and what happened.
  CheckInMetrics? _recorded;
  String? _evalStatus;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller == null) {
      final services = AppScope.of(context);
      _controller =
          CheckInController(api: services.api, keys: services.deviceKey)
            ..addListener(_maybeStartRelay)
            ..addListener(_maybeRecordEvaluation);
      // With the evaluation switch on, let the tester check the labels
      // before the clock starts.
      if (!services.evaluation.enabled) _start();
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_maybeStartRelay);
    _controller?.removeListener(_maybeRecordEvaluation);
    _controller?.dispose();
    // The relay is not disposed here: it belongs to AppServices and keeps
    // running after this screen closes.
    super.dispose();
  }

  /// After a direct check in (or pressing check in when already marked),
  /// serve a relay token so a classmate further back can check in through
  /// this phone. Always on; one hop only, so a phone that checked in through
  /// a relay never relays.
  void _maybeStartRelay() {
    final c = _controller!;
    final result = c.result;
    if (_relay != null ||
        c.step != CheckInStep.done ||
        result == null ||
        result.attendance.viaRelay ||
        c.sessionId == null) {
      return;
    }
    setState(() {
      _relay = AppScope.of(context).startRelay(c.sessionId!);
    });
  }

  /// With the evaluation switch on, send the finished attempt's timings and
  /// outcome, accepted or not, so false rejects are counted too.
  Future<void> _maybeRecordEvaluation() async {
    final c = _controller!;
    final services = AppScope.of(context);
    final metrics = c.metrics;
    if (!services.evaluation.enabled ||
        (c.step != CheckInStep.done && c.step != CheckInStep.failed) ||
        metrics == null ||
        identical(metrics, _recorded)) {
      return;
    }
    _recorded = metrics;
    final body = evaluationRunBody(
      metrics: metrics,
      labels: services.evaluation,
      phone: await PhoneInfo.load(),
      medianRssi: c.lastMedianRssi,
      viaRelay: c.viaRelay,
      authMethod: c.authMethod,
    );
    String status;
    if (body == null) {
      status = 'Evaluation run not saved: no session was reached.';
    } else {
      try {
        await services.api.addEvaluationRun(body);
        status = 'Evaluation run saved (${metrics.result}).';
      } on ApiException catch (e) {
        status = 'Evaluation run not saved: ${e.message}';
      }
    }
    if (mounted) setState(() => _evalStatus = status);
  }

  Future<void> _start() async {
    setState(() => _evalStatus = null);
    final outcome = await BlePermissions.requestForStudent();
    if (!mounted) return;
    if (outcome != PermissionOutcome.granted) {
      setState(() {
        _permissionError = outcome == PermissionOutcome.permanentlyDenied
            ? 'Bluetooth permission is turned off for ClassLink. Turn it on '
                  'in system settings to check in.'
            : 'ClassLink needs Bluetooth permission to check in.';
      });
      return;
    }
    setState(() => _permissionError = null);
    await _controller!.start();
  }

  (IconData, String) _describe(CheckInController c) {
    switch (c.step) {
      case CheckInStep.idle:
        return (Icons.bluetooth, 'Ready to check in.');
      case CheckInStep.searching:
        return (
          Icons.bluetooth_searching,
          'Looking for the teacher or a checked in classmate…',
        );
      case CheckInStep.readingCode:
        return (Icons.bluetooth_connected, 'Reading the room code…');
      case CheckInStep.verifying:
        return (Icons.cloud_sync, 'Checking the code…');
      case CheckInStep.measuring:
        return (Icons.network_check, 'Measuring signal. Hold still…');
      case CheckInStep.tooFar:
        return (Icons.directions_walk, 'Too far. Move closer.');
      case CheckInStep.authenticating:
        return (Icons.fingerprint, 'Confirm it is you…');
      case CheckInStep.submitting:
        return (Icons.send, 'Sending your check in…');
      case CheckInStep.done:
        final via = c.result?.attendance;
        return (
          Icons.check_circle,
          via != null && via.viaRelay
              ? 'Marked present via ${via.relayedByName ?? 'a classmate'}.'
              : 'You are marked present.',
        );
      case CheckInStep.failed:
        return (Icons.error_outline, c.error ?? 'Check in failed.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller!;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Check in')),
      body: _permissionError != null
          ? CenteredMessage(
              icon: Icons.bluetooth_disabled,
              message: _permissionError!,
              actions: [
                FilledButton(onPressed: _start, child: const Text('Try again')),
              ],
            )
          : ListenableBuilder(
              listenable: c,
              builder: (context, _) {
                final (icon, text) = _describe(c);
                final done = c.step == CheckInStep.done;
                final failed = c.step == CheckInStep.failed;
                final color = failed
                    ? theme.colorScheme.error
                    : (done
                          ? theme.colorScheme.onSurface
                          : theme.colorScheme.onSurfaceVariant);
                return ListView(
                  padding: const EdgeInsets.all(24),
                  children: [
                    const SizedBox(height: 24),
                    Center(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 300),
                        child: c.isBusy
                            ? const ClassLinkMark(size: 96, animate: true)
                            : Icon(
                                icon,
                                key: ValueKey(icon),
                                size: 96,
                                color: color,
                              ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 250),
                      child: TypeIn(
                        text,
                        key: ValueKey(text),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    const SizedBox(height: 24),
                    if (c.roomCode != null)
                      _InfoRow(
                        label: 'Room code',
                        value: c.roomCode!,
                        hint: 'Should match the teacher\'s screen',
                      ),
                    if (c.lastMedianRssi != null)
                      _InfoRow(
                        label: 'Your signal',
                        value: '${c.lastMedianRssi} dBm',
                        hint: c.thresholdDbm == null
                            ? null
                            : 'Needs ${c.thresholdDbm} dBm or stronger',
                      ),
                    if (done && c.result != null) ...[
                      _InfoRow(
                        label: 'Recorded at',
                        value: TimeOfDay.fromDateTime(
                          c.result!.attendance.recordedAt.toLocal(),
                        ).format(context),
                      ),
                      _InfoRow(
                        label: 'Marked via',
                        value: c.result!.attendance.viaRelay
                            ? 'Classmate'
                            : 'Teacher',
                        hint: c.result!.attendance.viaRelay
                            ? c.result!.attendance.relayedByName
                            : null,
                      ),
                      if (c.authMethod != null)
                        _InfoRow(
                          label: 'Verified with',
                          value: authMethodLabel(c.authMethod),
                        ),
                    ],
                    if (_relay != null) ...[
                      const SizedBox(height: 8),
                      _RelayCard(relay: _relay!),
                    ],
                    const SizedBox(height: 16),
                    _EvaluationCard(
                      settings: AppScope.of(context).evaluation,
                      locked: c.isBusy,
                      status: _evalStatus,
                    ),
                    const SizedBox(height: 16),
                    if (c.isBusy)
                      OutlinedButton(
                        onPressed: c.cancel,
                        child: const Text('Cancel'),
                      )
                    else if (done)
                      FilledButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Done'),
                      )
                    else
                      ListenableBuilder(
                        listenable: AppScope.of(context).evaluation,
                        builder: (context, _) => FilledButton(
                          onPressed: AppScope.of(context).evaluation.ready
                              ? _start
                              : null,
                          child: Text(failed ? 'Try again' : 'Start check in'),
                        ),
                      ),
                  ],
                );
              },
            ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  final String? hint;

  const _InfoRow({required this.label, required this.value, this.hint});

  @override
  Widget build(BuildContext context) => ListTile(
    title: Text(label),
    subtitle: hint == null ? null : Text(hint!),
    trailing: Text(value, style: Theme.of(context).textTheme.titleMedium),
  );
}

class _RelayCard extends StatelessWidget {
  final RelayController relay;
  const _RelayCard({required this.relay});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: relay,
      builder: (context, _) {
        final String title;
        final String body;
        switch (relay.phase) {
          case RelayPhase.starting:
            title = 'Helping classmates further back';
            body = 'Starting…';
          case RelayPhase.relaying:
            title = 'Helping classmates further back';
            final n = relay.readsServed;
            body =
                'Classmates out of the teacher\'s range check in through '
                'your phone until class ends, even if you leave this screen '
                'or sign out. Keep ClassLink open in the background. '
                '$n ${n == 1 ? 'read' : 'reads'} so far.';
          case RelayPhase.stopped:
            title = 'Not helping classmates';
            body = relay.message ?? 'Stopped.';
          case RelayPhase.failed:
            title = 'Could not help classmates';
            body = relay.message ?? 'Bluetooth did not start.';
        }
        return Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
            child: Row(
              children: [
                Icon(
                  relay.isActive ? Icons.cell_tower : Icons.portable_wifi_off,
                  color: relay.isActive
                      ? theme.colorScheme.onSurface
                      : theme.colorScheme.outline,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.titleSmall),
                      const SizedBox(height: 2),
                      Text(body, style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
                if (relay.phase == RelayPhase.failed)
                  TextButton(
                    onPressed: relay.start,
                    child: const Text('Retry'),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The evaluation switch: label where the tester stands and what should
/// happen, so each attempt becomes a row in the evaluation CSV.
class _EvaluationCard extends StatefulWidget {
  final EvaluationSettings settings;
  final bool locked;
  final String? status;

  const _EvaluationCard({
    required this.settings,
    required this.locked,
    required this.status,
  });

  @override
  State<_EvaluationCard> createState() => _EvaluationCardState();
}

class _EvaluationCardState extends State<_EvaluationCard> {
  late final TextEditingController _room = TextEditingController(
    text: widget.settings.room,
  );

  @override
  void dispose() {
    _room.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Evaluation run'),
                subtitle: const Text(
                  'Record timings and the result for the project report.',
                ),
                value: s.enabled,
                onChanged: widget.locked ? null : (v) => s.enabled = v,
              ),
              if (s.enabled) ...[
                TextField(
                  controller: _room,
                  enabled: !widget.locked,
                  decoration: const InputDecoration(
                    labelText: 'Room',
                    hintText: 'For example LT-101',
                  ),
                  textInputAction: TextInputAction.done,
                  onChanged: (v) => s.room = v,
                ),
                const SizedBox(height: 12),
                Text('Where you stand', style: theme.textTheme.labelLarge),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final entry in evaluationPositions.entries)
                      ChoiceChip(
                        label: Text(entry.value),
                        selected: s.position == entry.key,
                        onSelected: widget.locked
                            ? null
                            : (_) => s.position = entry.key,
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Should it be accepted?',
                  style: theme.textTheme.labelLarge,
                ),
                const SizedBox(height: 4),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'accept', label: Text('Accept')),
                    ButtonSegment(value: 'reject', label: Text('Reject')),
                  ],
                  selected: {s.expected},
                  onSelectionChanged: widget.locked
                      ? null
                      : (v) => s.expected = v.first,
                ),
              ],
              if (widget.status != null) ...[
                const SizedBox(height: 8),
                Text(widget.status!, style: theme.textTheme.bodySmall),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
