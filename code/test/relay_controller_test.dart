import 'dart:convert';

import 'package:classlink/api/api_client.dart';
import 'package:classlink/attendance/relay_controller.dart';
import 'package:classlink/ble/teacher_broadcaster.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Radio extends TokenBroadcaster {
  _Radio({this.fails = false});
  final bool fails;
  BroadcastState _state = BroadcastState.idle;
  final tokens = <List<int>>[];
  int stops = 0;

  @override
  BroadcastState get state => _state;
  @override
  String? get errorMessage => fails ? 'Bluetooth is off.' : null;
  @override
  int get readsServed => 0;
  @override
  void updateToken(List<int> token) => tokens.add(token);
  @override
  Future<void> start() async {
    _state = fails ? BroadcastState.failure : BroadcastState.broadcasting;
    notifyListeners();
  }

  @override
  Future<void> stop() async {
    stops++;
    _state = BroadcastState.idle;
    notifyListeners();
  }
}

String _relayHex(int epoch) =>
    '02a1b2c3d4${epoch.toRadixString(16).padLeft(8, '0')}cafe0001${'ab' * 8}';

ClassLinkApi _api(http.Response Function(int call) respond) {
  var n = 0;
  return ClassLinkApi(
    baseUrl: 'https://api.test',
    tokenProvider: () async => 'tok',
    client: MockClient((request) async {
      // The first fetch is signed in; refreshes use the grant, no sign in.
      if (n == 0) {
        expect(request.url.path, '/v1/attendance/sessions/s-1/relay-token');
        expect(request.headers['Authorization'], 'Bearer tok');
      } else {
        expect(request.url.path, '/v1/attendance/relay/g-1');
        expect(request.headers.containsKey('Authorization'), isFalse);
      }
      return respond(n++);
    }),
  );
}

http.Response _token(int epoch) => http.Response(
  jsonEncode({
    'token_hex': _relayHex(epoch),
    'epoch': epoch,
    'period_seconds': 6, // refresh every 2 s
    'expires_at': '2099-01-01T00:00:00Z',
    'relay_grant': 'g-1',
  }),
  200,
);

http.Response _error(String code) =>
    http.Response(jsonEncode({'detail': code}), 409);

void main() {
  test('starts relaying the server token and refreshes it', () async {
    final radio = _Radio();
    final relay = RelayController(
      api: _api((n) => _token(n + 1)),
      sessionId: 's-1',
      broadcaster: radio,
    );
    addTearDown(relay.dispose);
    await relay.start();
    expect(relay.phase, RelayPhase.relaying);
    expect(radio.state, BroadcastState.broadcasting);
    expect(radio.tokens.single, hasLength(21));
    await Future<void>.delayed(const Duration(milliseconds: 2200));
    expect(radio.tokens, hasLength(2));
    expect(radio.tokens.last[8], 2); // epoch 2
  });

  test('keeps refreshing with the grant after sign out', () async {
    final radio = _Radio();
    var signedIn = true;
    var n = 0;
    final relay = RelayController(
      api: ClassLinkApi(
        baseUrl: 'https://api.test',
        tokenProvider: () async => signedIn ? 'tok' : null,
        client: MockClient((request) async => _token(++n)),
      ),
      sessionId: 's-1',
      broadcaster: radio,
    );
    addTearDown(relay.dispose);
    await relay.start();
    signedIn = false;
    await Future<void>.delayed(const Duration(milliseconds: 2200));
    expect(relay.phase, RelayPhase.relaying);
    expect(radio.tokens, hasLength(2));
  });

  test('stops for good when the server refuses', () async {
    final radio = _Radio();
    final relay = RelayController(
      api: _api((n) => n == 0 ? _token(1) : _error('session_not_active')),
      sessionId: 's-1',
      broadcaster: radio,
    );
    addTearDown(relay.dispose);
    await relay.start();
    await Future<void>.delayed(const Duration(milliseconds: 2200));
    expect(relay.phase, RelayPhase.stopped);
    expect(relay.message, 'The session ended.');
    expect(radio.stops, 1);
    expect(relay.isActive, isFalse);
  });

  test('a student who may not relay never starts the radio', () async {
    final radio = _Radio();
    final relay = RelayController(
      api: _api((_) => _error('relay_not_allowed')),
      sessionId: 's-1',
      broadcaster: radio,
    );
    addTearDown(relay.dispose);
    await relay.start();
    expect(relay.phase, RelayPhase.stopped);
    expect(relay.message, contains('no longer available'));
    expect(radio.tokens, isEmpty);
    expect(radio.state, BroadcastState.idle);
  });

  test('reports a radio that does not start', () async {
    final radio = _Radio(fails: true);
    final relay = RelayController(
      api: _api((n) => _token(1)),
      sessionId: 's-1',
      broadcaster: radio,
    );
    addTearDown(relay.dispose);
    await relay.start();
    expect(relay.phase, RelayPhase.failed);
    expect(relay.message, 'Bluetooth is off.');
  });

  test('stop turns the radio off', () async {
    final radio = _Radio();
    final relay = RelayController(
      api: _api((n) => _token(n + 1)),
      sessionId: 's-1',
      broadcaster: radio,
    );
    addTearDown(relay.dispose);
    await relay.start();
    await relay.stop();
    expect(relay.phase, RelayPhase.stopped);
    expect(relay.message, isNull);
    expect(radio.state, BroadcastState.idle);
  });
}
