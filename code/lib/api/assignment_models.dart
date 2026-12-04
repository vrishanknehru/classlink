/// Assignment shapes returned by the API.
library;

String formatMarks(double marks) =>
    marks == marks.roundToDouble() ? '${marks.round()}' : '$marks';

class FileInfo {
  final String filename;
  final int sizeBytes;

  const FileInfo({required this.filename, required this.sizeBytes});

  factory FileInfo.fromJson(Map<String, dynamic> j) => FileInfo(
    filename: j['filename'] as String,
    sizeBytes: j['size_bytes'] as int,
  );

  String get sizeLabel {
    if (sizeBytes < 1024) return '$sizeBytes B';
    if (sizeBytes < 1024 * 1024) return '${(sizeBytes / 1024).round()} KB';
    return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}

class Assignment {
  final String id;
  final String title;
  final String description;
  final DateTime dueAt;
  final int maxMarks;
  final FileInfo? attachment;

  Assignment.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      title = j['title'] as String,
      description = j['description'] as String,
      dueAt = DateTime.parse(j['due_at'] as String),
      maxMarks = j['max_marks'] as int,
      attachment = j['attachment'] == null
          ? null
          : FileInfo.fromJson(j['attachment'] as Map<String, dynamic>);
}

/// A teacher's view: the assignment and how far the class has got.
class AssignmentSummary extends Assignment {
  final int enrolled;
  final int submitted;
  final int graded;

  AssignmentSummary.fromJson(super.j)
    : enrolled = j['enrolled'] as int,
      submitted = j['submitted'] as int,
      graded = j['graded'] as int,
      super.fromJson();
}

class Submission {
  final String id;
  final String note;
  final FileInfo file;
  final DateTime submittedAt;

  /// As the server sent it. Grading echoes it back unchanged.
  final String submittedAtRaw;
  final bool late;
  final double? marks;
  final String feedback;

  Submission.fromJson(Map<String, dynamic> j)
    : id = j['id'] as String,
      note = j['note'] as String,
      file = FileInfo.fromJson(j['file'] as Map<String, dynamic>),
      submittedAt = DateTime.parse(j['submitted_at'] as String),
      submittedAtRaw = j['submitted_at'] as String,
      late = j['late'] as bool,
      marks = (j['marks'] as num?)?.toDouble(),
      feedback = j['feedback'] as String;

  bool get isGraded => marks != null;
}

/// A student's view: the assignment and their own submission.
class MyAssignment extends Assignment {
  final Submission? submission;

  MyAssignment.fromJson(super.j)
    : submission = j['submission'] == null
          ? null
          : Submission.fromJson(j['submission'] as Map<String, dynamic>),
      super.fromJson();

  String statusText(DateTime now) {
    final s = submission;
    if (s == null) return now.isAfter(dueAt) ? 'Overdue' : 'Not submitted';
    if (s.isGraded) return 'Marked: ${formatMarks(s.marks!)} of $maxMarks';
    return s.late ? 'Submitted late' : 'Submitted';
  }
}

/// One enrolled student in a teacher's submissions list.
class SubmissionRow {
  final String studentId;
  final String fullName;
  final String? rollNumber;
  final Submission? submission;

  SubmissionRow.fromJson(Map<String, dynamic> j)
    : studentId = j['student_id'] as String,
      fullName = j['full_name'] as String,
      rollNumber = j['roll_number'] as String?,
      submission = j['submission'] == null
          ? null
          : Submission.fromJson(j['submission'] as Map<String, dynamic>);
}
