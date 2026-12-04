import 'dart:async';
import 'dart:io';

import 'package:bluetooth_low_energy/bluetooth_low_energy.dart';
import 'package:flutter/foundation.dart';

import '../api/api_client.dart';
import '../api/claim_protocol.dart';
import '../api/models.dart';
import '../ble/ble_constants.dart';
import '../crypto/device_key_service.dart';
import '../util/rssi_math.dart';

/// Timings and outcome of one check in attempt, for evaluation runs.
/// Times are UTC; durations come from a monotonic stopwatch on this phone.
class CheckInMetrics {
  final DateTime scanStartedAt;
  DateTime? firstPacketAt;
  int? scanToPacketMs;
  int? challengeMs;
  int? claimMs;
  int? completionMs;

  /// The session the server resolved the token to (null if never reached).
  String? sessionId;

  /// `accepted`, a server reason code such as `rssi_below_threshold`, or a
  /// phone side code such as `no_signal`.
  String? result;
  int? sampleCount;

  CheckInMetrics(this.scanStartedAt);
}

enum CheckInStep {
  idle,
  searching,
  readingCode,
  verifying,
  measuring,
  tooFar,
  authenticating,
  submitting,
  done,
  failed,
}

/// The student side of SRS UC-1, end to end:
///
/// 1. Scan for a ClassLink teacher phone and pick the strongest one. If no
///    teacher is in range, or the teacher stays too far, use the strongest
///    classmate relay instead (a phone that checked in directly).
/// 2. Connect for a moment and read the current session token.
/// 3. Send the token to the server (challenge). The server checks it and
///    returns a one time nonce plus the session's signal policy.
/// 4. Sample signal strength for the policy window, waiting while the
///    student is too far away.
/// 5. Sign the claim with the device key and send it. The server decides.
class CheckInController extends ChangeNotifier {
  final ClassLinkApi api;
  final DeviceKeyService keys;
  final CentralManager _central = CentralManager();

  CheckInController({required this.api, required this.keys});

  /// How the student authenticated for the last signed claim.
  String? _authMethod;
  String? get authMethod => _authMethod;

  CheckInMetrics? _metrics;

  /// Measurements of the last attempt. Complete once [step] is done or
  /// failed; [CheckInMetrics.result] stays null for a cancelled attempt.
  CheckInMetrics? get metrics => _metrics;
  final Stopwatch _watch = Stopwatch();

  CheckInStep _step = CheckInStep.idle;
  CheckInStep get step => _step;

  String? _error;
  String? get error => _error;

  String? _roomCode;

  /// The 8 character code also shown on the teacher's screen.
  String? get roomCode => _roomCode;

  int? _lastMedian;
  int? get lastMedianRssi => _lastMedian;

  int? _threshold;
  int? get thresholdDbm => _threshold;

  ClaimResult? _result;
  ClaimResult? get result => _result;

  bool _viaRelay = false;

  /// True while reading from, or after checking in through, a classmate.
  bool get viaRelay => _viaRelay;

  /// The session of the last accepted check in, for starting a relay.
  String? _sessionId;
  String? get sessionId => _sessionId;

  bool get isBusy =>
      _step != CheckInStep.idle &&
      _step != CheckInStep.done &&
      _step != CheckInStep.failed;

  bool _cancelled = false;
  bool _disposed = false;
  Completer<void> _cancelSignal = Completer<void>();
  StreamSubscription<DiscoveredEventArgs>? _discoverSub;
  StreamSubscription<BluetoothLowEnergyStateChangedEventArgs>? _stateSub;

  static const _maxAttempts = 3;
  static const _findTimeout = Duration(seconds: 60);
  static const _pickWindow = Duration(milliseconds: 1500);

  /// Too far windows in a row from the teacher before trying a relay that
  /// meets the threshold.
  static const _tooFarBeforeRelay = 2;

  /// How long we keep trying with one nonce. The server keeps it for two
  /// minutes by default; this is measured on the phone's own clock so a
  /// wrong phone clock cannot make us overrun it.
  static const _nonceBudget = Duration(seconds: 90);

  Future<void> start() async {
    if (isBusy) return;
    _cancelled = false;
    _cancelSignal = Completer<void>();
    _error = null;
    _result = null;
    _roomCode = null;
    _lastMedian = null;
    _threshold = null;
    _viaRelay = false;
    _sessionId = null;
    _authMethod = null;
    _metrics = CheckInMetrics(DateTime.now().toUtc());
    _watch
      ..reset()
      ..start();
    _set(CheckInStep.searching);
    _stateSub ??= _central.stateChanged.listen((event) async {
      if (event.state == BluetoothLowEnergyState.unauthorized &&
          Platform.isAndroid) {
        await _central.authorize();
      }
    });
    try {
      await waitForPoweredOn(_central);
      var preferRelay = false;
      for (var attempt = 1; attempt <= _maxAttempts; attempt++) {
        _set(CheckInStep.searching);
        final source = await _findClassroom(preferRelay: preferRelay);
        _viaRelay = source.isRelay;
        _set(CheckInStep.readingCode);
        final token = await _readToken(source);
        _roomCode = roomCodeOf(token);
        _set(CheckInStep.verifying);
        final sent = _watch.elapsedMilliseconds;
        final challenge = await _cancellable(api.challenge(bytesToHex(token)));
        _metrics!
          ..challengeMs = _watch.elapsedMilliseconds - sent
          ..sessionId = challenge.sessionId;
        _threshold = challenge.rssiThresholdDbm;
        final outcome = await _measureAndClaim(source, token, challenge);
        if (outcome == _Outcome.done) return;
        // Too far from the teacher with a usable relay nearby: switch.
        // Otherwise the nonce ran out while too far; start over.
        preferRelay = outcome == _Outcome.tryRelay;
      }
      _fail(
        'Could not get close enough in time. Move nearer and retry.',
        'too_far_timeout',
      );
    } on _Cancelled {
      _set(CheckInStep.idle);
    } on BluetoothUnavailableException catch (e) {
      _fail(e.message, 'bluetooth_unavailable');
    } on ApiException catch (e) {
      _fail(e.message, e.code);
    } on _CheckInError catch (e) {
      _fail(e.message, e.code);
    } catch (e) {
      _fail('Check in failed: $e', 'client_error');
    } finally {
      await _stopScan();
    }
  }

  Future<void> cancel() async {
    _cancelled = true;
    if (!_cancelSignal.isCompleted) _cancelSignal.complete();
    await _stopScan();
    _set(CheckInStep.idle);
  }

  void reset() {
    if (isBusy) return;
    _set(CheckInStep.idle);
  }

  // Step 1: find the strongest teacher phone nearby, or a relay.
  Future<_Source> _findClassroom({required bool preferRelay}) async {
    final seen = <UUID, Peripheral>{};
    final relays = <UUID>{};
    final samples = <UUID, List<int>>{};
    final firstSighting = Completer<void>();
    await _startScan((event) {
      final id = event.peripheral.uuid;
      seen[id] = event.peripheral;
      if (_isRelay(event)) relays.add(id);
      samples.putIfAbsent(id, () => []).add(event.rssi);
      final m = _metrics;
      if (m != null && m.firstPacketAt == null) {
        m
          ..firstPacketAt = DateTime.now().toUtc()
          ..scanToPacketMs = _watch.elapsedMilliseconds;
      }
      if (!firstSighting.isCompleted) firstSighting.complete();
    });
    try {
      await _cancellable(firstSighting.future.timeout(_findTimeout));
    } on TimeoutException {
      throw const _CheckInError(
        'No classroom found. Ask the teacher to start the session, then retry.',
        'no_signal',
      );
    }
    // Give nearby rooms a moment to show up so we pick the closest teacher.
    await _cancellable(Future<void>.delayed(_pickWindow));
    await _stopScan();
    final teachers = samples.keys.where((id) => !relays.contains(id));
    final relayIds = samples.keys.where(relays.contains);
    // A teacher is always preferred, unless we just found it too far.
    final pool = preferRelay
        ? (relayIds.isNotEmpty ? relayIds : teachers)
        : (teachers.isNotEmpty ? teachers : relayIds);
    UUID? best;
    var bestMedian = -1000;
    for (final id in pool) {
      final m = medianRssi(samples[id]!);
      if (m > bestMedian) {
        bestMedian = m;
        best = id;
      }
    }
    return _Source(seen[best]!, isRelay: relays.contains(best));
  }

  static bool _isRelay(DiscoveredEventArgs event) =>
      event.advertisement.serviceUUIDs.contains(BleConstants.relayServiceUuid);

  // Step 2: connect for a moment and read the token characteristic.
  Future<List<int>> _readToken(_Source source) async {
    final peripheral = source.peripheral;
    final serviceUuid = source.isRelay
        ? BleConstants.relayServiceUuid
        : BleConstants.serviceUuid;
    Object? lastError;
    for (var tryNo = 0; tryNo < 2; tryNo++) {
      _checkCancelled();
      try {
        await _central.connect(peripheral).timeout(const Duration(seconds: 10));
        final services = await _central
            .discoverGATT(peripheral)
            .timeout(const Duration(seconds: 10));
        final service = services.firstWhere((s) => s.uuid == serviceUuid);
        final characteristic = service.characteristics.firstWhere(
          (c) => c.uuid == BleConstants.tokenCharacteristicUuid,
        );
        final value = await _central
            .readCharacteristic(peripheral, characteristic)
            .timeout(const Duration(seconds: 10));
        if (!looksLikeToken(value) || isRelayToken(value) != source.isRelay) {
          throw _CheckInError(
            source.isRelay
                ? 'That classmate\'s phone is not relaying yet. Retry.'
                : 'The teacher phone is not sharing a session code yet. Retry.',
            'token_unreadable',
          );
        }
        return value.toList();
      } on _CheckInError {
        rethrow;
      } catch (e) {
        lastError = e;
      } finally {
        try {
          await _central.disconnect(peripheral);
        } catch (_) {
          // Already disconnected.
        }
      }
    }
    throw _CheckInError(
      'Could not read the classroom code ($lastError).',
      'token_unreadable',
    );
  }

  // Steps 4 and 5. Measures signal from the phone the token came from.
  Future<_Outcome> _measureAndClaim(
    _Source source,
    List<int> token,
    Challenge challenge,
  ) async {
    final window = Duration(seconds: challenge.sampleWindowSeconds);
    final deadline = DateTime.now().add(_nonceBudget);
    final fromSource = <int>[];
    final fromSameKind = <int>[];
    final relaySamples = <UUID, List<int>>{};
    var emptyWindows = 0;
    var tooFarInARow = 0;
    await _startScan((event) {
      final isRelay = _isRelay(event);
      if (isRelay) {
        relaySamples
            .putIfAbsent(event.peripheral.uuid, () => [])
            .add(event.rssi);
      }
      if (isRelay != source.isRelay) return;
      fromSameKind.add(event.rssi);
      if (event.peripheral.uuid == source.peripheral.uuid) {
        fromSource.add(event.rssi);
      }
    });
    _set(CheckInStep.measuring);
    while (DateTime.now().add(window).isBefore(deadline)) {
      fromSource.clear();
      fromSameKind.clear();
      relaySamples.clear();
      await _cancellable(Future<void>.delayed(window));
      // Android can change the advertiser's address between scans. If the
      // phone we read from seems gone, use any phone of the same kind.
      var batch = List<int>.of(fromSource);
      if (batch.isEmpty) {
        emptyWindows++;
        if (emptyWindows >= 2) batch = List<int>.of(fromSameKind);
      }
      final (verdict, median) = evaluateWindow(
        batch,
        thresholdDbm: challenge.rssiThresholdDbm,
        minSamples: challenge.minSamples,
      );
      if (median != null) _lastMedian = median;
      if (verdict == WindowVerdict.tooFar) {
        tooFarInARow++;
        _set(CheckInStep.tooFar);
        if (!source.isRelay &&
            tooFarInARow >= _tooFarBeforeRelay &&
            _anyRelayInRange(relaySamples, challenge)) {
          await _stopScan();
          return _Outcome.tryRelay;
        }
        continue;
      }
      tooFarInARow = 0;
      if (verdict == WindowVerdict.tooFewSamples) {
        _set(CheckInStep.measuring);
        continue;
      }
      await _stopScan();
      await _submit(token, challenge, median!, batch.length);
      return _Outcome.done;
    }
    await _stopScan();
    return _Outcome.outOfTime;
  }

  static bool _anyRelayInRange(
    Map<UUID, List<int>> relaySamples,
    Challenge challenge,
  ) => relaySamples.values.any(
    (s) =>
        evaluateWindow(
          s,
          thresholdDbm: challenge.rssiThresholdDbm,
          minSamples: challenge.minSamples,
        ).$1 ==
        WindowVerdict.ok,
  );

  Future<void> _submit(
    List<int> token,
    Challenge challenge,
    int median,
    int sampleCount,
  ) async {
    _set(CheckInStep.authenticating);
    final observedAt = DateTime.now().toUtc();
    final message = canonicalClaim(
      sessionId: challenge.sessionId,
      nonce: challenge.nonce,
      token: token,
      medianRssi: median,
      sampleCount: sampleCount,
      observedAt: observedAt,
    );
    // Fingerprint, Face ID or screen lock. The hardware key refuses to sign
    // without it, and a refusal sends nothing to the server.
    final SignedMessage signed;
    try {
      signed = await _cancellable(
        keys.sign(message, reason: 'Confirm it is you to check in'),
      );
    } on DeviceAuthException catch (e) {
      throw _CheckInError(e.message, 'auth_${e.code}');
    }
    _authMethod = signed.authMethod;
    _metrics?.sampleCount = sampleCount;
    _set(CheckInStep.submitting);
    // The server answers a repeated claim from its stored record, so a
    // network failure is safe to retry with the exact same body.
    for (var tryNo = 0; ; tryNo++) {
      final sent = _watch.elapsedMilliseconds;
      try {
        _result = await api.claim(
          nonce: challenge.nonce,
          tokenHex: bytesToHex(token),
          medianRssi: median,
          sampleCount: sampleCount,
          observedAt: observedAt,
          signatureBase64: signed.signatureBase64,
          authMethod: signed.authMethod,
        );
        _metrics?.claimMs = _watch.elapsedMilliseconds - sent;
        _sessionId = challenge.sessionId;
        _finishMetrics('accepted');
        _set(CheckInStep.done);
        return;
      } on ApiException catch (e) {
        _metrics?.claimMs = _watch.elapsedMilliseconds - sent;
        if (!e.isNetwork || tryNo >= 2) rethrow;
        await Future<void>.delayed(Duration(seconds: 1 + tryNo));
      }
    }
  }

  Future<void> _startScan(void Function(DiscoveredEventArgs) onEvent) async {
    await _discoverSub?.cancel();
    _discoverSub = _central.discovered.listen(onEvent);
    await _central.startDiscovery(
      serviceUUIDs: [BleConstants.serviceUuid, BleConstants.relayServiceUuid],
    );
  }

  Future<void> _stopScan() async {
    await _discoverSub?.cancel();
    _discoverSub = null;
    try {
      await _central.stopDiscovery();
    } catch (_) {
      // Not scanning.
    }
  }

  /// Wait for [future], but stop at once with [_Cancelled] if the student
  /// taps Cancel.
  Future<T> _cancellable<T>(Future<T> future) async {
    _checkCancelled();
    final outcome = await Future.any<Object?>([
      future.then<Object?>((value) => _Value<T>(value)),
      _cancelSignal.future.then<Object?>((_) => null),
    ]);
    if (outcome is _Value<T>) return outcome.value;
    throw const _Cancelled();
  }

  void _checkCancelled() {
    if (_cancelled) throw const _Cancelled();
  }

  void _fail(String message, String code) {
    _error = message;
    _finishMetrics(code);
    _set(CheckInStep.failed);
  }

  void _finishMetrics(String result) {
    if (_cancelled) return;
    _watch.stop();
    _metrics
      ?..result = result
      ..completionMs = _watch.elapsedMilliseconds;
  }

  void _set(CheckInStep step) {
    if (_disposed) return;
    if (_cancelled && step != CheckInStep.idle) return;
    _step = step;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelled = true;
    if (!_cancelSignal.isCompleted) _cancelSignal.complete();
    _discoverSub?.cancel();
    _stateSub?.cancel();
    _central.stopDiscovery().catchError((_) {});
    super.dispose();
  }
}

enum _Outcome { done, tryRelay, outOfTime }

/// A phone serving a token: the teacher's, or a classmate relaying.
class _Source {
  final Peripheral peripheral;
  final bool isRelay;
  const _Source(this.peripheral, {required this.isRelay});
}

class _Value<T> {
  final T value;
  const _Value(this.value);
}

class _Cancelled implements Exception {
  const _Cancelled();
}

class _CheckInError implements Exception {
  final String message;

  /// Phone side reason, recorded in evaluation runs.
  final String code;
  const _CheckInError(this.message, this.code);
}
