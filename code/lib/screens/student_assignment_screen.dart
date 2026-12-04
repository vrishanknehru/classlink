import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../api/assignment_models.dart';
import '../app_services.dart';
import '../util/upload_file.dart';
import 'assignment_widgets.dart';
import 'widgets.dart';

/// One assignment: read it, hand in a file, and see the marks.
class StudentAssignmentScreen extends StatefulWidget {
  final MyAssignment assignment;
  const StudentAssignmentScreen({super.key, required this.assignment});

  @override
  State<StudentAssignmentScreen> createState() =>
      _StudentAssignmentScreenState();
}

class _StudentAssignmentScreenState extends State<StudentAssignmentScreen> {
  final _note = TextEditingController();
  PickedUpload? _file;
  String? _error;
  bool _busy = false;

  MyAssignment get assignment => widget.assignment;

  @override
  void initState() {
    super.initState();
    _note.text = assignment.submission?.note ?? '';
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    try {
      final file = await pickUpload();
      if (file != null && mounted) {
        setState(() {
          _file = file;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = actionError(e));
    }
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await AppScope.of(context).api.submitAssignment(
        assignment.id,
        file: _file!,
        note: _note.text.trim(),
      );
      if (!mounted) return;
      showSnack(context, 'Submitted');
      Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = actionError(e);
          _busy = false;
        });
      }
    }
  }

  List<Widget> _handIn(Submission? previous) {
    final late = DateTime.now().isAfter(assignment.dueAt);
    return [
      SectionLabel(previous == null ? 'Hand in' : 'Replace your file'),
      if (late)
        const Text('The due date has passed. This will be marked late.'),
      ListTile(
        leading: const Icon(Icons.upload_file),
        title: Text(_file?.filename ?? 'Choose a file'),
        subtitle: const Text('Document, image, zip or code, up to 5 MB'),
        onTap: _busy ? null : _pick,
      ),
      TextField(
        controller: _note,
        maxLength: 1000,
        decoration: const InputDecoration(labelText: 'Note (optional)'),
      ),
      const SizedBox(height: 8),
      FilledButton(
        onPressed: _busy || _file == null ? null : _submit,
        child: Text(_busy ? 'Uploading…' : 'Submit'),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final api = AppScope.of(context).api;
    final submission = assignment.submission;
    return Scaffold(
      appBar: AppBar(title: Text(assignment.title)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Due ${formatWhen(context, assignment.dueAt)} · '
            '${assignment.maxMarks} marks',
          ),
          if (assignment.description.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(assignment.description),
          ],
          if (assignment.attachment != null)
            DownloadTile(
              label: 'From your teacher',
              file: assignment.attachment!,
              fetch: () => api.assignmentFile(assignment.id),
            ),
          if (submission != null) ...[
            const SectionLabel('Your submission'),
            Text(
              '${assignment.statusText(DateTime.now())} · '
              '${formatWhen(context, submission.submittedAt)}'
              '${submission.late && submission.isGraded ? ' · late' : ''}',
            ),
            DownloadTile(
              label: 'You sent',
              file: submission.file,
              fetch: () => api.submissionFile(submission.id),
            ),
            if (submission.feedback.isNotEmpty)
              Text('Feedback: ${submission.feedback}'),
          ],
          if (submission == null || !submission.isGraded)
            ..._handIn(submission),
          if (_error != null) ...[
            const SizedBox(height: 12),
            ErrorText(_error!),
          ],
        ],
      ),
    );
  }
}
