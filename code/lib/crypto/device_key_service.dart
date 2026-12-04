import 'dart:io';

import 'package:flutter/services.dart';

import 'device_key.dart';

/// How the student proved it was them before the claim was signed. Sent
/// with the claim and shown on the roster, history and export.
abstract final class AuthMethod {
  static const biometric = 'biometric';
  static const deviceCredential = 'device_credential';

  /// Development builds without secure hardware (macOS, tests).
  static const none = 'none';
}

class SignedMessage {
  final String signatureBase64;
  final String authMethod;
  const SignedMessage(this.signatureBase64, this.authMethod);
}

/// Local authentication failed or was refused, so nothing was signed.
class DeviceAuthException implements Exception {
  /// cancelled, no_screen_lock, locked_out, unavailable or failed.
  final String code;
  final String message;
  const DeviceAuthException(this.code, this.message);

  @override
  String toString() => message;
}

/// The phone's attendance signing key.
///
/// On Android and iOS the private key lives in secure hardware (Android
/// Keystore, iOS Secure Enclave), cannot be exported, and only signs after
/// the student passes fingerprint, Face ID or the screen lock. The server
/// holds the public half and checks every claim against it.
abstract class DeviceKeyService {
  bool get isHardwareBacked;

  /// Base64 SubjectPublicKeyInfo DER of the P-256 public key, creating the
  /// key on first use.
  Future<String> publicKeyBase64();

  /// Ask the student to authenticate, then sign [message] (UTF-8) with
  /// ECDSA P-256 SHA-256. Throws [DeviceAuthException] if they do not.
  Future<SignedMessage> sign(String message, {required String reason});

  /// The hardware key on phones, the software key elsewhere.
  static DeviceKeyService forPlatform(DeviceKeyStore store) =>
      Platform.isAndroid || Platform.isIOS
      ? HardwareDeviceKeyService()
      : SoftwareDeviceKeyService(store);
}

/// The pointycastle key kept in secure storage. Used on macOS for
/// development and in tests; it does no local authentication, so claims
/// signed with it carry auth_method "none".
class SoftwareDeviceKeyService implements DeviceKeyService {
  final DeviceKeyStore store;
  SoftwareDeviceKeyService(this.store);

  @override
  bool get isHardwareBacked => false;

  @override
  Future<String> publicKeyBase64() async =>
      (await store.loadOrCreate()).publicKeyBase64;

  @override
  Future<SignedMessage> sign(String message, {required String reason}) async =>
      SignedMessage(
        (await store.loadOrCreate()).signBase64(message),
        AuthMethod.none,
      );
}

/// Talks to the native key code in MainActivity.kt and AppDelegate.swift.
class HardwareDeviceKeyService implements DeviceKeyService {
  static const _channel = MethodChannel('classlink/device_key');

  @override
  bool get isHardwareBacked => true;

  @override
  Future<String> publicKeyBase64() async {
    try {
      return (await _channel.invokeMethod<String>('publicKey'))!;
    } on PlatformException catch (e) {
      throw _mapError(e);
    }
  }

  @override
  Future<SignedMessage> sign(String message, {required String reason}) async {
    try {
      final result = await _channel.invokeMapMethod<String, Object?>('sign', {
        'message': message,
        'reason': reason,
      });
      return SignedMessage(
        result!['signature']! as String,
        result['authMethod']! as String,
      );
    } on PlatformException catch (e) {
      throw _mapError(e);
    }
  }

  static DeviceAuthException _mapError(PlatformException e) => switch (e.code) {
    'cancelled' => const DeviceAuthException(
      'cancelled',
      'Check in needs your fingerprint, face or screen lock. Tap Retry '
          'when ready.',
    ),
    'no_screen_lock' => const DeviceAuthException(
      'no_screen_lock',
      'Set a screen lock (PIN, pattern or password) in your phone '
          'settings to check in.',
    ),
    'locked_out' => const DeviceAuthException(
      'locked_out',
      'Too many failed attempts. Unlock your phone with its PIN, then '
          'retry.',
    ),
    'unavailable' => DeviceAuthException(
      'unavailable',
      'This phone has no secure key hardware, so it cannot check in '
          '(${e.message ?? 'unavailable'}).',
    ),
    _ => DeviceAuthException(
      'failed',
      'Could not confirm it is you (${e.message ?? e.code}). Retry.',
    ),
  };
}
