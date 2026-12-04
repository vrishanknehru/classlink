import 'dart:io';

import 'package:flutter/widgets.dart';

import 'api/api_client.dart';
import 'attendance/evaluation.dart';
import 'attendance/relay_controller.dart';
import 'auth/auth_service.dart';
import 'config.dart';
import 'crypto/device_key.dart';
import 'crypto/device_key_service.dart';
import 'util/secure_store.dart';

/// Everything the screens share, built once at start up.
class AppServices {
  final AppConfig config;
  final SecureStore store;
  final AuthService auth;
  final ClassLinkApi api;
  final DeviceKeyStore keys;

  /// Signs attendance claims. Hardware backed with local authentication on
  /// Android and iOS.
  final DeviceKeyService deviceKey;

  AppServices({
    required this.config,
    required this.store,
    required this.auth,
    required this.api,
    required this.keys,
    required this.deviceKey,
  });

  factory AppServices.create({AppConfig? config, SecureStore? store}) {
    final cfg = config ?? AppConfig.fromEnvironment();
    final st = store ?? PlatformSecureStore();
    final auth = AuthService(cfg, st);
    final keys = DeviceKeyStore(st);
    return AppServices(
      config: cfg,
      store: st,
      auth: auth,
      api: ClassLinkApi(
        baseUrl: cfg.apiBaseUrl,
        tokenProvider: auth.validAccessToken,
      ),
      keys: keys,
      deviceKey: DeviceKeyService.forPlatform(keys),
    );
  }

  /// Students: make sure the server holds this phone's public key. Binding
  /// a new key revokes the old one, so a student has one phone at a time.
  Future<void> ensureDeviceBound(String userId) async {
    final publicKey = await deviceKey.publicKeyBase64();
    if (await keys.isBoundFor(userId, publicKey)) return;
    await api.bindDevice(
      publicKeyBase64: publicKey,
      label: '${Platform.operatingSystem} phone',
    );
    await keys.markBoundFor(userId, publicKey);
  }

  /// The evaluation switch and labels on the check in screen.
  final EvaluationSettings evaluation = EvaluationSettings();

  /// The relay this phone runs after a direct check in. Held here rather
  /// than in a screen so it outlives navigation and sign out.
  final ValueNotifier<RelayController?> relay = ValueNotifier(null);

  /// Start relaying for [sessionId], unless this phone already is.
  RelayController startRelay(String sessionId) {
    final current = relay.value;
    if (current != null && current.sessionId == sessionId) {
      if (!current.isActive) current.start();
      return current;
    }
    current?.dispose();
    final next = RelayController(api: api, sessionId: sessionId)..start();
    relay.value = next;
    return next;
  }

  // Signing out leaves the relay running until the session ends.
  Future<void> signOut() async {
    final userId = auth.session?.userId;
    if (userId != null) await keys.forgetBindingFor(userId);
    await auth.signOut();
  }
}

class AppScope extends InheritedWidget {
  final AppServices services;

  const AppScope({super.key, required this.services, required super.child});

  static AppServices of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope missing above this widget');
    return scope!.services;
  }

  @override
  bool updateShouldNotify(AppScope oldWidget) => services != oldWidget.services;
}
