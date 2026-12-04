import 'dart:convert';

import 'package:classlink/api/api_client.dart';
import 'package:classlink/api/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, Object?> _profile(String role, {String? roll}) => {
  'id': 'u-1',
  'role': role,
  'full_name': 'Ada Lovelace',
  'roll_number': roll,
  'email': 'ada@example.edu',
};

void main() {
  final requests = <http.Request>[];
  late ClassLinkApi api;

  void serve(Object body, [int status = 200]) {
    requests.clear();
    api = ClassLinkApi(
      baseUrl: 'https://api.test',
      tokenProvider: () async => 'tok',
      client: MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode(body), status);
      }),
    );
  }

  test('profiles parse all three roles', () {
    expect(Profile.fromJson(_profile('admin')).isAdmin, isTrue);
    expect(Profile.fromJson(_profile('teacher')).isTeacher, isTrue);
    final student = Profile.fromJson(_profile('student', roll: '1'));
    expect(student.role, Role.student);
    expect(student.isAdmin || student.isTeacher, isFalse);
  });

  test('searchUsers encodes the query and leaves it out when empty', () async {
    serve([_profile('student', roll: '7')]);
    final found = await api.searchUsers(' ada l ');
    expect(requests.single.url.path, '/v1/admin/users');
    expect(requests.single.url.queryParameters, {'q': 'ada l'});
    expect(found.single.rollNumber, '7');

    serve(<Object>[]);
    await api.searchUsers('');
    expect(requests.single.url.query, isEmpty);
  });

  test('setRole sends the role and a trimmed roll number', () async {
    serve(_profile('student', roll: 'R1'));
    final p = await api.setRole('u-1', Role.student, rollNumber: ' R1 ');
    final r = requests.single;
    expect(r.method, 'PUT');
    expect(r.url.path, '/v1/admin/users/u-1/role');
    expect(jsonDecode(r.body), {'role': 'student', 'roll_number': 'R1'});
    expect(p.role, Role.student);

    serve(_profile('teacher'));
    await api.setRole('u-1', Role.teacher, rollNumber: '  ');
    expect(jsonDecode(requests.single.body), {'role': 'teacher'});
  });

  test('admin refusals have their own messages', () async {
    serve({'detail': 'cannot_change_own_role'}, 409);
    await expectLater(
      api.setRole('u-1', Role.student),
      throwsA(
        isA<ApiException>().having(
          (e) => e.message,
          'message',
          'You cannot change your own role.',
        ),
      ),
    );
    serve({'detail': 'admin_only'}, 403);
    await expectLater(
      api.searchUsers('x'),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 'admin_only')),
    );
  });

  test('auditEvents parses the log', () async {
    serve([
      {
        'id': 9,
        'action': 'role_changed',
        'actor_id': 'a-1',
        'actor_name': 'Admin',
        'subject_type': 'profile',
        'subject_id': 'u-1',
        'details': {'from': 'student', 'to': 'teacher'},
        'created_at': '2026-12-04T07:00:00Z',
      },
      {
        'id': 8,
        'action': 'role_changed',
        'actor_id': null,
        'actor_name': null,
        'subject_type': 'profile',
        'subject_id': 'u-2',
        'details': null,
        'created_at': '2026-12-04T06:00:00Z',
      },
    ]);
    final events = await api.auditEvents(limit: 20);
    expect(requests.single.url.queryParameters, {'limit': '20'});
    expect(events.first.details['to'], 'teacher');
    expect(events.first.createdAt, DateTime.utc(2026, 12, 4, 7));
    expect(events.last.actorName, isNull);
    expect(events.last.details, isEmpty);
  });

  test('roster and history rows carry the auth method', () {
    final row = RosterRow.fromJson({
      'student_id': 's',
      'full_name': 'A',
      'roll_number': '1',
      'status': 'present',
      'source': 'ble_claim',
      'median_rssi': -60,
      'recorded_at': '2026-12-04T07:00:00Z',
      'auth_method': 'biometric',
    });
    expect(row.authMethod, 'biometric');
    final history = HistoryRow.fromJson({
      'session_id': 's',
      'started_at': '2026-12-04T07:00:00Z',
      'ended_at': null,
      'status': 'present',
      'source': 'ble_claim',
      'median_rssi': -60,
      'relay_hop': 0,
      'relayed_by_name': null,
      'correction_reason': null,
      'auth_method': 'device_credential',
    });
    expect(history.authMethod, 'device_credential');
  });
}
