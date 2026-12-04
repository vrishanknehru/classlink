import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../util/upload_file.dart';
import 'assignment_models.dart';
import 'models.dart';

part 'assignment_api.dart';

/// An error from the ClassLink API, with the server's machine readable code
/// (for example `not_enrolled` or `teacher_only`) and a sentence to show.
class ApiException implements Exception {
  final int statusCode;
  final String code;

  const ApiException(this.statusCode, this.code);

  /// True for the 409 attendance rejections listed in SRS section 4.
  bool get isRejection => statusCode == 409;

  /// True when the request never got an answer (offline, timeout).
  bool get isNetwork => statusCode == 0;

  String get message => friendlyMessage(code);

  @override
  String toString() => message;
}

String friendlyMessage(String code) {
  switch (code) {
    case 'network_error':
      return 'Could not reach the ClassLink server. Check your internet and retry.';
    case 'signed_out':
      return 'Your sign in expired. Please sign in again.';
    case 'invalid_token':
      return 'That classroom signal is not valid. Move closer and retry.';
    case 'token_expired':
      return 'The classroom code changed while checking in. Retry.';
    case 'session_not_active':
      return 'This class session is not running.';
    case 'not_enrolled':
      return 'You have not joined this classroom. Join it with the code first.';
    case 'no_device_bound':
      return 'This phone is not registered to your account. Sign out and in again.';
    case 'challenge_unknown':
    case 'challenge_expired':
    case 'token_mismatch':
    case 'nonce_reused':
      return 'The check in took too long. Retry.';
    case 'claim_stale':
      return 'Your phone clock looks wrong. Set it to automatic time and retry.';
    case 'too_few_samples':
      return 'Not enough Bluetooth readings. Stay still near the teacher and retry.';
    case 'rssi_below_threshold':
      return 'You look too far from the teacher. Move closer and retry.';
    case 'bad_signature':
      return 'This phone\'s key does not match your account. Sign out and in again.';
    case 'duplicate':
      return 'You are already marked for this session.';
    case 'profile_required':
      return 'Finish setting up your profile first.';
    case 'teacher_only':
      return 'Only teachers can do that.';
    case 'student_only':
      return 'Only students can do that.';
    case 'roll_number_required':
      return 'Students need a roll number.';
    case 'unknown_join_code':
      return 'No classroom has that join code.';
    case 'active_session_exists':
      return 'This classroom already has a session running.';
    case 'no_active_session':
      return 'This classroom has no session running.';
    case 'session_not_found':
    case 'classroom_not_found':
      return 'Not found, or it belongs to another teacher.';
    case 'session_already_ended':
      return 'This session has already ended.';
    case 'student_not_enrolled':
      return 'That student is not in this classroom.';
    case 'relay_not_allowed':
      return 'That classmate\'s phone can no longer relay. Move nearer the teacher.';
    case 'student_not_found':
      return 'That student is not in this classroom.';
    case 'admin_only':
      return 'Only admins can do that.';
    case 'cannot_change_own_role':
      return 'You cannot change your own role.';
    case 'cannot_change_admin':
      return 'Admin accounts are set on the server, not here.';
    case 'user_not_found':
      return 'That account no longer exists.';
    case 'invalid_public_key':
      return 'The server rejected this phone\'s key.';
    case 'due_date_in_past':
      return 'Pick a due date in the future.';
    case 'file_type_not_allowed':
      return 'That file type is not allowed. Use a document, image, zip or code file.';
    case 'file_empty':
      return 'That file is empty.';
    case 'file_too_large':
      return 'That file is over 5 MB.';
    case 'file_not_base64':
      return 'The file did not upload correctly. Retry.';
    case 'already_graded':
      return 'This has been marked, so it cannot be replaced.';
    case 'submission_changed':
      return 'The student replaced this file. Reload and mark the new one.';
    case 'marks_above_maximum':
      return 'Marks cannot be more than the maximum.';
    case 'assignment_not_found':
    case 'submission_not_found':
    case 'file_not_found':
      return 'That is no longer available.';
    case 'invalid_request':
      return 'Check what you entered and retry.';
    default:
      return 'Something went wrong ($code).';
  }
}

/// Typed calls for every route the app uses. [tokenProvider] returns the
/// current bearer token, refreshing it if needed, or null when signed out.
class ClassLinkApi {
  final String baseUrl;
  final Future<String?> Function() tokenProvider;
  final http.Client _http;
  final Duration timeout;

  ClassLinkApi({
    required this.baseUrl,
    required this.tokenProvider,
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
  }) : _http = client ?? http.Client();

  // Accounts.

  Future<Profile> me() async => Profile.fromJson(await _get('/v1/me'));

  Future<Profile> createProfile({
    required String fullName,
    String? rollNumber,
  }) async => Profile.fromJson(
    await _send('POST', '/v1/profile', {
      'full_name': fullName,
      if (rollNumber != null && rollNumber.isNotEmpty)
        'roll_number': rollNumber,
    }),
  );

  Future<List<Classroom>> classrooms() async =>
      (await _getList('/v1/classrooms')).map(Classroom.fromJson).toList();

  Future<Classroom> createClassroom(String name) async =>
      Classroom.fromJson(await _send('POST', '/v1/classrooms', {'name': name}));

  Future<Classroom> joinClassroom(String joinCode) async => Classroom.fromJson(
    await _send('POST', '/v1/classrooms/join', {'join_code': joinCode}),
  );

  Future<void> bindDevice({
    required String publicKeyBase64,
    String? label,
  }) async {
    await _send('PUT', '/v1/devices/me', {
      'public_key': publicKeyBase64,
      'label': label,
    });
  }

  // Teacher.

  Future<SessionInfo> startSession(String classroomId) async =>
      SessionInfo.fromJson(
        await _send('POST', '/v1/sessions', {'classroom_id': classroomId}),
      );

  /// The classroom's running session, so this phone can resume one that
  /// another phone started.
  Future<SessionInfo> activeSession(String classroomId) async =>
      SessionInfo.fromJson(
        await _get('/v1/classrooms/$classroomId/sessions/active'),
      );

  Future<SessionInfo> endSession(String sessionId) async =>
      SessionInfo.fromJson(
        await _send('POST', '/v1/sessions/$sessionId/end', const {}),
      );

  Future<SessionToken> currentToken(String sessionId) async =>
      SessionToken.fromJson(await _get('/v1/sessions/$sessionId/token'));

  Future<List<RosterRow>> roster(String sessionId) async =>
      (await _getList('/v1/sessions/$sessionId/roster'))
          .map(RosterRow.fromJson)
          .toList();

  Future<AttendanceRecord> correct({
    required String sessionId,
    required String studentId,
    required bool present,
    required String reason,
  }) async => AttendanceRecord.fromJson(
    await _send('POST', '/v1/sessions/$sessionId/corrections', {
      'student_id': studentId,
      'status': present ? 'present' : 'absent',
      'reason': reason,
    }),
  );

  Future<String> exportCsv(String sessionId) async {
    final response = await _raw('GET', '/v1/sessions/$sessionId/export.csv');
    return utf8.decode(response.bodyBytes);
  }

  /// One session as an Excel workbook, built by the server.
  Future<Uint8List> exportSessionXlsx(String sessionId) async =>
      (await _raw('GET', '/v1/sessions/$sessionId/export.xlsx')).bodyBytes;

  /// The whole classroom (summary and register) as an Excel workbook.
  Future<Uint8List> exportClassroomXlsx(String classroomId) async =>
      (await _raw('GET', '/v1/classrooms/$classroomId/export.xlsx')).bodyBytes;

  /// Enrolled students with their attendance, lowest percentage first.
  Future<List<StudentStats>> classroomStudents(String classroomId) async =>
      (await _getList('/v1/classrooms/$classroomId/students'))
          .map(StudentStats.fromJson)
          .toList();

  Future<StudentReport> studentReport(
    String classroomId,
    String studentId,
  ) async => StudentReport.fromJson(
    await _get('/v1/classrooms/$classroomId/students/$studentId'),
  );

  /// Ended sessions, newest first.
  Future<List<PastSession>> pastSessions(String classroomId) async =>
      (await _getList('/v1/classrooms/$classroomId/sessions'))
          .map(PastSession.fromJson)
          .toList();

  // Student.

  /// The signed in student's attendance in each of their classrooms.
  Future<List<ClassroomAttendance>> myAttendance() async =>
      (await _getList('/v1/me/attendance'))
          .map(ClassroomAttendance.fromJson)
          .toList();

  /// The relay token this phone should serve now, after a direct check in.
  Future<SessionToken> relayToken(String sessionId) async =>
      SessionToken.fromJson(
        await _get('/v1/attendance/sessions/$sessionId/relay-token'),
      );

  /// The same relay token, fetched with the grant from [relayToken] and no
  /// sign in, so relaying carries on after the student signs out.
  Future<SessionToken> relayTokenByGrant(String grant) async =>
      SessionToken.fromJson(
        _decodeObject(
          await _raw(
            'GET',
            '/v1/attendance/relay/${Uri.encodeComponent(grant)}',
            null,
            false,
          ),
        ),
      );

  Future<Challenge> challenge(String tokenHex) async => Challenge.fromJson(
    await _send('POST', '/v1/attendance/challenge', {'token_hex': tokenHex}),
  );

  Future<ClaimResult> claim({
    required String nonce,
    required String tokenHex,
    required int medianRssi,
    required int sampleCount,
    required DateTime observedAt,
    required String signatureBase64,
    required String authMethod,
  }) async => ClaimResult.fromJson(
    await _send('POST', '/v1/attendance/claim', {
      'nonce': nonce,
      'token_hex': tokenHex,
      'median_rssi': medianRssi,
      'sample_count': sampleCount,
      // Whole seconds, matching the signed message exactly.
      'observed_at': DateTime.fromMillisecondsSinceEpoch(
        observedAt.toUtc().millisecondsSinceEpoch ~/ 1000 * 1000,
        isUtc: true,
      ).toIso8601String(),
      'signature': signatureBase64,
      'auth_method': authMethod,
    }),
  );

  // Admin.

  /// Up to 50 accounts whose name, email or roll number contains [query].
  Future<List<Profile>> searchUsers(String query) async {
    final q = Uri.encodeQueryComponent(query.trim());
    return (await _getList('/v1/admin/users${q.isEmpty ? '' : '?q=$q'}'))
        .map(Profile.fromJson)
        .toList();
  }

  /// Make an account a teacher or a student. Students need a roll number.
  Future<Profile> setRole(
    String userId,
    Role role, {
    String? rollNumber,
  }) async => Profile.fromJson(
    await _send('PUT', '/v1/admin/users/$userId/role', {
      'role': role.name,
      if (rollNumber != null && rollNumber.trim().isNotEmpty)
        'roll_number': rollNumber.trim(),
    }),
  );

  Future<List<AuditEvent>> auditEvents({int limit = 100}) async =>
      (await _getList('/v1/admin/audit?limit=$limit'))
          .map(AuditEvent.fromJson)
          .toList();

  // Evaluation.

  /// Tell the server when this phone actually started advertising. Only the
  /// first report counts; discovery latency is measured from it.
  Future<void> advertisingStarted(String sessionId) async {
    await _send(
      'POST',
      '/v1/sessions/$sessionId/advertising-started',
      const {},
    );
  }

  /// Store one labelled evaluation attempt (student, evaluation switch on).
  Future<void> addEvaluationRun(Map<String, Object?> run) async {
    await _send('POST', '/v1/evaluation/runs', run);
  }

  /// Evaluation runs for the teacher's sessions (all sessions for admins).
  Future<String> evaluationCsv() async =>
      utf8.decode((await _raw('GET', '/v1/evaluation/runs.csv')).bodyBytes);

  // Plumbing.

  Future<Map<String, dynamic>> _get(String path) async =>
      _decodeObject(await _raw('GET', path));

  Future<List<Map<String, dynamic>>> _getList(String path) async {
    final decoded = jsonDecode((await _raw('GET', path)).body);
    return (decoded as List).cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> _send(
    String method,
    String path,
    Map<String, Object?> body,
  ) async => _decodeObject(await _raw(method, path, body));

  Map<String, dynamic> _decodeObject(http.Response r) =>
      jsonDecode(r.body) as Map<String, dynamic>;

  Future<http.Response> _raw(
    String method,
    String path, [
    Map<String, Object?>? body,
    bool authenticated = true,
    Duration? limit,
  ]) async {
    final wait = limit ?? timeout;
    final request = http.Request(method, Uri.parse('$baseUrl$path'))
      ..headers['Accept'] = 'application/json';
    if (authenticated) {
      final token = await tokenProvider();
      if (token == null) throw const ApiException(401, 'signed_out');
      request.headers['Authorization'] = 'Bearer $token';
    }
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final http.Response response;
    try {
      response = await http.Response.fromStream(
        await _http.send(request).timeout(wait),
      ).timeout(wait);
    } on TimeoutException {
      throw const ApiException(0, 'network_error');
    } on SocketException {
      throw const ApiException(0, 'network_error');
    } on http.ClientException {
      throw const ApiException(0, 'network_error');
    }
    if (response.statusCode >= 400) {
      throw ApiException(response.statusCode, errorCode(response));
    }
    return response;
  }
}

/// Pull the machine readable code out of a FastAPI error body:
/// `{"detail": "teacher_only"}` or
/// `{"detail": {"status": "rejected", "reason": "not_enrolled"}}`.
String errorCode(http.Response response) {
  try {
    final body = jsonDecode(response.body);
    if (body is Map) {
      final detail = body['detail'];
      if (detail is String) return detail;
      if (detail is Map && detail['reason'] is String) {
        return detail['reason'] as String;
      }
      if (detail is List) return 'invalid_request';
    }
  } on FormatException {
    // Not JSON; fall through.
  }
  if (response.statusCode == 401) return 'signed_out';
  return 'http_${response.statusCode}';
}
