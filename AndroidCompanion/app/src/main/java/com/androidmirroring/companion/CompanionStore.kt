package com.androidmirroring.companion

import android.content.Context
import android.content.SharedPreferences
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

/**
 * Stores the 256-bit companion HMAC pairing secret and per-app notification privacy preferences
 * in private app storage (MODE_PRIVATE).
 */
object CompanionStore {
    private const val PREFS_NAME = "android_mirroring_companion_prefs"
    private const val KEY_SHARED_TOKEN = "shared_token_hex"
    private const val KEY_HIDE_SENSITIVE = "hide_sensitive_otp"
    private const val KEY_FORWARDING_ENABLED = "forwarding_enabled"
    private const val KEY_BLOCKED_PACKAGES = "blocked_packages"

    private fun prefs(context: Context): SharedPreferences =
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    @Synchronized
    fun getOrCreateTokenHex(context: Context): String {
        val p = prefs(context)
        val existing = p.getString(KEY_SHARED_TOKEN, null)
        if (!existing.isNullOrEmpty() && existing.length == 64) {
            return existing
        }
        val bytes = ByteArray(32)
        SecureRandom().nextBytes(bytes)
        val hex = bytes.joinToString("") { "%02x".format(it) }
        p.edit().putString(KEY_SHARED_TOKEN, hex).apply()
        return hex
    }

    @Synchronized
    fun setPairingTokenHex(context: Context, tokenHex: String): Boolean {
        val clean = tokenHex.trim().lowercase()
        if (clean.length != 64 || !clean.all { it in '0'..'9' || it in 'a'..'f' }) {
            return false
        }
        prefs(context).edit().putString(KEY_SHARED_TOKEN, clean).apply()
        return true
    }

    @Synchronized
    fun rotateTokenHex(context: Context): String {
        val bytes = ByteArray(32)
        SecureRandom().nextBytes(bytes)
        val hex = bytes.joinToString("") { "%02x".format(it) }
        prefs(context).edit().putString(KEY_SHARED_TOKEN, hex).apply()
        return hex
    }

    fun isForwardingEnabled(context: Context): Boolean =
        prefs(context).getBoolean(KEY_FORWARDING_ENABLED, true)

    fun setForwardingEnabled(context: Context, enabled: Boolean) {
        prefs(context).edit().putBoolean(KEY_FORWARDING_ENABLED, enabled).apply()
    }

    fun isHideSensitiveEnabled(context: Context): Boolean =
        prefs(context).getBoolean(KEY_HIDE_SENSITIVE, true)

    fun setHideSensitiveEnabled(context: Context, enabled: Boolean) {
        prefs(context).edit().putBoolean(KEY_HIDE_SENSITIVE, enabled).apply()
    }

    fun getBlockedPackages(context: Context): Set<String> =
        prefs(context).getStringSet(KEY_BLOCKED_PACKAGES, emptySet()) ?: emptySet()

    fun setPackageBlocked(context: Context, packageName: String, blocked: Boolean) {
        val next = getBlockedPackages(context).toMutableSet()
        if (blocked) next.add(packageName) else next.remove(packageName)
        prefs(context).edit().putStringSet(KEY_BLOCKED_PACKAGES, next).apply()
    }

    fun computeHmacSha256Hex(secretHex: String, message: String): String {
        val secretBytes = hexToBytes(secretHex)
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(secretBytes, "HmacSHA256"))
        val digest = mac.doFinal(message.toByteArray(Charsets.UTF_8))
        return digest.joinToString("") { "%02x".format(it) }
    }

    fun constantTimeEquals(a: String, b: String): Boolean {
        return MessageDigest.isEqual(a.toByteArray(Charsets.UTF_8), b.toByteArray(Charsets.UTF_8))
    }

    fun isLikelySensitiveOTP(title: String, text: String): Boolean {
        val combined = "$title $text"
        val otpKeyword = Regex("(?i)\\b(otp|verification code|security code|passcode|2fa|one-time|authenticate)\\b")
        val codeDigits = Regex("\\b\\d{4,8}\\b")
        return otpKeyword.containsMatchIn(combined) && codeDigits.containsMatchIn(combined)
    }

    private fun hexToBytes(hex: String): ByteArray {
        val len = hex.length
        val out = ByteArray(len / 2)
        var i = 0
        while (i < len) {
            out[i / 2] = ((Character.digit(hex[i], 16) shl 4) + Character.digit(hex[i + 1], 16)).toByte()
            i += 2
        }
        return out
    }
}
