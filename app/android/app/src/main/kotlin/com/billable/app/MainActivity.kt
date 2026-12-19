package com.billable.app

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.os.Build
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import androidx.annotation.NonNull
import androidx.core.content.FileProvider
import com.billable.app.ui.overlay.FloatingCardActivity
import com.billable.app.ui.overlay.FloatingCardSnapshot
import com.billable.app.widget.WorkHoursWidgetReceiver
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

import android.Manifest
import android.app.AlarmManager
import android.app.PendingIntent
import android.content.pm.PackageManager
import android.os.Bundle
import androidx.core.content.ContextCompat

class MainActivity: FlutterActivity() {
    companion object {
        private const val EXTRA_LIVE_UPDATE_ROUTE = "com.ttechapp.live_updates.ROUTE"
        private const val EXTRA_LIVE_UPDATE_ACTION_ID = "com.ttechapp.live_updates.ACTION_ID"
        private const val ROUTE_FLOATING_CARD = "/floating-card"
        private const val ACTION_DETAILS = "details"
    }

    private val CHANNEL = "com.billable.app/widget_sync"
    private val NOTIFICATION_CHANNEL = "com.billable.app/notifications"

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (interceptFloatingCardIntent(intent, coldStart = true)) {
            return
        }
    }

    override fun onNewIntent(intent: Intent) {
        if (interceptFloatingCardIntent(intent, coldStart = false)) {
            return
        }
        super.onNewIntent(intent)
    }

    /**
     * When the user taps the Live Update notification body or its "Details" action,
     * `live_updates` routes through MainActivity's launcher PendingIntent. Immediately
     * hand off to the translucent FloatingCardActivity and step out of the foreground
     * so the card floats over whatever app or screen was previously visible.
     */
    private fun interceptFloatingCardIntent(intent: Intent?, coldStart: Boolean): Boolean {
        if (intent == null) return false
        val route = intent.getStringExtra(EXTRA_LIVE_UPDATE_ROUTE)
        val actionId = intent.getStringExtra(EXTRA_LIVE_UPDATE_ACTION_ID)
        if (route == ROUTE_FLOATING_CARD || actionId == ACTION_DETAILS) {
            intent.removeExtra(EXTRA_LIVE_UPDATE_ROUTE)
            intent.removeExtra(EXTRA_LIVE_UPDATE_ACTION_ID)
            intent.data = null
            startActivity(FloatingCardActivity.createLaunchIntent(this))
            if (coldStart) {
                finish()
            } else {
                moveTaskToBack(true)
            }
            return true
        }
        return false
    }

    override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "vibrate" -> {
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            val manager = applicationContext.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
                            val vibrator = manager?.defaultVibrator ?: applicationContext.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
                            val attrs = VibrationAttributes.Builder()
                                .setUsage(VibrationAttributes.USAGE_NOTIFICATION)
                                .build()
                            val effect = VibrationEffect.createOneShot(80L, 200)
                            vibrator?.vibrate(effect, attrs)
                        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            val vibrator = applicationContext.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
                            val audioAttrs = AudioAttributes.Builder()
                                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                                .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                                .build()
                            val effect = VibrationEffect.createOneShot(80L, 200)
                            vibrator?.vibrate(effect, audioAttrs)
                        } else {
                            @Suppress("DEPRECATION")
                            val vibrator = applicationContext.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
                            @Suppress("DEPRECATION")
                            vibrator?.vibrate(80L)
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "syncWidgetCredentials" -> {
                    val baseUrl = call.argument<String>("baseUrl") ?: ""
                    val deviceToken = call.argument<String>("deviceToken") ?: ""
                    val vibrationsEnabled = call.argument<Boolean>("vibrationsEnabled") ?: true

                    val prefs = applicationContext.getSharedPreferences(
                        WorkHoursWidgetReceiver.PREFS_NAME,
                        Context.MODE_PRIVATE
                    )
                    prefs.edit()
                        .putString(WorkHoursWidgetReceiver.KEY_API_URL, baseUrl)
                        .putBoolean(WorkHoursWidgetReceiver.KEY_HAPTICS, vibrationsEnabled)
                        .apply()
                    WorkHoursWidgetReceiver.saveDeviceToken(applicationContext, deviceToken)

                    val isClockedIn = if (prefs.contains(WorkHoursWidgetReceiver.KEY_IS_CLOCKED_IN)) prefs.getBoolean(WorkHoursWidgetReceiver.KEY_IS_CLOCKED_IN, false) else null
                    WorkHoursWidgetReceiver.updateAllWidgets(applicationContext, isClockedIn, "")

                    result.success(true)
                }
                "getWidgetCredentials" -> {
                    val prefs = applicationContext.getSharedPreferences(
                        WorkHoursWidgetReceiver.PREFS_NAME,
                        Context.MODE_PRIVATE
                    )
                    val baseUrl = prefs.getString(WorkHoursWidgetReceiver.KEY_API_URL, "") ?: ""
                    val token = WorkHoursWidgetReceiver.loadDeviceToken(applicationContext)
                    val vibrationsEnabled = prefs.getBoolean(WorkHoursWidgetReceiver.KEY_HAPTICS, true)
                    result.success(mapOf("baseUrl" to baseUrl, "deviceToken" to token, "vibrationsEnabled" to vibrationsEnabled))
                }
                "syncWidgetStatus" -> {
                    val isClockedIn = call.argument<Boolean>("isClockedIn") ?: false
                    val syncTime = call.argument<String?>("syncTime")
                    WorkHoursWidgetReceiver.syncStatus(applicationContext, isClockedIn, syncTime)
                    result.success(true)
                }
                "openFloatingCard" -> {
                    try {
                        val isClockedInArg = call.argument<Boolean>("isClockedIn")
                        val snapshot = if (isClockedInArg != null) {
                            FloatingCardSnapshot(
                                isClockedIn = isClockedInArg,
                                activeSinceMs = call.argument<Number>("activeSinceMs")?.toLong(),
                                targetEndMs = call.argument<Number>("targetEndMs")?.toLong(),
                                location = call.argument<String>("location"),
                                todaySeconds = call.argument<Number>("todaySeconds")?.toInt() ?: 0,
                            )
                        } else {
                            null
                        }
                        val launchIntent = FloatingCardActivity.createLaunchIntent(this, snapshot)
                        startActivity(launchIntent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("OPEN_OVERLAY_FAILED", e.localizedMessage, null)
                    }
                }
                "saveAndOpenReport" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    val rawFilename = call.argument<String>("filename") ?: "work-hours-report.xlsx"
                    if (bytes == null) {
                        result.error("INVALID_ARGS", "Missing file bytes", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val file = resolveSafeReportFile(rawFilename)
                        if (file == null) {
                            result.error("INVALID_ARGS", "Invalid report filename", null)
                            return@setMethodCallHandler
                        }
                        file.writeBytes(bytes)

                        val uri = FileProvider.getUriForFile(
                            applicationContext,
                            "${applicationContext.packageName}.fileprovider",
                            file
                        )

                        val mimeType = if (file.name.endsWith(".docx", ignoreCase = true)) {
                            "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
                        } else {
                            "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
                        }

                        val intent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, mimeType)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }

                        applicationContext.startActivity(intent)
                        result.success(file.absolutePath)
                    } catch (e: Exception) {
                        result.error("OPEN_FAILED", e.localizedMessage, null)
                    }
                }
                "openReportFile" -> {
                    val filePath = call.argument<String>("filePath")
                    if (filePath.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "Missing file path", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val reportsDir = getReportsCacheDir()
                        val canonicalDir = reportsDir.canonicalPath
                        val file = File(filePath)
                        val canonicalFile = file.canonicalPath
                        if (!canonicalFile.startsWith(canonicalDir + File.separator)) {
                            result.error("INVALID_ARGS", "Report path outside reports directory", null)
                            return@setMethodCallHandler
                        }
                        if (!file.exists() || !file.isFile) {
                            result.error("NOT_FOUND", "File does not exist", null)
                            return@setMethodCallHandler
                        }
                        val uri = FileProvider.getUriForFile(
                            applicationContext,
                            "${applicationContext.packageName}.fileprovider",
                            file
                        )
                        val mimeType = if (file.name.endsWith(".docx", ignoreCase = true)) {
                            "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
                        } else {
                            "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
                        }
                        val intent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, mimeType)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        applicationContext.startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("OPEN_FAILED", e.localizedMessage, null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        createNotificationChannel()

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, NOTIFICATION_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "initialize" -> {
                    createNotificationChannel()
                    result.success(true)
                }
                "requestPermissions" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        val granted = ContextCompat.checkSelfPermission(
                            this,
                            Manifest.permission.POST_NOTIFICATIONS
                        ) == PackageManager.PERMISSION_GRANTED
                        if (!granted) {
                            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 101)
                        }
                        result.success(true)
                    } else {
                        result.success(true)
                    }
                }
                "scheduleReminder" -> {
                    try {
                        val triggerAtMillis = call.argument<Long>("triggerAtMillis")
                            ?: (call.argument<Number>("triggerAtMillis")?.toLong() ?: 0L)
                        val title = call.argument<String>("title") ?: "Shift Ending Soon"
                        val body = call.argument<String>("body") ?: "Your planned shift ends soon. Remember to clock out!"
                        scheduleAlarm(
                            action = ShiftReminderReceiver.ACTION_REMINDER,
                            notificationId = ShiftReminderReceiver.NOTIFICATION_ID,
                            triggerAtMillis = triggerAtMillis,
                            title = title,
                            body = body,
                            targetUtcIso = null,
                        )
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SCHEDULE_FAILED", e.localizedMessage, null)
                    }
                }
                "cancelReminder" -> {
                    try {
                        cancelAlarm(
                            action = ShiftReminderReceiver.ACTION_REMINDER,
                            notificationId = ShiftReminderReceiver.NOTIFICATION_ID,
                        )
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("CANCEL_FAILED", e.localizedMessage, null)
                    }
                }
                "scheduleTargetNotification" -> {
                    try {
                        val triggerAtMillis = call.argument<Long>("triggerAtMillis")
                            ?: (call.argument<Number>("triggerAtMillis")?.toLong() ?: 0L)
                        val targetUtcIso = call.argument<String>("targetUtcIso")
                        val title = call.argument<String>("title") ?: "Clock-Out Target Reached"
                        val body = call.argument<String>("body") ?: "Your planned clock-out target has been reached."
                        scheduleAlarm(
                            action = ShiftReminderReceiver.ACTION_TARGET_REACHED,
                            notificationId = ShiftReminderReceiver.TARGET_NOTIFICATION_ID,
                            triggerAtMillis = triggerAtMillis,
                            title = title,
                            body = body,
                            targetUtcIso = targetUtcIso,
                        )
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SCHEDULE_TARGET_FAILED", e.localizedMessage, null)
                    }
                }
                "cancelTargetNotification" -> {
                    try {
                        cancelAlarm(
                            action = ShiftReminderReceiver.ACTION_TARGET_REACHED,
                            notificationId = ShiftReminderReceiver.TARGET_NOTIFICATION_ID,
                        )
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("CANCEL_TARGET_FAILED", e.localizedMessage, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun scheduleAlarm(
        action: String,
        notificationId: Int,
        triggerAtMillis: Long,
        title: String,
        body: String,
        targetUtcIso: String?,
    ) {
        val alarmManager = getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        if (triggerAtMillis <= System.currentTimeMillis()) return

        val intent = Intent(this, ShiftReminderReceiver::class.java).apply {
            this.action = action
            putExtra("title", title)
            putExtra("body", body)
            if (targetUtcIso != null) {
                putExtra("targetUtcIso", targetUtcIso)
            }
        }
        val pendingIntent = PendingIntent.getBroadcast(
            this,
            notificationId,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                if (alarmManager.canScheduleExactAlarms()) {
                    alarmManager.setExactAndAllowWhileIdle(
                        AlarmManager.RTC_WAKEUP,
                        triggerAtMillis,
                        pendingIntent
                    )
                } else {
                    alarmManager.setAndAllowWhileIdle(
                        AlarmManager.RTC_WAKEUP,
                        triggerAtMillis,
                        pendingIntent
                    )
                }
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                alarmManager.setExactAndAllowWhileIdle(
                    AlarmManager.RTC_WAKEUP,
                    triggerAtMillis,
                    pendingIntent
                )
            } else {
                alarmManager.setExact(
                    AlarmManager.RTC_WAKEUP,
                    triggerAtMillis,
                    pendingIntent
                )
            }
        } catch (_: SecurityException) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                alarmManager.setAndAllowWhileIdle(
                    AlarmManager.RTC_WAKEUP,
                    triggerAtMillis,
                    pendingIntent
                )
            }
        }
    }

    private fun cancelAlarm(action: String, notificationId: Int) {
        val alarmManager = getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val intent = Intent(this, ShiftReminderReceiver::class.java).apply {
            this.action = action
        }
        val pendingIntent = PendingIntent.getBroadcast(
            this,
            notificationId,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        alarmManager.cancel(pendingIntent)
    }

    private fun getReportsCacheDir(): File {
        val dir = File(applicationContext.cacheDir, "reports")
        if (!dir.exists()) dir.mkdirs()
        return dir
    }

    private fun resolveSafeReportFile(rawFilename: String): File? {
        val segment = rawFilename.trim().substringAfterLast('/').substringAfterLast('\\')
        if (segment.isEmpty() || segment == "." || segment == ".." || segment.contains("..")) {
            return null
        }
        val safeName = segment.replace(Regex("[^A-Za-z0-9._-]"), "_")
        if (safeName.isEmpty() || safeName.startsWith('.')) {
            return null
        }
        val dir = getReportsCacheDir()
        val canonicalDir = dir.canonicalPath
        val candidate = File(dir, safeName)
        if (!candidate.canonicalPath.startsWith(canonicalDir + File.separator)) {
            return null
        }
        return candidate
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as? android.app.NotificationManager
                ?: return
            val channel = android.app.NotificationChannel(
                ShiftReminderReceiver.CHANNEL_ID,
                "Shift Reminders",
                android.app.NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Reminders to clock out before planned shift end"
                enableVibration(true)
            }
            notificationManager.createNotificationChannel(channel)
        }
    }
}
