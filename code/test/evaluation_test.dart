import 'package:classlink/attendance/check_in_controller.dart';
import 'package:classlink/attendance/evaluation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const phone = PhoneInfo(
    model: 'Google Pixel 7',
    osVersion: 'Android 14',
    appBuild: '1.0.0+1',
  );

  EvaluationSettings labels() => EvaluationSettings()
    ..enabled = true
    ..room = ' LT-101 '
    ..position = 'back';

  test('outside positions default to an expected reject', () {
    final s = EvaluationSettings();
    expect(s.expected, 'accept');
    s.position = 'corridor';
    expect(s.expected, 'reject');
    s.position = 'door';
    expect(s.expected, 'accept');
    s.expected = 'reject';
    expect(s.expected, 'reject');
  });

  test('evaluation needs a room before it can start', () {
    final s = EvaluationSettings();
    expect(s.ready, isTrue); // switch off
    s.enabled = true;
    expect(s.ready, isFalse);
    s.room = '   ';
    expect(s.ready, isFalse);
    s.room = 'LT-101';
    expect(s.ready, isTrue);
  });

  test('a finished attempt becomes a run body', () {
    final started = DateTime.utc(2026, 12, 4, 9);
    final m = CheckInMetrics(started)
      ..firstPacketAt = started.add(const Duration(milliseconds: 900))
      ..scanToPacketMs = 900
      ..challengeMs = 120
      ..claimMs = 150
      ..completionMs = 5200
      ..sessionId = 'sess-1'
      ..sampleCount = 6
      ..result = 'accepted';
    final body = evaluationRunBody(
      metrics: m,
      labels: labels(),
      phone: phone,
      medianRssi: -68,
      viaRelay: false,
      authMethod: 'biometric',
    )!;
    expect(body, {
      'session_id': 'sess-1',
      'app_build': '1.0.0+1',
      'phone_model': 'Google Pixel 7',
      'os_version': 'Android 14',
      'room_label': 'LT-101',
      'position_label': 'back',
      'expected': 'accept',
      'result': 'accepted',
      'scan_started_at': '2026-12-04T09:00:00.000Z',
      'first_packet_at': '2026-12-04T09:00:00.900Z',
      'scan_to_packet_ms': 900,
      'challenge_ms': 120,
      'claim_ms': 150,
      'completion_ms': 5200,
      'median_rssi': -68,
      'sample_count': 6,
      'via_relay': false,
      'auth_method': 'biometric',
    });
  });

  test('rejections are recorded too, with the reason as the result', () {
    final m = CheckInMetrics(DateTime.utc(2026))
      ..sessionId = 'sess-1'
      ..result = 'rssi_below_threshold';
    final body = evaluationRunBody(
      metrics: m,
      labels: labels()..position = 'corridor',
      phone: const PhoneInfo(),
      medianRssi: -95,
      viaRelay: false,
      authMethod: null,
    )!;
    expect(body['result'], 'rssi_below_threshold');
    expect(body['expected'], 'reject');
    expect(body['first_packet_at'], isNull);
  });

  test('no body without a session or after a cancel', () {
    EvaluationSettings l = labels();
    Map<String, Object?>? build(CheckInMetrics? m) => evaluationRunBody(
      metrics: m,
      labels: l,
      phone: phone,
      medianRssi: null,
      viaRelay: false,
      authMethod: null,
    );
    expect(build(null), isNull);
    // Never reached the server: nothing to attach the run to.
    expect(
      build(CheckInMetrics(DateTime.utc(2026))..result = 'no_signal'),
      isNull,
    );
    // Cancelled: no result.
    expect(build(CheckInMetrics(DateTime.utc(2026))..sessionId = 's'), isNull);
  });
}
