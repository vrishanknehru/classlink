package com.classlink.app

import android.app.KeyguardManager
import android.content.Context
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.security.keystore.StrongBoxUnavailableException
import android.security.keystore.UserNotAuthenticatedException
import android.util.Base64
import androidx.biometric.BiometricManager.Authenticators
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import io.flutter.plugin.common.MethodChannel
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.spec.ECGenParameterSpec

/**
 * The attendance signing key, an EC P-256 key held in Android Keystore.
 *
 * The private key never leaves secure hardware and cannot be exported. It is
 * created with user authentication required, so Keystore itself refuses to
 * sign unless the student passed fingerprint, face or the screen lock in the
 * last [AUTH_SECONDS] seconds. The app shows BiometricPrompt right before
 * signing; skipping the prompt cannot produce a signature.
 *
 * Errors use the codes the Dart side maps to messages: cancelled,
 * no_screen_lock, locked_out, unavailable, failed.
 */
class DeviceKeys(private val activity: FragmentActivity) {
    companion object {
        private const val ALIAS = "classlink_device_key_v2"
        private const val AUTH_SECONDS = 15
    }

    private class KeyError(val code: String, message: String) : Exception(message)

    private fun keyStore(): KeyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    private fun ensureKey() {
        if (keyStore().containsAlias(ALIAS)) return
        val keyguard = activity.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
        if (!keyguard.isDeviceSecure) {
            throw KeyError("no_screen_lock", "No screen lock is set")
        }
        // Prefer a dedicated secure chip (StrongBox) where the phone has one.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                generate(strongBox = true)
                return
            } catch (_: StrongBoxUnavailableException) {
                // Fall through to the trusted execution environment.
            }
        }
        generate(strongBox = false)
    }

    private fun generate(strongBox: Boolean) {
        val builder = KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_SIGN)
            .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
            .setDigests(KeyProperties.DIGEST_SHA256)
            .setUserAuthenticationRequired(true)
            .setInvalidatedByBiometricEnrollment(false)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            builder.setUserAuthenticationParameters(
                AUTH_SECONDS,
                KeyProperties.AUTH_BIOMETRIC_STRONG or KeyProperties.AUTH_DEVICE_CREDENTIAL,
            )
        } else {
            @Suppress("DEPRECATION")
            builder.setUserAuthenticationValidityDurationSeconds(AUTH_SECONDS)
        }
        if (strongBox && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            builder.setIsStrongBoxBacked(true)
        }
        KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore").apply {
            initialize(builder.build())
            generateKeyPair()
        }
    }

    /** Base64 SubjectPublicKeyInfo DER, the format the server stores. */
    fun publicKey(result: MethodChannel.Result) {
        try {
            ensureKey()
            val cert = keyStore().getCertificate(ALIAS)
            result.success(Base64.encodeToString(cert.publicKey.encoded, Base64.NO_WRAP))
        } catch (e: KeyError) {
            result.error(e.code, e.message, null)
        } catch (e: Exception) {
            result.error("unavailable", e.javaClass.simpleName, null)
        }
    }

    fun sign(message: String, reason: String, result: MethodChannel.Result) {
        try {
            ensureKey()
        } catch (e: KeyError) {
            result.error(e.code, e.message, null)
            return
        } catch (e: Exception) {
            result.error("unavailable", e.javaClass.simpleName, null)
            return
        }
        // API 30+ accepts strong biometrics or the screen lock in one prompt.
        // Older versions only allow weak biometrics alongside the screen lock.
        val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Authenticators.BIOMETRIC_STRONG or Authenticators.DEVICE_CREDENTIAL
        } else {
            Authenticators.BIOMETRIC_WEAK or Authenticators.DEVICE_CREDENTIAL
        }
        val info = BiometricPrompt.PromptInfo.Builder()
            .setTitle("Check in")
            .setSubtitle(reason)
            .setAllowedAuthenticators(allowed)
            .build()
        var replied = false
        fun reply(block: () -> Unit) {
            if (!replied) {
                replied = true
                block()
            }
        }
        val callback = object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(auth: BiometricPrompt.AuthenticationResult) {
                val method = if (auth.authenticationType ==
                    BiometricPrompt.AUTHENTICATION_RESULT_TYPE_BIOMETRIC
                ) "biometric" else "device_credential"
                reply { signNow(message, method, result) }
            }

            override fun onAuthenticationError(code: Int, text: CharSequence) {
                val mapped = when (code) {
                    BiometricPrompt.ERROR_USER_CANCELED,
                    BiometricPrompt.ERROR_NEGATIVE_BUTTON,
                    BiometricPrompt.ERROR_CANCELED,
                    -> "cancelled"
                    BiometricPrompt.ERROR_LOCKOUT,
                    BiometricPrompt.ERROR_LOCKOUT_PERMANENT,
                    -> "locked_out"
                    BiometricPrompt.ERROR_NO_DEVICE_CREDENTIAL -> "no_screen_lock"
                    else -> "failed"
                }
                reply { result.error(mapped, text.toString(), null) }
            }
            // onAuthenticationFailed is a single bad try; the prompt stays up.
        }
        activity.runOnUiThread {
            BiometricPrompt(activity, ContextCompat.getMainExecutor(activity), callback)
                .authenticate(info)
        }
    }

    private fun signNow(message: String, method: String, result: MethodChannel.Result) {
        try {
            val key = keyStore().getKey(ALIAS, null) as PrivateKey
            val signature = Signature.getInstance("SHA256withECDSA").run {
                initSign(key)
                update(message.toByteArray(Charsets.UTF_8))
                sign()
            }
            result.success(
                mapOf(
                    "signature" to Base64.encodeToString(signature, Base64.NO_WRAP),
                    "authMethod" to method,
                ),
            )
        } catch (_: UserNotAuthenticatedException) {
            // Weak face unlock on Android 9 and 10 does not unlock Keystore.
            result.error(
                "failed",
                "Use your fingerprint or screen lock PIN instead of face unlock",
                null,
            )
        } catch (_: KeyPermanentlyInvalidatedException) {
            // The screen lock was removed and re-added. Make a new key; the
            // app rebinds it on next start and the server revokes the old one.
            keyStore().deleteEntry(ALIAS)
            result.error("failed", "Your phone's key was reset. Restart ClassLink and retry", null)
        } catch (e: Exception) {
            result.error("failed", e.javaClass.simpleName, null)
        }
    }
}
