/// Shapes returned by the ClassLink API (see backend/app/schemas.py).
library;

DateTime? _time(Object? v) => v == null ? null : DateTime.parse(v as String);

enum Role { teacher, student, admin }

class Profile {
  final String id;
  final Role role;
  final String fullName;
  final String? rollNumber;
  final String? email;

  const Profile({
    required this.id,
    required this.role,
    required this.fullName,
    required this.rollNumber,
    required this.email,
  });

  bool get isTeacher => role == Role.teacher;
  bool get isAdmin => role == Role.admin;

  factory Profile.fromJson(Map<String, dynamic> j) => Profile(
    id: j['id'] as String,
    role: switch (j['role']) {
      'teacher' => Role.teacher,
      'admin' => Role.admin,
      _ => Role.student,
    },
    fullName: j['full_name'] as String,
    rollNumber: j['roll_number'] as String?,
    email: j['email'] as String?,
  );
}

class Classroom {
  final String id;
  final String name;
  final String joinCode;

  const Classroom({
    required this.id,
    required this.name,
    required this.joinCode,
  });

  factory Classroom.fromJson(Map<String, dynamic> j) => Classroom(
    id: j['id'] as String,
    name: j['name'] as String,
    joinCode: j['join_code'] as String,
  );
}

class SessionInfo {
  final String id;
  final String classroomId;
  final String alias;
  final int rssiThresholdDbm;
  final int sampleWindowSeconds;
  final int minSamples;
  final DateTime startedAt;
  final DateTime? endedAt;

  const SessionInfo({
    required this.id,
    required this.classroomId,
    required this.alias,
    required this.rssiThresholdDbm,
    required this.sampleWindowSeconds,
    required this.minSamples,
    required this.startedAt,
    required this.endedAt,
  });

  bool get isActive => endedAt == null;

  factory SessionInfo.fromJson(Map<String, dynamic> j) => SessionInfo(
    id: j['id'] as String,
    classroomId: j['classroom_id'] as String,
    alias: j['alias'] as String,
    rssiThresholdDbm: j['rssi_threshold_dbm'] as int,
    sampleWindowSeconds: j['sample_window_seconds'] as int,
    minSamples: j['min_samples'] as int,
    startedAt: _time(j['started_at'])!,
    endedAt: _time(j['ended_at']),
  );
}

class SessionToken {
  final String tokenHex;
  final int epoch;
  final int periodSeconds;
  final DateTime expiresAt;

  /// Relay tokens only: lets the phone keep fetching its relay token without
  /// a sign in, until the session ends.
  final String? relayGrant;

  const SessionToken({
    required this.tokenHex,
    required this.epoch,
    required this.periodSeconds,
    required this.expiresAt,
    this.relayGrant,
  });

  factory SessionToken.fromJson(Map<String, dynamic> j) => SessionToken(
    tokenHex: j['token_hex'] as String,
    epoch: j['epoch'] as int,
    periodSeconds: j['period_seconds'] as int,
    expiresAt: _time(j['expires_at'])!,
    relayGrant: j['relay_grant'] as String?,
  );
}

class Challenge {
  final String nonce;
  final String sessionId;
  final int rssiThresholdDbm;
  final int sampleWindowSeconds;
  final int minSamples;
  final DateTime expiresAt;

  const Challenge({
    required this.nonce,
    required this.sessionId,
    required this.rssiThresholdDbm,
    required this.sampleWindowSeconds,
    required this.minSamples,
    required this.expiresAt,
  });

  factory Challenge.fromJson(Map<String, dynamic> j) => Challenge(
    nonce: j['nonce'] as String,
    sessionId: j['session_id'] as String,
    rssiThresholdDbm: j['rssi_threshold_dbm'] as int,
    sampleWindowSeconds: j['sample_window_seconds'] as int,
    minSamples: j['min_samples'] as int,
    expiresAt: _time(j['expires_at'])!,
  );
}

class AttendanceRecord {
  final String sessionId;
  final String studentId;
  final String status;
  final String source;
  final int? medianRssi;
  final DateTime recordedAt;

  /// 1 when the student checked in through a classmate's phone.
  final int relayHop;
  final String? relayedByName;
  final String? correctionReason;

  /// biometric, device_credential or none; null for manual marks and
  /// records made before local authentication existed.
  final String? authMethod;

  const AttendanceRecord({
    required this.sessionId,
    required this.studentId,
    required this.status,
    required this.source,
    required this.medianRssi,
    required this.recordedAt,
    this.relayHop = 0,
    this.relayedByName,
    this.correctionReason,
    this.authMethod,
  });

  bool get viaRelay => relayHop > 0;

  factory AttendanceRecord.fromJson(Map<String, dynamic> j) => AttendanceRecord(
    sessionId: j['session_id'] as String,
    studentId: j['student_id'] as String,
    status: j['status'] as String,
    source: j['source'] as String,
    medianRssi: j['median_rssi'] as int?,
    recordedAt: _time(j['recorded_at'])!,
    relayHop: j['relay_hop'] as int? ?? 0,
    relayedByName: j['relayed_by_name'] as String?,
    correctionReason: j['correction_reason'] as String?,
    authMethod: j['auth_method'] as String?,
  );
}

class ClaimResult {
  final bool duplicateRetry;
  final AttendanceRecord attendance;

  const ClaimResult({required this.duplicateRetry, required this.attendance});

  factory ClaimResult.fromJson(Map<String, dynamic> j) => ClaimResult(
    duplicateRetry: j['duplicate_retry'] as bool? ?? false,
    attendance: AttendanceRecord.fromJson(
      j['attendance'] as Map<String, dynamic>,
    ),
  );
}

/// Classes held, classes attended and the percentage (null until a class
/// has been held). See backend/app/api/reports.py for the policy.
class AttendanceStats {
  final int held;
  final int attended;
  final double? pct;

  const AttendanceStats({
    required this.held,
    required this.attended,
    required this.pct,
  });

  static const empty = AttendanceStats(held: 0, attended: 0, pct: null);

  factory AttendanceStats.fromJson(Map<String, dynamic> j) => AttendanceStats(
    held: j['held'] as int? ?? 0,
    attended: j['attended'] as int? ?? 0,
    pct: (j['pct'] as num?)?.toDouble(),
  );
}

class RosterRow {
  final String studentId;
  final String fullName;
  final String? rollNumber;
  final String? status;
  final String? source;
  final int? medianRssi;
  final DateTime? recordedAt;
  final int relayHop;
  final String? relayedByName;
  final String? correctionReason;
  final String? authMethod;
  final AttendanceStats stats;

  const RosterRow({
    required this.studentId,
    required this.fullName,
    required this.rollNumber,
    required this.status,
    required this.source,
    required this.medianRssi,
    required this.recordedAt,
    this.relayHop = 0,
    this.relayedByName,
    this.correctionReason,
    this.authMethod,
    this.stats = AttendanceStats.empty,
  });

  bool get isPresent => status == 'present';
  bool get isManual => source == 'manual_correction';
  bool get viaRelay => relayHop > 0;

  factory RosterRow.fromJson(Map<String, dynamic> j) => RosterRow(
    studentId: j['student_id'] as String,
    fullName: j['full_name'] as String,
    rollNumber: j['roll_number'] as String?,
    status: j['status'] as String?,
    source: j['source'] as String?,
    medianRssi: j['median_rssi'] as int?,
    recordedAt: _time(j['recorded_at']),
    relayHop: j['relay_hop'] as int? ?? 0,
    relayedByName: j['relayed_by_name'] as String?,
    correctionReason: j['correction_reason'] as String?,
    authMethod: j['auth_method'] as String?,
    stats: AttendanceStats.fromJson(j),
  );
}

/// One enrolled student's attendance in a classroom.
class StudentStats {
  final String studentId;
  final String fullName;
  final String? rollNumber;
  final AttendanceStats stats;

  const StudentStats({
    required this.studentId,
    required this.fullName,
    required this.rollNumber,
    required this.stats,
  });

  factory StudentStats.fromJson(Map<String, dynamic> j) => StudentStats(
    studentId: j['student_id'] as String,
    fullName: j['full_name'] as String,
    rollNumber: j['roll_number'] as String?,
    stats: AttendanceStats.fromJson(j),
  );
}

/// One held session in a student's history. A session with no record is
/// reported by the server as absent.
class HistoryRow {
  final String sessionId;
  final DateTime startedAt;
  final DateTime? endedAt;
  final String status;
  final String? source;
  final int? medianRssi;
  final int relayHop;
  final String? relayedByName;
  final String? correctionReason;
  final String? authMethod;

  const HistoryRow({
    required this.sessionId,
    required this.startedAt,
    required this.endedAt,
    required this.status,
    required this.source,
    required this.medianRssi,
    required this.relayHop,
    required this.relayedByName,
    required this.correctionReason,
    this.authMethod,
  });

  bool get isPresent => status == 'present';
  bool get isManual => source == 'manual_correction';
  bool get viaRelay => relayHop > 0;

  factory HistoryRow.fromJson(Map<String, dynamic> j) => HistoryRow(
    sessionId: j['session_id'] as String,
    startedAt: _time(j['started_at'])!,
    endedAt: _time(j['ended_at']),
    status: j['status'] as String,
    source: j['source'] as String?,
    medianRssi: j['median_rssi'] as int?,
    relayHop: j['relay_hop'] as int? ?? 0,
    relayedByName: j['relayed_by_name'] as String?,
    correctionReason: j['correction_reason'] as String?,
    authMethod: j['auth_method'] as String?,
  );
}

class StudentReport {
  final StudentStats student;
  final List<HistoryRow> history;

  const StudentReport({required this.student, required this.history});

  factory StudentReport.fromJson(Map<String, dynamic> j) => StudentReport(
    student: StudentStats.fromJson(j['student'] as Map<String, dynamic>),
    history: (j['history'] as List)
        .cast<Map<String, dynamic>>()
        .map(HistoryRow.fromJson)
        .toList(),
  );
}

/// An ended session with its present and enrolled counts.
class PastSession {
  final String id;
  final DateTime startedAt;
  final DateTime? endedAt;
  final int present;
  final int enrolled;

  const PastSession({
    required this.id,
    required this.startedAt,
    required this.endedAt,
    required this.present,
    required this.enrolled,
  });

  factory PastSession.fromJson(Map<String, dynamic> j) => PastSession(
    id: j['id'] as String,
    startedAt: _time(j['started_at'])!,
    endedAt: _time(j['ended_at']),
    present: j['present'] as int,
    enrolled: j['enrolled'] as int,
  );
}

/// The signed in student's attendance in one of their classrooms.
class ClassroomAttendance {
  final String classroomId;
  final String classroomName;
  final AttendanceStats stats;
  final List<HistoryRow> history;

  const ClassroomAttendance({
    required this.classroomId,
    required this.classroomName,
    required this.stats,
    required this.history,
  });

  factory ClassroomAttendance.fromJson(Map<String, dynamic> j) =>
      ClassroomAttendance(
        classroomId: j['classroom_id'] as String,
        classroomName: j['classroom_name'] as String,
        stats: AttendanceStats.fromJson(j),
        history: (j['history'] as List)
            .cast<Map<String, dynamic>>()
            .map(HistoryRow.fromJson)
            .toList(),
      );
}

/// One entry in the system audit log, as shown to admins.
class AuditEvent {
  final int id;
  final String action;
  final String? actorName;
  final String subjectType;
  final String subjectId;
  final Map<String, dynamic> details;
  final DateTime createdAt;

  const AuditEvent({
    required this.id,
    required this.action,
    required this.actorName,
    required this.subjectType,
    required this.subjectId,
    required this.details,
    required this.createdAt,
  });

  factory AuditEvent.fromJson(Map<String, dynamic> j) => AuditEvent(
    id: j['id'] as int,
    action: j['action'] as String,
    actorName: j['actor_name'] as String?,
    subjectType: j['subject_type'] as String,
    subjectId: j['subject_id'] as String,
    details: (j['details'] as Map?)?.cast<String, dynamic>() ?? const {},
    createdAt: _time(j['created_at'])!,
  );
}
