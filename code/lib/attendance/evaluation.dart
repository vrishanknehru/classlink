import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'check_in_controller.dart';

/// Where the student stood for an evaluation run. The same list the server
/// accepts (backend/app/schemas.py `Position`).
const evaluationPositions = <String, String>{
  'front': 'Front',
  'middle': 'Middle',
  'back': 'Back',
  'door': 'Door (inside)',
  'corridor': 'Corridor',
  'adjacent_room': 'Next room',
};

/// Positions outside the classroom, where a check in should be refused.
const outsidePositions = {'corridor', 'adjacent_room'};

/// The evaluation switch and its labels. Kept for the whole app run so a
/// tester walking between positions does not retype the room each time.
class EvaluationSettings extends ChangeNotifier {
  bool _enabled = false;
  bool get enabled => _enabled;
  set enabled(bool v) {
    _enabled = v;
    notifyListeners();
  }

  String _room = '';
  String get room => _room;
  set room(String v) {
    _room = v.trim();
    notifyListeners();
  }

  String _position = 'front';
  String get position => _position;

  /// Choosing a position also sets the expected result; the tester can
  /// still change it (for example at the door).
  set position(String v) {
    _position = v;
    _expected = outsidePositions.contains(v) ? 'reject' : 'accept';
    notifyListeners();
  }

  String _expected = 'accept';
  String get expected => _expected;
  set expected(String v) {
    _expected = v;
    notifyListeners();
  }

  bool get ready => !_enabled || _room.isNotEmpty;
}

/// Phone model, OS and app build, recorded only in evaluation rows. Never
/// used to identify the device (the signing key does that).
class PhoneInfo {
  final String? model;
  final String? osVersion;
  final String? appBuild;

  const PhoneInfo({this.model, this.osVersion, this.appBuild});

  static Future<PhoneInfo> load() async {
    String? model;
    String? os;
    try {
      final info = DeviceInfoPlugin();
      if (Platform.isAndroid) {
        final a = await info.androidInfo;
        model = '${a.manufacturer} ${a.model}';
        os = 'Android ${a.version.release}';
      } else if (Platform.isIOS) {
        final i = await info.iosInfo;
        model = i.utsname.machine;
        os = 'iOS ${i.systemVersion}';
      } else {
        os = Platform.operatingSystem;
      }
    } on Exception {
      // Leave unknown rather than guess.
    }
    String? build;
    try {
      final p = await PackageInfo.fromPlatform();
      build = '${p.version}+${p.buildNumber}';
    } on Exception {
      build = null;
    }
    return PhoneInfo(model: model, osVersion: os, appBuild: build);
  }
}

/// The request body for `POST /v1/evaluation/runs`, or null when the attempt
/// never reached a session (nothing to attach it to) or was cancelled.
Map<String, Object?>? evaluationRunBody({
  required CheckInMetrics? metrics,
  required EvaluationSettings labels,
  required PhoneInfo phone,
  required int? medianRssi,
  required bool viaRelay,
  required String? authMethod,
}) {
  final m = metrics;
  if (m == null || m.result == null || m.sessionId == null) return null;
  return {
    'session_id': m.sessionId,
    'app_build': phone.appBuild,
    'phone_model': phone.model,
    'os_version': phone.osVersion,
    'room_label': labels.room,
    'position_label': labels.position,
    'expected': labels.expected,
    'result': m.result,
    'scan_started_at': m.scanStartedAt.toUtc().toIso8601String(),
    'first_packet_at': m.firstPacketAt?.toUtc().toIso8601String(),
    'scan_to_packet_ms': m.scanToPacketMs,
    'challenge_ms': m.challengeMs,
    'claim_ms': m.claimMs,
    'completion_ms': m.completionMs,
    'median_rssi': medianRssi,
    'sample_count': m.sampleCount,
    'via_relay': viaRelay,
    'auth_method': authMethod,
  };
}
