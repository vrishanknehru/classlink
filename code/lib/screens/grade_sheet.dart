import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';
import '../api/assignment_models.dart';
import '../app_services.dart';
import 'assignment_widgets.dart';
import 'widgets.dart';

/// Download one submission and give it marks and feedback.
Future<void> showGradeSheet(
  BuildContext context, {
  required Assignment assignment,
  required SubmissionRow row,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _GradeSheet(assignment: assignment, row: row),
);

class _GradeSheet extends StatefulWidget {
  final Assignment assignment;
  final SubmissionRow row;
  const _GradeSheet({required this.assignment, required this.row});

  @override
  State<_GradeSheet> createState() => _GradeSheetState();
}

class _GradeSheetState extends State<_GradeSheet> {
  Submission get submission => widget.row.submission!;

  late final _marks = TextEditingController(
    text: submission.isGraded ? formatMarks(submission.marks!) : '',
  );
  late final _feedback = TextEditingController(text: submission.feedback);
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _marks.dispose();
    _feedback.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final marks = double.tryParse(_marks.text.trim());
    final max = widget.assignment.maxMarks;
    if (marks == null || marks < 0 || marks > max) {
      setState(() => _error = 'Enter marks from 0 to $max.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await AppScope.of(context).api.gradeSubmission(
        submission,
        marks: marks,
        feedback: _feedback.text.trim(),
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
  Widget build(BuildContext context) {
    final api = AppScope.of(context).api;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        24,
        0,
        24,
        24 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.row.fullName,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          DownloadTile(
            label: submission.late ? 'Late submission' : 'Submission',
            file: submission.file,
            fetch: () => api.submissionFile(submission.id),
          ),
          if (submission.note.isNotEmpty) Text('Note: ${submission.note}'),
          const SizedBox(height: 12),
          TextField(
            controller: _marks,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Marks out of ${widget.assignment.maxMarks}',
            ),
          ),
          TextField(
            controller: _feedback,
            maxLength: 2000,
            minLines: 2,
            maxLines: 5,
            decoration: const InputDecoration(labelText: 'Feedback (optional)'),
          ),
          if (_error != null) ErrorText(_error!),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy ? null : _save,
            child: Text(_busy ? 'Saving…' : 'Save marks'),
          ),
        ],
      ),
    );
  }
}
