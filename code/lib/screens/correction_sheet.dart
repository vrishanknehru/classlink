import 'package:material_ui/material_ui.dart';

import 'widgets.dart';

/// Ask the teacher for a mark and a reason. Returns (present, reason), or
/// null when dismissed. The reason goes to the audit log.
Future<(bool, String)?> showCorrectionSheet(
  BuildContext context, {
  required String studentName,
  required bool present,
  String? when,
}) => showModalBottomSheet<(bool, String)>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) =>
      _CorrectionSheet(name: studentName, initialPresent: present, when: when),
);

class _CorrectionSheet extends StatefulWidget {
  final String name;
  final bool initialPresent;
  final String? when;
  const _CorrectionSheet({
    required this.name,
    required this.initialPresent,
    this.when,
  });

  @override
  State<_CorrectionSheet> createState() => _CorrectionSheetState();
}

class _CorrectionSheetState extends State<_CorrectionSheet> {
  late bool _present = widget.initialPresent;
  final _reason = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  void _save() {
    final reason = _reason.text.trim();
    if (reason.length < 5) {
      setState(() => _error = 'Write at least 5 characters.');
      return;
    }
    Navigator.of(context).pop((_present, reason));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        24,
        0,
        24,
        24 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Mark ${widget.name}', style: theme.textTheme.titleLarge),
          if (widget.when != null)
            Text(widget.when!, style: theme.textTheme.bodySmall),
          const SizedBox(height: 16),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(
                value: true,
                label: Text('Present'),
                icon: Icon(Icons.check),
              ),
              ButtonSegment(
                value: false,
                label: Text('Absent'),
                icon: Icon(Icons.close),
              ),
            ],
            selected: {_present},
            onSelectionChanged: (s) => setState(() => _present = s.first),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _reason,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Reason',
              hintText: 'Phone battery died, seen in class',
              helperText: 'Required. Saved in the audit log.',
            ),
            onSubmitted: (_) => _save(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            ErrorText(_error!),
          ],
          const SizedBox(height: 16),
          FilledButton(onPressed: _save, child: const Text('Save')),
        ],
      ),
    );
  }
}
