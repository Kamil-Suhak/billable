package com.billable.app

import android.content.Context
import android.content.SharedPreferences
import android.media.AudioAttributes
import android.os.Build
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.util.Log
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Shared native preferences, AndroidKeyStore AES-GCM credential storage,
 * Forecast Widget cache, and haptic feedback helper.
 */
object BillableStore {
    const val PREFS_NAME = "billable_widget_prefs"
    const val KEY_API_URL = "api_base_url"
    const val KEY_TOKEN_ENCRYPTED = "device_token_enc"
    const val KEY_HAPTICS = "vibrations_enabled"
    const val KEY_IS_CLOCKED_IN = "is_clocked_in"
    const val KEY_FORECAST_JSON = "widget_forecast_json"
    const val KEY_FORECAST_ETAG = "widget_forecast_etag"
    const val MOCK_BASE_URL = "mock://local"

    private const val TAG = "BillableStore"
    private const val KEYSTORE_PROVIDER = "AndroidKeyStore"
    private const val KEYSTORE_ALIAS = "billable_widget_token_key"
    private const val AES_GCM_TRANSFORMATION = "AES/GCM/NoPadding"
    private const val GCM_TAG_LENGTH_BITS = 128

    private val keystoreLock = Any()

    fun prefs(context: Context): SharedPreferences {
        return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    }

    private fun getOrCreateTokenKey(): SecretKey {
        synchronized(keystoreLock) {
            val keyStore = KeyStore.getInstance(KEYSTORE_PROVIDER).apply { load(null) }
            val existing = keyStore.getKey(KEYSTORE_ALIAS, null) as? SecretKey
            if (existing != null) return existing

            val keyGenerator = KeyGenerator.getInstance(
                KeyProperties.KEY_ALGORITHM_AES,
                KEYSTORE_PROVIDER,
            )
            val spec = KeyGenParameterSpec.Builder(
                KEYSTORE_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
            keyGenerator.init(spec)
            return keyGenerator.generateKey()
        }
    }

    fun saveDeviceToken(context: Context, token: String) {
        val store = prefs(context)
        if (token.isEmpty()) {
            store.edit().remove(KEY_TOKEN_ENCRYPTED).apply()
            return
        }
        try {
            val cipher = Cipher.getInstance(AES_GCM_TRANSFORMATION)
            cipher.init(Cipher.ENCRYPT_MODE, getOrCreateTokenKey())
            val iv = cipher.iv
            val ciphertext = cipher.doFinal(token.toByteArray(Charsets.UTF_8))
            val combined = ByteArray(1 + iv.size + ciphertext.size)
            combined[0] = iv.size.toByte()
            System.arraycopy(iv, 0, combined, 1, iv.size)
            System.arraycopy(ciphertext, 0, combined, 1 + iv.size, ciphertext.size)
            val encoded = Base64.encodeToString(combined, Base64.NO_WRAP)
            store.edit().putString(KEY_TOKEN_ENCRYPTED, encoded).apply()
        } catch (e: Exception) {
            Log.e(TAG, "Failed to encrypt device token", e)
            store.edit().remove(KEY_TOKEN_ENCRYPTED).apply()
        }
    }

    fun loadDeviceToken(context: Context): String {
        val store = prefs(context)
        val encrypted = store.getString(KEY_TOKEN_ENCRYPTED, null) ?: return ""
        return try {
            val combined = Base64.decode(encrypted, Base64.NO_WRAP)
            if (combined.size < 2) return ""
            val ivLength = combined[0].toInt() and 0xFF
            if (combined.size <= 1 + ivLength) return ""
            val iv = combined.copyOfRange(1, 1 + ivLength)
            val ciphertext = combined.copyOfRange(1 + ivLength, combined.size)
            val cipher = Cipher.getInstance(AES_GCM_TRANSFORMATION)
            cipher.init(
                Cipher.DECRYPT_MODE,
                getOrCreateTokenKey(),
                GCMParameterSpec(GCM_TAG_LENGTH_BITS, iv),
            )
            String(cipher.doFinal(ciphertext), Charsets.UTF_8)
        } catch (e: Exception) {
            Log.e(TAG, "Failed to decrypt device token", e)
            ""
        }
    }

    fun readCredentials(context: Context): Pair<String, String>? {
        val store = prefs(context)
        val baseUrl = store.getString(KEY_API_URL, null)
            ?.trim()
            ?.trimEnd('/')
            ?: ""
        val token = loadDeviceToken(context).trim()
        if (baseUrl.isEmpty() || token.isEmpty()) return null
        return baseUrl to token
    }

    fun saveForecastCache(context: Context, json: String, etag: String?) {
        val editor = prefs(context).edit().putString(KEY_FORECAST_JSON, json)
        if (!etag.isNullOrBlank()) {
            editor.putString(KEY_FORECAST_ETAG, etag)
        }
        editor.apply()
    }

    fun loadForecastCache(context: Context): Pair<String?, String?> {
        val store = prefs(context)
        return store.getString(KEY_FORECAST_JSON, null) to store.getString(KEY_FORECAST_ETAG, null)
    }

    fun triggerHaptic(context: Context) {
        val enabled = prefs(context).getBoolean(KEY_HAPTICS, true)
        if (!enabled) return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                val manager = context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
                val vibrator = manager?.defaultVibrator
                    ?: context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
                val attrs = VibrationAttributes.Builder()
                    .setUsage(VibrationAttributes.USAGE_NOTIFICATION)
                    .build()
                vibrator?.vibrate(VibrationEffect.createOneShot(60L, 190), attrs)
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val vibrator = context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
                val audioAttrs = AudioAttributes.Builder()
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                    .build()
                vibrator?.vibrate(VibrationEffect.createOneShot(60L, 190), audioAttrs)
            } else {
                @Suppress("DEPRECATION")
                val vibrator = context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
                @Suppress("DEPRECATION")
                vibrator?.vibrate(60L)
            }
        } catch (_: Exception) {
        }
    }
}
