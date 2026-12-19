package com.billable.app.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.media.AudioAttributes
import android.os.Build
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.widget.RemoteViews
import androidx.annotation.Keep
import com.billable.app.BillableLiveUpdateSync
import com.billable.app.R
import com.billable.app.ui.overlay.FloatingCardActivity
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject
import android.os.Bundle
import android.view.View
import android.content.BroadcastReceiver.PendingResult
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.util.Log
import java.security.KeyStore
import java.security.MessageDigest
import java.security.SecureRandom
import java.text.SimpleDateFormat
import java.time.Instant
import java.util.Date
import java.util.Locale
import java.util.UUID
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class WorkHoursWidgetReceiver : AppWidgetProvider() {

    companion object {
        const val ACTION_CLOCK_IN = "com.billable.app.ACTION_CLOCK_IN"
        const val ACTION_CLOCK_OUT = "com.billable.app.ACTION_CLOCK_OUT"
        const val ACTION_SYNC = "com.billable.app.ACTION_SYNC"
        const val PREFS_NAME = "billable_widget_prefs"
        const val KEY_API_URL = "api_base_url"
        const val KEY_TOKEN = "device_token"
        const val KEY_TOKEN_ENCRYPTED = "device_token_enc"
        const val KEY_HAPTICS = "vibrations_enabled"
        const val KEY_IS_CLOCKED_IN = "is_clocked_in"
        const val MOCK_BASE_URL = "mock://local"
        private const val TAG = "WorkHoursWidget"
        private const val KEY_INTERNAL_SECRET = "widget_internal_secret"
        private const val EXTRA_INTERNAL_SECRET = "com.billable.app.EXTRA_INTERNAL_SECRET"
        private const val KEYSTORE_PROVIDER = "AndroidKeyStore"
        private const val KEYSTORE_ALIAS = "billable_widget_token_key"
        private const val AES_GCM_TRANSFORMATION = "AES/GCM/NoPadding"
        private const val GCM_TAG_LENGTH_BITS = 128

        private val secretLock = Any()

        private fun getOrCreateInternalSecret(context: Context): String {
            synchronized(secretLock) {
                val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                val existing = prefs.getString(KEY_INTERNAL_SECRET, null)
                if (!existing.isNullOrBlank()) return existing

                val bytes = ByteArray(32)
                SecureRandom().nextBytes(bytes)
                val generated = Base64.encodeToString(bytes, Base64.NO_WRAP)
                prefs.edit().putString(KEY_INTERNAL_SECRET, generated).apply()
                return generated
            }
        }

        private fun isAuthorizedActionBroadcast(context: Context, intent: Intent): Boolean {
            val provided = intent.getStringExtra(EXTRA_INTERNAL_SECRET) ?: return false
            val expected = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getString(KEY_INTERNAL_SECRET, null)
                ?: return false
            if (provided.isEmpty() || expected.isEmpty()) return false
            return MessageDigest.isEqual(
                provided.toByteArray(Charsets.UTF_8),
                expected.toByteArray(Charsets.UTF_8)
            )
        }

        private val client = OkHttpClient.Builder()
            .connectTimeout(5, TimeUnit.SECONDS)
            .readTimeout(5, TimeUnit.SECONDS)
            .writeTimeout(5, TimeUnit.SECONDS)
            .callTimeout(8, TimeUnit.SECONDS)
            .build()
        private val JSON_MEDIA_TYPE = "application/json; charset=utf-8".toMediaType()
        private val keystoreLock = Any()

        private fun getOrCreateTokenKey(): SecretKey {
            synchronized(keystoreLock) {
                val keyStore = KeyStore.getInstance(KEYSTORE_PROVIDER).apply { load(null) }
                val existing = keyStore.getKey(KEYSTORE_ALIAS, null) as? SecretKey
                if (existing != null) return existing

                val keyGenerator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE_PROVIDER)
                val spec = KeyGenParameterSpec.Builder(
                    KEYSTORE_ALIAS,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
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
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val trimmed = token.trim()
            if (trimmed.isEmpty()) {
                prefs.edit()
                    .remove(KEY_TOKEN_ENCRYPTED)
                    .remove(KEY_TOKEN)
                    .apply()
                return
            }

            val cipher = Cipher.getInstance(AES_GCM_TRANSFORMATION)
            cipher.init(Cipher.ENCRYPT_MODE, getOrCreateTokenKey())
            val encrypted = cipher.doFinal(trimmed.toByteArray(Charsets.UTF_8))
            val ivBase64 = Base64.encodeToString(cipher.iv, Base64.NO_WRAP)
            val cipherBase64 = Base64.encodeToString(encrypted, Base64.NO_WRAP)

            prefs.edit()
                .putString(KEY_TOKEN_ENCRYPTED, "$ivBase64:$cipherBase64")
                .remove(KEY_TOKEN)
                .apply()
        }

        fun loadDeviceToken(context: Context): String {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val encryptedPayload = prefs.getString(KEY_TOKEN_ENCRYPTED, null)
            if (!encryptedPayload.isNullOrBlank()) {
                val parts = encryptedPayload.split(":", limit = 2)
                if (parts.size == 2) {
                    try {
                        val iv = Base64.decode(parts[0], Base64.NO_WRAP)
                        val cipherBytes = Base64.decode(parts[1], Base64.NO_WRAP)
                        val cipher = Cipher.getInstance(AES_GCM_TRANSFORMATION)
                        cipher.init(
                            Cipher.DECRYPT_MODE,
                            getOrCreateTokenKey(),
                            GCMParameterSpec(GCM_TAG_LENGTH_BITS, iv)
                        )
                        return String(cipher.doFinal(cipherBytes), Charsets.UTF_8)
                    } catch (_: Exception) {
                        return ""
                    }
                }
                return ""
            }

            val legacyToken = prefs.getString(KEY_TOKEN, null)?.trim()
            if (!legacyToken.isNullOrEmpty()) {
                runCatching { saveDeviceToken(context, legacyToken) }
                return legacyToken
            }
            return ""
        }

        fun triggerHaptic(context: Context) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            if (!prefs.getBoolean(KEY_HAPTICS, true)) return

            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    val manager = context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
                    val vibrator = manager?.defaultVibrator ?: context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
                    val attrs = VibrationAttributes.Builder()
                        .setUsage(VibrationAttributes.USAGE_NOTIFICATION)
                        .build()
                    val effect = VibrationEffect.createOneShot(80L, 200)
                    vibrator?.vibrate(effect, attrs)
                } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    val vibrator = context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
                    val audioAttrs = AudioAttributes.Builder()
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                        .build()
                    val effect = VibrationEffect.createOneShot(80L, 200)
                    vibrator?.vibrate(effect, audioAttrs)
                } else {
                    @Suppress("DEPRECATION")
                    val vibrator = context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
                    @Suppress("DEPRECATION")
                    vibrator?.vibrate(80L)
                }
            } catch (_: Exception) {}
        }
        @Keep
        @JvmStatic
        fun syncStatus(context: Context, isClockedIn: Boolean, syncTime: String?) {
            val appContext = context.applicationContext
            val effectiveSyncTime = syncTime?.takeIf { it.isNotBlank() }
                ?: SimpleDateFormat("HH:mm", Locale.getDefault()).format(Date())
            val prefs = appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit().putBoolean(KEY_IS_CLOCKED_IN, isClockedIn).commit()
            updateAllWidgets(appContext, isClockedIn, effectiveSyncTime)
        }

        fun updateAllWidgets(context: Context, isClockedIn: Boolean?, syncText: String) {
            val appWidgetManager = AppWidgetManager.getInstance(context)
            val ids = appWidgetManager.getAppWidgetIds(ComponentName(context, WorkHoursWidgetReceiver::class.java))
            for (id in ids) {
                updateWidgetView(context, appWidgetManager, id, isClockedIn, syncText)
            }
        }

        fun updateWidgetView(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetId: Int,
            isClockedIn: Boolean?,
            syncText: String = ""
        ) {
            val views = RemoteViews(context.packageName, R.layout.work_hours_widget)
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

            // Status badge configuration
            when (isClockedIn) {
                true -> {
                    views.setInt(R.id.widget_status, "setBackgroundResource", R.drawable.widget_status_in)
                    views.setTextColor(R.id.widget_status, Color.parseColor("#34D399"))
                    views.setTextViewText(R.id.widget_status, "● CLOCKED IN")
                }
                false -> {
                    views.setInt(R.id.widget_status, "setBackgroundResource", R.drawable.widget_status_out)
                    views.setTextColor(R.id.widget_status, Color.parseColor("#94A3B8"))
                    views.setTextViewText(R.id.widget_status, "○ CLOCKED OUT")
                }
                null -> {
                    views.setInt(R.id.widget_status, "setBackgroundResource", R.drawable.widget_status_out)
                    views.setTextColor(R.id.widget_status, Color.parseColor("#94A3B8"))
                    views.setTextViewText(R.id.widget_status, "⋯ SYNCING")
                }
            }

            if (syncText.isNotEmpty()) {
                val displayText = if (syncText == "Setup") "Setup in App" else "Synced $syncText"
                views.setTextViewText(R.id.widget_sync_time, displayText)
            }

            val internalSecret = getOrCreateInternalSecret(context)

            // PendingIntent for Clock In
            val clockInIntent = Intent(context, WorkHoursWidgetReceiver::class.java).apply {
                action = ACTION_CLOCK_IN
                putExtra(EXTRA_INTERNAL_SECRET, internalSecret)
            }
            val clockInPending = PendingIntent.getBroadcast(
                context, 101, clockInIntent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.btn_clock_in, clockInPending)

            // PendingIntent for Clock Out
            val clockOutIntent = Intent(context, WorkHoursWidgetReceiver::class.java).apply {
                action = ACTION_CLOCK_OUT
                putExtra(EXTRA_INTERNAL_SECRET, internalSecret)
            }
            val clockOutPending = PendingIntent.getBroadcast(
                context, 102, clockOutIntent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.btn_clock_out, clockOutPending)

            // PendingIntent for Manual Sync button
            val syncIntent = Intent(context, WorkHoursWidgetReceiver::class.java).apply {
                action = ACTION_SYNC
                putExtra(EXTRA_INTERNAL_SECRET, internalSecret)
            }
            val syncPending = PendingIntent.getBroadcast(
                context, 103, syncIntent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.btn_sync, syncPending)

            // Direct PendingIntent.getActivity to FloatingCardActivity (zero trampoline)
            val floatingCardPending = FloatingCardActivity.createPendingIntent(context, requestCode = 201)
            views.setOnClickPendingIntent(R.id.widget_title, floatingCardPending)
            views.setOnClickPendingIntent(R.id.widget_status, floatingCardPending)

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }

    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        for (appWidgetId in appWidgetIds) {
            updateWidgetView(context, appWidgetManager, appWidgetId, isClockedIn = null, syncText = "")
        }
        val pendingResult = goAsync()
        refreshStatusAsync(context, pendingResult)
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle
    ) {
        super.onAppWidgetOptionsChanged(context, appWidgetManager, appWidgetId, newOptions)
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val isClockedIn = if (prefs.contains(KEY_IS_CLOCKED_IN)) prefs.getBoolean(KEY_IS_CLOCKED_IN, false) else null
        updateWidgetView(context, appWidgetManager, appWidgetId, isClockedIn, syncText = "")
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        when (intent.action) {
            ACTION_CLOCK_IN -> {
                if (!isAuthorizedActionBroadcast(context, intent)) return
                triggerHaptic(context)
                executeClockAction(context, "clock-in", goAsync())
            }
            ACTION_CLOCK_OUT -> {
                if (!isAuthorizedActionBroadcast(context, intent)) return
                triggerHaptic(context)
                executeClockAction(context, "clock-out", goAsync())
            }
            ACTION_SYNC -> {
                if (!isAuthorizedActionBroadcast(context, intent)) return
                triggerHaptic(context)
                refreshStatusAsync(context, goAsync())
            }
        }
    }

    private fun executeClockAction(context: Context, operation: String, pendingResult: PendingResult?) {
        CoroutineScope(Dispatchers.IO).launch {
            try {
                val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                val baseUrl = prefs.getString(KEY_API_URL, null)?.trim()?.trimEnd('/')
                val token = loadDeviceToken(context).trim()

                if (baseUrl == MOCK_BASE_URL) {
                    val isClockedIn = operation == "clock-in"
                    prefs.edit().putBoolean(KEY_IS_CLOCKED_IN, isClockedIn).apply()
                    val nowMs = System.currentTimeMillis()
                    BillableLiveUpdateSync.sync(
                        context = context.applicationContext,
                        isClockedIn = isClockedIn,
                        activeSinceMs = if (isClockedIn) nowMs else null,
                        targetEndMs = if (isClockedIn) nowMs + 8 * 3600_000L else null,
                        location = if (isClockedIn) "remote" else null,
                    )
                    val syncTime = SimpleDateFormat("HH:mm", Locale.getDefault()).format(Date())
                    withContext(Dispatchers.Main) {
                        updateAllWidgets(context, isClockedIn, "Demo $syncTime")
                    }
                    return@launch
                }

                if (baseUrl.isNullOrEmpty() || token.isEmpty()) {
                    withContext(Dispatchers.Main) {
                        updateAllWidgets(context, isClockedIn = null, syncText = "Setup")
                    }
                    return@launch
                }
                val requestId = UUID.randomUUID().toString()

                val jsonBody = JSONObject().apply {
                    put("requestId", requestId)
                    put("source", "android_widget")
                }

                val request = Request.Builder()
                    .url("$baseUrl/api/v1/$operation")
                    .post(jsonBody.toString().toRequestBody(JSON_MEDIA_TYPE))
                    .apply {
                        if (token.isNotEmpty()) addHeader("Authorization", "Bearer $token")
                    }
                    .build()

                try {
                    client.newCall(request).execute().use { response ->
                        handleWidgetStateResponse(context, prefs, response, errorSyncText = "Err")
                    }
                } catch (e: Exception) {
                    Log.w(TAG, "Widget $operation failed", e)
                    val lastKnown = if (prefs.contains(KEY_IS_CLOCKED_IN)) prefs.getBoolean(KEY_IS_CLOCKED_IN, false) else null
                    withContext(Dispatchers.Main) {
                        updateAllWidgets(context, isClockedIn = lastKnown, syncText = "Offline")
                    }
                }
            } finally {
                runCatching { pendingResult?.finish() }
            }
        }
    }

    private suspend fun handleWidgetStateResponse(
        context: Context,
        prefs: android.content.SharedPreferences,
        response: okhttp3.Response,
        errorSyncText: String
    ) {
        val responseBody = response.body?.string()
        val lastKnown = if (prefs.contains(KEY_IS_CLOCKED_IN)) prefs.getBoolean(KEY_IS_CLOCKED_IN, false) else null
        if (!response.isSuccessful || responseBody.isNullOrBlank()) {
            Log.w(TAG, "Widget HTTP ${response.code}: ${responseBody?.take(200)}")
            val errLabel = if (!response.isSuccessful) "$errorSyncText ${response.code}" else errorSyncText
            withContext(Dispatchers.Main) {
                updateAllWidgets(context, isClockedIn = lastKnown, syncText = errLabel)
            }
            return
        }

        val json = JSONObject(responseBody)
        if (!json.has("state")) {
            withContext(Dispatchers.Main) {
                updateAllWidgets(context, isClockedIn = lastKnown, syncText = errorSyncText)
            }
            return
        }

        val state = json.optString("state", "")
        if (state != "clocked_in" && state != "clocked_out") {
            withContext(Dispatchers.Main) {
                updateAllWidgets(context, isClockedIn = lastKnown, syncText = errorSyncText)
            }
            return
        }

        val isClockedIn = state == "clocked_in"
        prefs.edit().putBoolean(KEY_IS_CLOCKED_IN, isClockedIn).apply()
        val syncTime = SimpleDateFormat("HH:mm", Locale.getDefault()).format(Date())

        val activeSinceMs = optNullableString(json, "activeSince")?.let(::parseIsoMs)
        val targetEndMs = optNullableString(json, "targetClockOutUtc")?.let(::parseIsoMs)
        val latest = json.optJSONObject("latestEvent")
        val location = optNullableString(json, "activeLocation")
            ?: latest?.let { optNullableString(it, "location") }?.takeIf {
                isClockedIn && optNullableString(latest, "eventType") == "clock_in"
            }
        val targetProgress = if (json.has("targetProgress") && !json.isNull("targetProgress")) {
            json.optDouble("targetProgress").takeIf { it.isFinite() }
        } else {
            null
        }
        BillableLiveUpdateSync.sync(
            context = context.applicationContext,
            isClockedIn = isClockedIn,
            activeSinceMs = activeSinceMs,
            targetEndMs = targetEndMs,
            location = location,
            targetProgress = targetProgress,
        )

        withContext(Dispatchers.Main) {
            updateAllWidgets(context, isClockedIn, syncTime)
        }
    }

    private fun optNullableString(json: JSONObject, key: String): String? {
        if (json.isNull(key)) return null
        return json.optString(key, "").trim().takeIf { it.isNotEmpty() }
    }

    private fun parseIsoMs(raw: String): Long? {
        return runCatching { Instant.parse(raw.trim()).toEpochMilli() }.getOrNull()
    }

    private fun refreshStatusAsync(context: Context, pendingResult: PendingResult?) {
        CoroutineScope(Dispatchers.IO).launch {
            try {
                val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                val baseUrl = prefs.getString(KEY_API_URL, null)?.trim()?.trimEnd('/')
                val token = loadDeviceToken(context).trim()

                if (baseUrl == MOCK_BASE_URL) {
                    val isClockedIn = prefs.getBoolean(KEY_IS_CLOCKED_IN, false)
                    val syncTime = SimpleDateFormat("HH:mm", Locale.getDefault()).format(Date())
                    withContext(Dispatchers.Main) {
                        updateAllWidgets(context, isClockedIn, "Demo $syncTime")
                    }
                    return@launch
                }

                if (baseUrl.isNullOrEmpty() || token.isEmpty()) {
                    withContext(Dispatchers.Main) {
                        updateAllWidgets(context, isClockedIn = null, syncText = "Setup")
                    }
                    return@launch
                }

                val request = Request.Builder()
                    .url("$baseUrl/api/v1/status")
                    .get()
                    .apply {
                        if (token.isNotEmpty()) addHeader("Authorization", "Bearer $token")
                    }
                    .build()

                try {
                    client.newCall(request).execute().use { response ->
                        handleWidgetStateResponse(context, prefs, response, errorSyncText = "Err")
                    }
                } catch (e: Exception) {
                    Log.w(TAG, "Widget status refresh failed", e)
                    val lastKnown = if (prefs.contains(KEY_IS_CLOCKED_IN)) prefs.getBoolean(KEY_IS_CLOCKED_IN, false) else null
                    withContext(Dispatchers.Main) {
                        updateAllWidgets(context, isClockedIn = lastKnown, syncText = "Offline")
                    }
                }
            } finally {
                runCatching { pendingResult?.finish() }
            }
        }
    }
}
