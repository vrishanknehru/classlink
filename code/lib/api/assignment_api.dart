part of 'api_client.dart';

/// Files take longer than other calls, especially on a cold server.
const _fileTimeout = Duration(seconds: 90);

Map<String, String> _filePayload(PickedUpload file) => {
  'filename': file.filename,
  'data_base64': base64Encode(file.bytes),
};

/// Assignment routes.
extension AssignmentApi on ClassLinkApi {
  Future<List<AssignmentSummary>> classroomAssignments(
    String classroomId,
  ) async =>
      (await _getList('/v1/classrooms/$classroomId/assignments'))
          .map(AssignmentSummary.fromJson)
          .toList();

  Future<List<MyAssignment>> myAssignments(String classroomId) async =>
      (await _getList('/v1/classrooms/$classroomId/my-assignments'))
          .map(MyAssignment.fromJson)
          .toList();

  Future<void> createAssignment(
    String classroomId, {
    required String title,
    required String description,
    required DateTime dueAt,
    required int maxMarks,
    PickedUpload? attachment,
  }) async {
    await _raw(
      'POST',
      '/v1/classrooms/$classroomId/assignments',
      {
        'title': title,
        'description': description,
        'due_at': dueAt.toUtc().toIso8601String(),
        'max_marks': maxMarks,
        if (attachment != null) 'attachment': _filePayload(attachment),
      },
      true,
      _fileTimeout,
    );
  }

  Future<void> submitAssignment(
    String assignmentId, {
    required PickedUpload file,
    required String note,
  }) async {
    await _raw(
      'PUT',
      '/v1/assignments/$assignmentId/submission',
      {'note': note, 'file': _filePayload(file)},
      true,
      _fileTimeout,
    );
  }

  Future<List<SubmissionRow>> submissions(String assignmentId) async =>
      (await _getList('/v1/assignments/$assignmentId/submissions'))
          .map(SubmissionRow.fromJson)
          .toList();

  Future<void> gradeSubmission(
    Submission submission, {
    required double marks,
    required String feedback,
  }) async {
    await _send('PUT', '/v1/submissions/${submission.id}/grade', {
      'marks': marks,
      'feedback': feedback,
      'submitted_at': submission.submittedAtRaw,
    });
  }

  Future<Uint8List> assignmentFile(String assignmentId) =>
      _download('/v1/assignments/$assignmentId/file');

  Future<Uint8List> submissionFile(String submissionId) =>
      _download('/v1/submissions/$submissionId/file');

  Future<Uint8List> exportAssignmentXlsx(String assignmentId) =>
      _download('/v1/assignments/$assignmentId/export.xlsx');

  Future<Uint8List> _download(String path) async =>
      (await _raw('GET', path, null, true, _fileTimeout)).bodyBytes;
}
