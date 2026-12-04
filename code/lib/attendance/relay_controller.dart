import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../api/claim_protocol.dart';
import '../ble/teacher_broadcaster.dart';

enum RelayPhase { starting, relaying, stopped, failed }

/// After a direct check in, this phone serves a relay token so a classmate
/// out of the teacher's range can check in through it (one hop). Relaying is
/// not optional for students who checked in directly.
///
/// The server issues the token only while this student is still marked
/// present from a direct check in, and only while the session runs. On 409
/// the relay stops for good. The controller lives in [AppServices], not in a
/// screen, so it keeps running when the student leaves the check in screen
/// or signs out: after the first fetch it refreshes with a relay grant that
/// needs no sign in. It stops when the session ends, the teacher marks the
/// student absent, or the app process ends.
class RelayController extends ChangeNotifier {
  final ClassLinkApi api;
  final String sessionId;
  final TokenBroadcaster broadcaster;

  RelayController({
    required this.api,
    required this.sessionId,
    TokenBroadcaster? broadcaster,
  }) : broadcaster = broadcaster ?? RelayBroadcaster() {
    this.broadcaster.addListener(_notify);
  }

  RelayPhase _phase = RelayPhase.stopped;
  RelayPhase get phase => _phase;

  String? _message;

  /// Why the relay stopped or failed, in a sentence for the student.
  String? get message => _message;

  /// How many times a nearby phone read the relay token.
  int get readsServed => broadcaster.readsServed;

  bool get isActive =>
      _phase == RelayPhase.starting || _phase == RelayPhase.relaying;

  Timer? _timer;
  bool _disposed = false;
  String? _grant;

  Future<void> start() async {
    if (isActive || _disposed) return;
    _phase = RelayPhase.starting;
    _message = null;
    _notify();
    final ok = await _refresh();
    if (!ok || _disposed) return;
    await broadcaster.start();
    if (_disposed) return;
    if (broadcaster.state != BroadcastState.broadcasting) {
      _timer?.cancel();
      _phase = RelayPhase.failed;
      _message = broadcaster.errorMessage ?? 'Bluetooth did not start.';
    } else {
      _phase = RelayPhase.relaying;
    }
    _notify();
  }

  /// Fetch the current relay token and schedule the next fetch. Returns
  /// false when the relay had to stop.
  Future<bool> _refresh() async {
    _timer?.cancel();
    try {
      final grant = _grant;
      final token = grant == null
          ? await api.relayToken(sessionId)
          : await api.relayTokenByGrant(grant);
      if (_disposed) return false;
      _grant ??= token.relayGrant;
      broadcaster.updateToken(hexToBytes(token.tokenHex));
      final every = Duration(
        milliseconds: math.max(
          2000,
          math.min(20000, token.periodSeconds * 333),
        ),
      );
      _timer = Timer(every, _refresh);
      return true;
    } on ApiException catch (e) {
      if (_disposed) return false;
      if (e.isRejection) {
        await _halt(
          e.code == 'session_not_active'
              ? 'The session ended.'
              : 'Relaying is no longer available for you in this session.',
        );
        return false;
      }
      if (_phase == RelayPhase.starting) {
        _phase = RelayPhase.failed;
        _message = e.message;
        _notify();
        return false;
      }
      // A missed refresh while relaying: keep going and retry soon. The
      // old token stays valid for one more period.
      _timer = Timer(const Duration(seconds: 3), _refresh);
      return true;
    }
  }

  Future<void> stop() => _halt(null);

  Future<void> _halt(String? message) async {
    _timer?.cancel();
    _message = message;
    _phase = RelayPhase.stopped;
    await broadcaster.stop();
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    broadcaster.removeListener(_notify);
    broadcaster.stop().whenComplete(broadcaster.dispose);
    super.dispose();
  }
}
