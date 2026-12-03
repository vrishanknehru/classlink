import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../attendance/check_in_controller.dart';
import '../attendance/relay_controller.dart';
import '../util/permissions.dart';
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

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller == null) {
      final services = AppScope.of(context);
      _controller = CheckInController(api: services.api, keys: services.keys)
        ..addListener(_maybeStartRelay);
      _start();
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_maybeStartRelay);
    _controller?.dispose();
    _relay?.dispose();
    super.dispose();
  }

  /// After a direct check in, serve a relay token so a classmate further
  /// back can check in through this phone. On by default; one hop only, so
  /// a phone that checked in through a relay never relays.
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
      _relay = RelayController(
        api: AppScope.of(context).api,
        sessionId: c.sessionId!,
      )..start();
    });
  }

  Future<void> _start() async {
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
                final color = done
                    ? Colors.green
                    : (failed
                          ? theme.colorScheme.error
                          : theme.colorScheme.primary);
                return ListView(
                  padding: const EdgeInsets.all(24),
                  children: [
                    const SizedBox(height: 24),
                    Icon(icon, size: 96, color: color),
                    const SizedBox(height: 16),
                    Text(
                      text,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium,
                    ),
                    if (c.isBusy) ...[
                      const SizedBox(height: 16),
                      const LinearProgressIndicator(),
                    ],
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
                    ],
                    if (_relay != null) ...[
                      const SizedBox(height: 8),
                      _RelayCard(relay: _relay!),
                    ],
                    const SizedBox(height: 24),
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
                      FilledButton(
                        onPressed: _start,
                        child: Text(failed ? 'Try again' : 'Start check in'),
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
                'Classmates out of the teacher\'s range can check in through '
                'your phone. Keep this screen open. '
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
                  color: relay.isActive ? theme.colorScheme.primary : null,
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
                if (relay.isActive)
                  TextButton(onPressed: relay.stop, child: const Text('Stop'))
                else if (relay.phase == RelayPhase.failed)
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
