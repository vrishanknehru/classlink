import 'dart:convert';
import 'dart:typed_data';

import 'package:classlink/api/api_client.dart';
import 'package:classlink/api/assignment_models.dart';
import 'package:classlink/app_services.dart';
import 'package:classlink/config.dart';
import 'package:classlink/screens/student_assignments_screen.dart';
import 'package:classlink/util/secure_store.dart';
import 'package:classlink/util/upload_file.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

const _submittedAt = '2026-12-05T10:00:00.123456Z';

Map<String, Object?> _submission({num? marks, bool late = false}) => {
  'id': 's1',
  'note': 'done',
  'file': {'filename': 'work.pdf', 'size_bytes': 2048},
  'submitted_at': _submittedAt,
  'late': late,
  'marks': marks,
  'feedback': marks == null ? '' : 'Good',
  'graded_at': marks == null ? null : _submittedAt,
};

Map<String, Object?> _assignment(
  String title, {
  Map<String, Object?>? submission,
}) => {
  'id': 'a-$title',
  'classroom_id': 'c1',
  'title': title,
  'description': 'Draw it',
  'due_at': '2099-01-01T00:00:00Z',
  'max_marks': 20,
  'attachment': null,
  'submission': submission,
};

ClassLinkApi _api(MockClientHandler handler) => ClassLinkApi(
  baseUrl: 'https://api.test',
  tokenProvider: () async => 'tok',
  client: MockClient(handler),
);

void main() {
  test('parses a marked submission', () {
    final a = MyAssignment.fromJson(
      _assignment('Lab', submission: _submission(marks: 17.5, late: true)),
    );
    expect(a.submission!.marks, 17.5);
    expect(a.submission!.isGraded, isTrue);
    expect(a.submission!.late, isTrue);
    expect(a.submission!.file.sizeLabel, '2 KB');
  });

  test('status text covers each state', () {
    String status(Map<String, Object?>? s) =>
        MyAssignment.fromJson(_assignment('Lab', submission: s))
            .statusText(DateTime.utc(2026, 12, 5));
    expect(status(null), 'Not submitted');
    expect(status(_submission()), 'Submitted');
    expect(status(_submission(late: true)), 'Submitted late');
    expect(status(_submission(marks: 18)), 'Marked: 18 of 20');
    final overdue = MyAssignment.fromJson(_assignment('Lab'));
    expect(overdue.statusText(DateTime.utc(2100)), 'Overdue');
  });

  test('upload checks mirror the server limits', () {
    expect(uploadProblem('a.pdf', 10), isNull);
    expect(uploadProblem('a.exe', 10), 'file_type_not_allowed');
    expect(uploadProblem('noextension', 10), 'file_type_not_allowed');
    expect(uploadProblem('a.pdf', 0), 'file_empty');
    expect(uploadProblem('a.pdf', maxUploadBytes + 1), 'file_too_large');
  });

  test('submitting sends the file as base64', () async {
    late http.Request seen;
    final api = _api((request) async {
      seen = request;
      return http.Response(jsonEncode(_submission()), 200);
    });
    await api.submitAssignment(
      'a1',
      file: PickedUpload('work.pdf', Uint8List.fromList([1, 2, 3])),
      note: 'done',
    );
    expect(seen.method, 'PUT');
    expect(seen.url.path, '/v1/assignments/a1/submission');
    expect(jsonDecode(seen.body), {
      'note': 'done',
      'file': {'filename': 'work.pdf', 'data_base64': 'AQID'},
    });
  });

  test('grading echoes the submission time exactly', () async {
    late http.Request seen;
    final api = _api((request) async {
      seen = request;
      return http.Response(jsonEncode(_submission(marks: 15)), 200);
    });
    await api.gradeSubmission(
      Submission.fromJson(_submission()),
      marks: 15,
      feedback: 'Good',
    );
    expect(jsonDecode(seen.body)['submitted_at'], _submittedAt);
  });

  test('creating an assignment sends the deadline in UTC', () async {
    late http.Request seen;
    final api = _api((request) async {
      seen = request;
      return http.Response(jsonEncode(_assignment('Lab')), 201);
    });
    await api.createAssignment(
      'c1',
      title: 'Lab',
      description: '',
      dueAt: DateTime.utc(2099).toLocal(),
      maxMarks: 20,
    );
    final body = jsonDecode(seen.body) as Map<String, dynamic>;
    expect(body['due_at'], '2099-01-01T00:00:00.000Z');
    expect(body.containsKey('attachment'), isFalse);
  });

  testWidgets('students see each assignment with its status', (tester) async {
    final base = AppServices.create(
      config: const AppConfig(
        apiBaseUrl: 'https://api.test',
        supabaseUrl: '',
        supabaseAnonKey: '',
      ),
      store: MemoryStore(),
    );
    final services = AppServices(
      config: base.config,
      store: base.store,
      auth: base.auth,
      keys: base.keys,
      deviceKey: base.deviceKey,
      api: _api(
        (_) async => http.Response(
          jsonEncode([
            _assignment('Lab one', submission: _submission(marks: 18)),
            _assignment('Lab two'),
          ]),
          200,
        ),
      ),
    );
    await tester.pumpWidget(
      AppScope(
        services: services,
        child: const MaterialApp(
          home: StudentAssignmentsScreen(
            classroomId: 'c1',
            classroomName: 'SE',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Lab one'), findsOneWidget);
    expect(find.textContaining('Marked: 18 of 20'), findsOneWidget);
    expect(find.textContaining('Not submitted'), findsOneWidget);
  });
}
