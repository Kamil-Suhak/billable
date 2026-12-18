package com.billable.app

import android.app.NotificationManager
import android.content.Context
import android.util.Log
import com.t_tech_app.live_updates.LiveUpdatesBridge
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Shared native synchronizer for Android Live Updates (`live_updates` plugin).
 *
 * Keeps the OS Live Update notification in lockstep with mutations triggered
 * outside the Flutter UI (such as [com.billable.app.ui.overlay.FloatingCardActivity]
 * and [com.billable.app.widget.WorkHoursWidgetReceiver]).
 */
object BillableLiveUpdateSync {
    private const val TAG = "BillableLiveUpdateSync"

    const val KEY_ACTIVE_SHIFT = "active_shift"
    private const val CHANNEL_ID = "billable_live_shift"
    private const val CHANNEL_NAME = "Active Shift"
    private const val ACTION_ADD_30M = "add_30m"
    private const val ACTION_DETAILS = "details"
    private const val ACTION_CLOCK_OUT = "clock_out"
    private const val ROUTE_FLOATING_CARD = "/floating-card"
    private const val SMALL_ICON_NAME = "ic_stat_billable"
    private const val COLOR_EMERALD_ARGB = 0xFF10B981L
    private const val FALLBACK_TAG_PREFIX = "live_updates/"
    private const val FALLBACK_NOTIFICATION_ID = 0x4C55

    /**
     * Ensures [LiveUpdatesBridge] holds an application context even when invoked
     * from a cold native component (widget broadcast or Compose overlay) before
     * any FlutterEngine has attached.
     */
    private fun ensureBridgeAttached(context: Context) {
        if (LiveUpdatesBridge.imageDirectory() != null) return
        runCatching {
            val attachMethod = LiveUpdatesBridge::class.java.getDeclaredMethod(
                "engineAttached",
                Context::class.java,
            )
            attachMethod.isAccessible = true
            attachMethod.invoke(null, context.applicationContext)
        }.onFailure { err ->
            Log.w(TAG, "Failed to attach LiveUpdatesBridge context", err)
        }
    }

    /**
     * Builds the exact JSON payload schema expected by [LiveUpdatesBridge],
     * matching Dart's `buildBillableLiveUpdateContent`.
     */
    fun buildContentJson(
        activeSinceMs: Long?,
        targetEndMs: Long?,
        location: String?,
        targetProgress: Double? = null,
        nowMs: Long = System.currentTimeMillis(),
    ): String {
        val modeLabel = when (location) {
            "in-office" -> "In-Office"
            else -> "Remote"
        }
        val effectiveActiveSinceMs = activeSinceMs ?: nowMs
        val hasTarget = targetEndMs != null
        val isCountdown = hasTarget && targetEndMs > nowMs
        val isOvertime = hasTarget && targetEndMs <= nowMs

        val endsLabel = if (hasTarget) {
            SimpleDateFormat("HH:mm", Locale.getDefault()).format(Date(targetEndMs))
        } else {
            "Open"
        }

        val progress: Double? = if (hasTarget) {
            if (targetProgress != null && targetProgress.isFinite()) {
                targetProgress.coerceIn(0.0, 1.0)
            } else {
                val totalMs = targetEndMs - effectiveActiveSinceMs
                if (totalMs > 0L) {
                    ((nowMs - effectiveActiveSinceMs).toDouble() / totalMs.toDouble())
                        .coerceIn(0.0, 1.0)
                } else {
                    1.0
                }
            }
        } else {
            null
        }

        val title = if (isOvertime) "Target Reached" else "Active Shift"
        val body = when {
            !hasTarget -> "Open shift · $modeLabel"
            isOvertime -> "Target $endsLabel reached · $modeLabel"
            else -> "Ends $endsLabel · $modeLabel"
        }

        val primaryMetric = JSONObject().apply {
            if (isCountdown) {
                put("label", "Left")
                put("type", "timer")
                put("value", targetEndMs)
                put("semanticStyle", "safe")
            } else {
                put("label", "Elapsed")
                put("type", "stopwatch")
                put("value", effectiveActiveSinceMs)
                put("semanticStyle", if (isOvertime) "caution" else "info")
            }
        }

        val metrics = JSONArray().apply {
            put(primaryMetric)
            put(
                JSONObject().apply {
                    put("label", "Ends")
                    put("type", "text")
                    put("value", endsLabel)
                },
            )
            put(
                JSONObject().apply {
                    put("label", "Mode")
                    put("type", "text")
                    put("value", modeLabel)
                },
            )
        }

        val actions = JSONArray().apply {
            put(
                JSONObject().apply {
                    put("id", ACTION_ADD_30M)
                    put("title", "+30m")
                },
            )
            put(
                JSONObject().apply {
                    put("id", ACTION_DETAILS)
                    put("title", "Details")
                    put("opensApp", true)
                },
            )
            put(
                JSONObject().apply {
                    put("id", ACTION_CLOCK_OUT)
                    put("title", "Clock out")
                    put("requiresUnlock", true)
                },
            )
        }

        val publicContent = JSONObject().apply {
            put("title", "Billable")
            put("body", "Active shift")
            put("keepProgress", true)
            put("keepTimer", true)
        }

        val smallIcon = JSONObject().apply {
            put("native", SMALL_ICON_NAME)
        }

        val payload = JSONObject().apply {
            put("title", title)
            put("body", body)
            put("caption", modeLabel)
            if (progress != null) {
                put("progress", progress)
            }
            put("route", ROUTE_FLOATING_CARD)
            if (isCountdown) {
                put("timerEnd", targetEndMs / 1000.0)
            } else {
                put("timerStart", effectiveActiveSinceMs / 1000.0)
            }
            put("metrics", metrics)
            put("criticalMetric", 0)
            put("actions", actions)
            put("publicContent", publicContent)
            put("channelId", CHANNEL_ID)
            put("channelName", CHANNEL_NAME)
            put("androidSmallIcon", smallIcon)
            put("colorArgb", COLOR_EMERALD_ARGB)
            put("showChronometer", false)
            put("maxDurationMillis", 0)
            put("removeAtCountdownEnd", false)
        }

        return payload.toString()
    }

    fun startOrUpdate(
        context: Context,
        activeSinceMs: Long?,
        targetEndMs: Long?,
        location: String?,
        targetProgress: Double? = null,
        nowMs: Long = System.currentTimeMillis(),
    ) {
        val appContext = context.applicationContext
        ensureBridgeAttached(appContext)
        if (!LiveUpdatesBridge.isSupported()) return

        val json = buildContentJson(
            activeSinceMs = activeSinceMs,
            targetEndMs = targetEndMs,
            location = location,
            targetProgress = targetProgress,
            nowMs = nowMs,
        )
        runCatching {
            LiveUpdatesBridge.startOrUpdate(KEY_ACTIVE_SHIFT, json)
        }.onFailure { err ->
            Log.w(TAG, "LiveUpdatesBridge.startOrUpdate failed", err)
        }
    }

    fun end(context: Context) {
        val appContext = context.applicationContext
        ensureBridgeAttached(appContext)
        val result = runCatching {
            LiveUpdatesBridge.end(KEY_ACTIVE_SHIFT, null, 0.0)
        }
        if (result.isFailure) {
            Log.w(
                TAG,
                "LiveUpdatesBridge.end failed; falling back to NotificationManager.cancel",
                result.exceptionOrNull(),
            )
            val nm = appContext.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            nm?.cancel("$FALLBACK_TAG_PREFIX$KEY_ACTIVE_SHIFT", FALLBACK_NOTIFICATION_ID)
        }
    }

    fun sync(
        context: Context,
        isClockedIn: Boolean,
        activeSinceMs: Long?,
        targetEndMs: Long?,
        location: String?,
        targetProgress: Double? = null,
    ) {
        if (isClockedIn) {
            startOrUpdate(
                context = context,
                activeSinceMs = activeSinceMs,
                targetEndMs = targetEndMs,
                location = location,
                targetProgress = targetProgress,
            )
        } else {
            end(context)
        }
    }
}
