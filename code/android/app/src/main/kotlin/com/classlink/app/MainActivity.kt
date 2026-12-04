package com.classlink.app

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// A FragmentActivity so BiometricPrompt can show over the app.
class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val keys = DeviceKeys(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "classlink/device_key")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "publicKey" -> keys.publicKey(result)
                    "sign" -> keys.sign(
                        call.argument<String>("message") ?: "",
                        call.argument<String>("reason") ?: "Confirm it is you",
                        result,
                    )
                    else -> result.notImplemented()
                }
            }
    }
}
