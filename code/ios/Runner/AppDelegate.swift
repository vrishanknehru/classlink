import Flutter
import LocalAuthentication
import Security
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "ClassLinkDeviceKeys") {
      DeviceKeys.register(messenger: registrar.messenger())
    }
  }
}

// MARK: - Device key

/// The attendance signing key, an EC P-256 key created inside the Secure
/// Enclave. The private key cannot leave the chip and its access control
/// requires user presence, so iOS itself demands Face ID, Touch ID or the
/// passcode before it will sign. The app authenticates first with an
/// LAContext and hands that context to the key, so the student sees a single
/// Face ID prompt.
///
/// Errors use the codes the Dart side maps to messages: cancelled,
/// no_screen_lock, locked_out, unavailable, failed.
final class DeviceKeys {
  private static let tag = "com.classlink.app.device_key.v2".data(using: .utf8)!

  /// SubjectPublicKeyInfo header for an uncompressed P-256 point.
  private static let spkiHeader: [UInt8] = [
    0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01,
    0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00,
  ]

  private struct KeyError: Error {
    let code: String
    let message: String
  }

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "classlink/device_key", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "publicKey":
        publicKey(result)
      case "sign":
        sign(
          message: args["message"] as? String ?? "",
          reason: args["reason"] as? String ?? "Confirm it is you",
          result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func reply(_ result: @escaping FlutterResult, _ error: KeyError) {
    DispatchQueue.main.async {
      result(FlutterError(code: error.code, message: error.message, details: nil))
    }
  }

  private static func loadKey(context: LAContext?) throws -> SecKey? {
    var query: [String: Any] = [
      kSecClass as String: kSecClassKey,
      kSecAttrApplicationTag as String: tag,
      kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
      kSecReturnRef as String: true,
    ]
    if let context { query[kSecUseAuthenticationContext as String] = context }
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let item else {
      throw KeyError(code: "unavailable", message: "Keychain error \(status)")
    }
    return (item as! SecKey)
  }

  private static func createKey() throws -> SecKey {
    var policyError: NSError?
    if !LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &policyError) {
      throw KeyError(code: "no_screen_lock", message: "No passcode is set")
    }
    var cfError: Unmanaged<CFError>?
    guard
      let access = SecAccessControlCreateWithFlags(
        kCFAllocatorDefault,
        kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
        [.privateKeyUsage, .userPresence],
        &cfError)
    else {
      throw KeyError(code: "unavailable", message: "Access control failed")
    }
    let attributes: [String: Any] = [
      kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
      kSecAttrKeySizeInBits as String: 256,
      kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
      kSecPrivateKeyAttrs as String: [
        kSecAttrIsPermanent as String: true,
        kSecAttrApplicationTag as String: tag,
        kSecAttrAccessControl as String: access,
      ],
    ]
    guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &cfError) else {
      // The simulator and very old devices have no Secure Enclave.
      throw KeyError(code: "unavailable", message: "No Secure Enclave")
    }
    return key
  }

  private static func ensureKey() throws -> SecKey {
    if let key = try loadKey(context: nil) { return key }
    return try createKey()
  }

  /// Base64 SubjectPublicKeyInfo DER, the format the server stores.
  private static func publicKey(_ result: @escaping FlutterResult) {
    do {
      let key = try ensureKey()
      guard let pub = SecKeyCopyPublicKey(key),
        let point = SecKeyCopyExternalRepresentation(pub, nil) as Data?
      else {
        throw KeyError(code: "unavailable", message: "No public key")
      }
      result((Data(spkiHeader) + point).base64EncodedString())
    } catch let e as KeyError {
      reply(result, e)
    } catch {
      reply(result, KeyError(code: "unavailable", message: "\(error)"))
    }
  }

  private static func sign(message: String, reason: String, result: @escaping FlutterResult) {
    do {
      _ = try ensureKey()
    } catch let e as KeyError {
      reply(result, e)
      return
    } catch {
      reply(result, KeyError(code: "unavailable", message: "\(error)"))
      return
    }
    // Try Face ID / Touch ID first; "Use passcode" or no biometrics falls
    // back to the passcode, which is recorded as device_credential.
    let bio = LAContext()
    bio.localizedFallbackTitle = "Use passcode"
    var bioError: NSError?
    if bio.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &bioError) {
      bio.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) {
        ok, error in
        if ok {
          signNow(message, context: bio, method: "biometric", result: result)
          return
        }
        let code = (error as? LAError)?.code
        switch code {
        case .userFallback?, .biometryLockout?:
          withPasscode(message, reason: reason, result: result)
        case .userCancel?, .appCancel?, .systemCancel?:
          reply(result, KeyError(code: "cancelled", message: "Cancelled"))
        default:
          reply(result, KeyError(code: "failed", message: error?.localizedDescription ?? "Failed"))
        }
      }
    } else {
      withPasscode(message, reason: reason, result: result)
    }
  }

  private static func withPasscode(
    _ message: String, reason: String, result: @escaping FlutterResult
  ) {
    let ctx = LAContext()
    ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, error in
      if ok {
        signNow(message, context: ctx, method: "device_credential", result: result)
        return
      }
      switch (error as? LAError)?.code {
      case .userCancel?, .appCancel?, .systemCancel?:
        reply(result, KeyError(code: "cancelled", message: "Cancelled"))
      case .passcodeNotSet?:
        reply(result, KeyError(code: "no_screen_lock", message: "No passcode is set"))
      default:
        reply(result, KeyError(code: "locked_out", message: error?.localizedDescription ?? "Locked"))
      }
    }
  }

  private static func signNow(
    _ message: String, context: LAContext, method: String, result: @escaping FlutterResult
  ) {
    do {
      guard let key = try loadKey(context: context) else {
        throw KeyError(code: "unavailable", message: "Key missing")
      }
      var cfError: Unmanaged<CFError>?
      guard
        let signature = SecKeyCreateSignature(
          key, .ecdsaSignatureMessageX962SHA256, Data(message.utf8) as CFData, &cfError)
          as Data?
      else {
        throw KeyError(code: "failed", message: "Signing refused")
      }
      DispatchQueue.main.async {
        result(["signature": signature.base64EncodedString(), "authMethod": method])
      }
    } catch let e as KeyError {
      reply(result, e)
    } catch {
      reply(result, KeyError(code: "failed", message: "\(error)"))
    }
  }
}
