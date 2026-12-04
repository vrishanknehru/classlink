import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../api/claim_protocol.dart';
import '../api/models.dart';
import '../ble/teacher_broadcaster.dart';

enum SessionPhase { starting, live, ending, ended, failed }

/// Runs one class session on the teacher phone: starts it on the server,
/// keeps the BLE token fresh, polls the roster and ends it.
class TeacherSessionController extends ChangeNotifier {
  final ClassLinkApi api;
  final Classroom classroom;
  final TokenBroadcaster broadcaster;

  TeacherSessionController({
    required this.api,
    required this.classroom,
    TokenBroadcaster? broadcaster,
  }) : broadcaster = broadcaster ?? TeacherBroadcaster(),
       isReview = false {
    this.broadcaster.addListener(notifyListeners);
  }

  /// Open an ended session to read its roster and correct marks. The radio
  /// is never used.
  TeacherSessionController.review({
    required this.api,
    required this.classroom,
    required PastSession past,
  }) : broadcaster = _SilentBroadcaster(),
       isReview = true,
       _sessionId = past.id,
       _startedAt = past.startedAt,
       _phase = SessionPhase.ended;

  /// True when this controller only reviews an ended session.
  final bool isReview;

  SessionPhase _phase = SessionPhase.starting;
  SessionPhase get phase => _phase;

  SessionInfo? _session;
  SessionInfo? get session => _session;

  String? _sessionId;
  DateTime? _startedAt;

  /// When the session started, from the server.
  DateTime? get startedAt => _session?.startedAt ?? _startedAt;

  String? _error;
  String? get error => _error;

  /// Problems that do not stop the session, such as a missed roster poll.
  String? _warning;
  String? get warning => _warning;

  List<RosterRow> _roster = const [];
  List<RosterRow> get roster => _roster;
  int get presentCount => _roster.where((r) => r.isPresent).length;

  String? _roomCode;
  String? get roomCode => _roomCode;

  DateTime? _tokenExpiresAt;
  DateTime? get tokenExpiresAt => _tokenExpiresAt;

  Timer? _tokenTimer;
  Timer? _rosterTimer;
  bool _disposed = false;

  /// Start a new session, or resume the one already running for this
  /// classroom, whichever phone started it.
  Future<void> begin() async {
    if (isReview) return refreshRoster();
    _phase = SessionPhase.starting;
    _error = null;
    _notify();
    try {
      try {
        final created = await api.startSession(classroom.id);
        _session = created;
        _sessionId = created.id;
      } on ApiException catch (e) {
        if (e.code != 'active_session_exists') rethrow;
        // The server knows which session is running, even when it was
        // started on another phone.
        final running = await api.activeSession(classroom.id);
        _session = running;
        _sessionId = running.id;
      }
      await _refreshToken();
      await broadcaster.start();
      if (broadcaster.state != BroadcastState.broadcasting) {
        throw _SessionError(
          broadcaster.errorMessage ?? 'Bluetooth did not start.',
        );
      }
      _phase = SessionPhase.live;
      _notify();
      _reportAdvertisingStarted();
      await refreshRoster();
      _rosterTimer = Timer.periodic(
        const Duration(seconds: 3),
        (_) => refreshRoster(),
      );
    } on ApiException catch (e) {
      _failWith(e.message);
    } on _SessionError catch (e) {
      _failWith(e.message);
    }
  }

  /// Discovery latency in the evaluation is measured from this moment. The
  /// server keeps the first report, so a resumed session does not move it.
  /// Best effort: a missed report only leaves that column blank.
  void _reportAdvertisingStarted() {
    final id = _sessionId;
    if (id == null) return;
    api.advertisingStarted(id).catchError((Object _) {});
  }

  Future<void> _refreshToken() async {
    final id = _sessionId;
    if (id == null) return;
    _tokenTimer?.cancel();
    try {
      final token = await api.currentToken(id);
      broadcaster.updateToken(hexToBytes(token.tokenHex));
      _roomCode = roomCodeOf(hexToBytes(token.tokenHex));
      _tokenExpiresAt = token.expiresAt;
      _warning = null;
      // Fetch a few times per period so a late or early phone clock never
      // leaves an expired token on air.
      final every = Duration(
        milliseconds: math.max(
          2000,
          math.min(20000, token.periodSeconds * 333),
        ),
      );
      _tokenTimer = Timer(every, _refreshToken);
    } on ApiException catch (e) {
      if (e.code == 'session_not_active') {
        await _markEnded();
        return;
      }
      if (_phase == SessionPhase.starting) rethrow;
      _warning = 'Could not refresh the classroom code: ${e.message}';
      _tokenTimer = Timer(const Duration(seconds: 3), _refreshToken);
    }
    _notify();
  }

  Future<void> refreshRoster() async {
    final id = _sessionId;
    if (id == null) return;
    try {
      _roster = await api.roster(id);
      _roster.sort((a, b) {
        if (a.isPresent != b.isPresent) return a.isPresent ? -1 : 1;
        return (a.rollNumber ?? a.fullName).compareTo(
          b.rollNumber ?? b.fullName,
        );
      });
    } on ApiException catch (e) {
      _warning = 'Roster did not update: ${e.message}';
    }
    _notify();
  }

  Future<String?> correct(RosterRow row, bool present, String reason) async {
    final id = _sessionId;
    if (id == null) return 'No session.';
    try {
      await api.correct(
        sessionId: id,
        studentId: row.studentId,
        present: present,
        reason: reason,
      );
      await refreshRoster();
      return null;
    } on ApiException catch (e) {
      return e.message;
    }
  }

  Future<void> end() async {
    final id = _sessionId;
    if (id == null) return;
    if (isReview) return;
    _phase = SessionPhase.ending;
    _notify();
    try {
      _session = await api.endSession(id);
    } on ApiException catch (e) {
      if (e.code != 'session_already_ended') {
        _phase = SessionPhase.live;
        _warning = 'Could not end the session: ${e.message}';
        _notify();
        return;
      }
    }
    await _markEnded();
    await refreshRoster();
  }

  Future<void> _markEnded() async {
    _tokenTimer?.cancel();
    _rosterTimer?.cancel();
    await broadcaster.stop();
    _phase = SessionPhase.ended;
    _notify();
  }

  /// The session's Excel workbook, built by the server from stored records.
  Future<Uint8List> exportXlsx() => api.exportSessionXlsx(_sessionId!);

  void _failWith(String message) {
    _tokenTimer?.cancel();
    _rosterTimer?.cancel();
    _error = message;
    _phase = SessionPhase.failed;
    broadcaster.stop();
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _tokenTimer?.cancel();
    _rosterTimer?.cancel();
    broadcaster.removeListener(notifyListeners);
    // Stop the radio first; the broadcaster notifies while stopping.
    broadcaster.stop().whenComplete(broadcaster.dispose);
    super.dispose();
  }
}

class _SessionError implements Exception {
  final String message;
  const _SessionError(this.message);
}

/// Stands in for the radio when reviewing a past session.
class _SilentBroadcaster extends TokenBroadcaster {
  @override
  BroadcastState get state => BroadcastState.idle;
  @override
  String? get errorMessage => null;
  @override
  int get readsServed => 0;
  @override
  void updateToken(List<int> token) {}
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
}
