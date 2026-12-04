import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../api/models.dart';
import '../app_services.dart';
import '../util/upload_file.dart';
import 'assignment_widgets.dart';
import 'widgets.dart';

const _defaultMaxMarks = 10;

/// A teacher sets a new assignment.
class NewAssignmentScreen extends StatefulWidget {
  final Classroom classroom;
  const NewAssignmentScreen({super.key, required this.classroom});

  @override
  State<NewAssignmentScreen> createState() => _NewAssignmentScreenState();
}

class _NewAssignmentScreenState extends State<NewAssignmentScreen> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _marks = TextEditingController(text: '$_defaultMaxMarks');
  DateTime? _due;
  PickedUpload? _attachment;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _marks.dispose();
    super.dispose();
  }

  Future<void> _pickDue() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _due ?? now.add(const Duration(days: 7)),
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 23, minute: 59),
    );
    if (time == null || !mounted) return;
    setState(() {
      _due = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    });
  }

  Future<void> _pickFile() async {
    try {
      final file = await pickUpload();
      if (file != null && mounted) setState(() => _attachment = file);
    } catch (e) {
      if (mounted) setState(() => _error = actionError(e));
    }
  }

  String? _problem() {
    if (_title.text.trim().isEmpty) return 'Give the assignment a title.';
    if (_due == null) return 'Pick a due date.';
    if (!_due!.isAfter(DateTime.now())) return 'Pick a due date in the future.';
    final marks = int.tryParse(_marks.text.trim());
    if (marks == null || marks < 1 || marks > 1000) {
      return 'Maximum marks must be a whole number from 1 to 1000.';
    }
    return null;
  }

  Future<void> _save() async {
    final problem = _problem();
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await AppScope.of(context).api.createAssignment(
        widget.classroom.id,
        title: _title.text.trim(),
        description: _description.text.trim(),
        dueAt: _due!,
        maxMarks: int.parse(_marks.text.trim()),
        attachment: _attachment,
      );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = actionError(e);
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('New assignment')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        TextField(
          controller: _title,
          maxLength: 150,
          decoration: const InputDecoration(labelText: 'Title'),
        ),
        TextField(
          controller: _description,
          maxLength: 4000,
          minLines: 3,
          maxLines: 8,
          decoration: const InputDecoration(labelText: 'Instructions'),
        ),
        TextField(
          controller: _marks,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Maximum marks'),
        ),
        const SizedBox(height: 12),
        ListTile(
          leading: const Icon(Icons.event_outlined),
          title: Text(
            _due == null
                ? 'Pick due date'
                : 'Due ${formatWhen(context, _due!)}',
          ),
          onTap: _busy ? null : _pickDue,
        ),
        ListTile(
          leading: const Icon(Icons.attach_file),
          title: Text(_attachment?.filename ?? 'Attach a file (optional)'),
          subtitle: const Text('Up to 5 MB'),
          trailing: _attachment == null
              ? null
              : IconButton(
                  tooltip: 'Remove file',
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() => _attachment = null),
                ),
          onTap: _busy ? null : _pickFile,
        ),
        if (_error != null) ...[const SizedBox(height: 12), ErrorText(_error!)],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(_busy ? 'Publishing…' : 'Publish assignment'),
        ),
      ],
    ),
  );
}
