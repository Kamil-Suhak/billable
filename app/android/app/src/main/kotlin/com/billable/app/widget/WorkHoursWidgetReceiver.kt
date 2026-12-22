package com.billable.app.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.util.Log
import android.view.View
import android.widget.RemoteViews
import com.billable.app.BillableStore
import com.billable.app.MainActivity
import com.billable.app.R
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.TemporalAdjusters
import java.util.Locale
import java.util.concurrent.TimeUnit

/**
 * Read-only Cobalt Forecast Home Screen Widget.
 *
 * - Fetches `GET /api/v1/forecast/widget` with `If-None-Match` ETag / `304` caching.
 * - Renders the full running week (Mon–Sun) with 7 uniform tiles using Cobalt's
 *   non-overlapping color grammar (Emerald = Remote, Amber = Office, Indigo = Planned,
 *   Silver = Completed total).
 * - Tapping the widget opens Billable; tapping sync forces a refresh.
 */
class WorkHoursWidgetReceiver : AppWidgetProvider() {

    companion object {
        const val ACTION_SYNC = "com.billable.app.ACTION_SYNC"

        private const val TAG = "ForecastWidget"
        private val WARSAW_ZONE: ZoneId = ZoneId.of("Europe/Warsaw")
        private val DAY_LABELS = arrayOf("Mo", "Tu", "We", "Th", "Fr", "Sa", "Su")

        private val DAY_TILE_IDS = intArrayOf(
            R.id.day_tile_0, R.id.day_tile_1, R.id.day_tile_2, R.id.day_tile_3,
            R.id.day_tile_4, R.id.day_tile_5, R.id.day_tile_6,
        )
        private val DAY_LABEL_IDS = intArrayOf(
            R.id.day_label_0, R.id.day_label_1, R.id.day_label_2, R.id.day_label_3,
            R.id.day_label_4, R.id.day_label_5, R.id.day_label_6,
        )
        private val DAY_HOURS_IDS = intArrayOf(
            R.id.day_hours_0, R.id.day_hours_1, R.id.day_hours_2, R.id.day_hours_3,
            R.id.day_hours_4, R.id.day_hours_5, R.id.day_hours_6,
        )
        private val DAY_BAR_IDS = intArrayOf(
            R.id.day_bar_0, R.id.day_bar_1, R.id.day_bar_2, R.id.day_bar_3,
            R.id.day_bar_4, R.id.day_bar_5, R.id.day_bar_6,
        )

        private val COLOR_TRACK = Color.parseColor("#1B202C")
        private val COLOR_SILVER = Color.parseColor("#CBD5E1")
        private val COLOR_INDIGO = Color.parseColor("#6366F1")
        private val COLOR_REMOTE = Color.parseColor("#10B981")
        private val COLOR_REMOTE_SOFT = Color.parseColor("#34D399")
        private val COLOR_OFFICE = Color.parseColor("#F59E0B")
        private val COLOR_OFFICE_SOFT = Color.parseColor("#FBBF24")
        private val COLOR_HOLIDAY = Color.parseColor("#EF4444")
        private val COLOR_TEXT_PRIMARY = Color.parseColor("#F3F6FA")
        private val COLOR_TEXT_MUTED = Color.parseColor("#6B7280")
        private val COLOR_TEXT_DIM = Color.parseColor("#4B5563")

        private val httpClient = OkHttpClient.Builder()
            .connectTimeout(5, TimeUnit.SECONDS)
            .readTimeout(6, TimeUnit.SECONDS)
            .callTimeout(9, TimeUnit.SECONDS)
            .build()

        private data class DayCell(
            val date: LocalDate,
            val minutes: Int,
            val location: String?,
            val status: String, // completed | active | planned | off | holiday
        )

        private data class ForecastData(
            val isClockedIn: Boolean,
            val recordedMinutes: Int,
            val plannedMinutes: Int,
            val goalMinutes: Int,
            val nextLabel: String,
            val nextLocation: String?,
            val weekDays: List<DayCell>,
        )

        fun refreshAllWidgets(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, WorkHoursWidgetReceiver::class.java),
            )
            if (ids.isEmpty()) return

            // Paint immediately from cache so updates feel instant.
            val cachedJson = BillableStore.loadForecastCache(context).first
            val cachedData = cachedJson?.let { runCatching { parseForecastJson(context, it, emptyMap()) }.getOrNull() }
            renderToAll(context, manager, ids, cachedData, needsSetup = BillableStore.readCredentials(context) == null)

            CoroutineScope(Dispatchers.IO).launch {
                val refreshed = fetchForecast(context)
                renderToAll(
                    context,
                    manager,
                    ids,
                    refreshed ?: cachedData,
                    needsSetup = BillableStore.readCredentials(context) == null,
                )
            }
        }

        private fun fetchForecast(context: Context): ForecastData? {
            val creds = BillableStore.readCredentials(context) ?: return null
            val (baseUrl, token) = creds
            if (baseUrl == BillableStore.MOCK_BASE_URL) {
                return buildDemoForecast(context)
            }

            val (cachedJson, cachedEtag) = BillableStore.loadForecastCache(context)
            val requestBuilder = Request.Builder()
                .url("$baseUrl/api/v1/forecast/widget")
                .addHeader("Authorization", "Bearer $token")
            if (!cachedEtag.isNullOrBlank()) {
                requestBuilder.addHeader("If-None-Match", cachedEtag)
            }

            val forecastRaw = try {
                httpClient.newCall(requestBuilder.build()).execute().use { resp ->
                    when (resp.code) {
                        304 -> cachedJson
                        200 -> {
                            val body = resp.body?.string().orEmpty()
                            if (body.isNotBlank()) {
                                BillableStore.saveForecastCache(
                                    context,
                                    body,
                                    resp.header("ETag"),
                                )
                                body
                            } else {
                                cachedJson
                            }
                        }
                        else -> cachedJson
                    }
                }
            } catch (e: Exception) {
                Log.w(TAG, "Forecast widget fetch failed", e)
                cachedJson
            } ?: return null

            val earlierDays = fetchEarlierWeekEvents(baseUrl, token)
            return runCatching { parseForecastJson(context, forecastRaw, earlierDays) }.getOrNull()
        }

        /**
         * Supplements completed shifts from Monday..yesterday of the running week
         * so the widget always displays a full uniform Mon–Sun strip.
         */
        private fun fetchEarlierWeekEvents(
            baseUrl: String,
            token: String,
        ): Map<LocalDate, Pair<Int, String>> {
            val today = LocalDate.now(WARSAW_ZONE)
            val monday = today.with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY))
            if (!monday.isBefore(today)) return emptyMap()

            val fromUtc = monday.atStartOfDay(WARSAW_ZONE).toInstant().toString()
            val toUtc = today.plusDays(1).atStartOfDay(WARSAW_ZONE).toInstant().toString()
            val request = Request.Builder()
                .url("$baseUrl/api/v1/events?from=$fromUtc&to=$toUtc")
                .addHeader("Authorization", "Bearer $token")
                .build()

            return try {
                httpClient.newCall(request).execute().use { resp ->
                    if (!resp.isSuccessful) return emptyMap()
                    val body = resp.body?.string().orEmpty()
                    val events = JSONObject(body).optJSONArray("events") ?: return emptyMap()
                    val result = mutableMapOf<LocalDate, Pair<Int, String>>()
                    var pendingInMs: Long? = null
                    var pendingDate: LocalDate? = null
                    var pendingLoc = "remote"
                    for (i in 0 until events.length()) {
                        val ev = events.optJSONObject(i) ?: continue
                        val type = ev.optString("eventType")
                        val ms = runCatching {
                            Instant.parse(ev.optString("occurredAtUtc")).toEpochMilli()
                        }.getOrNull() ?: continue
                        if (type == "clock_in") {
                            pendingInMs = ms
                            pendingDate = Instant.ofEpochMilli(ms).atZone(WARSAW_ZONE).toLocalDate()
                            pendingLoc = ev.optString("location", "remote")
                        } else if (type == "clock_out" && pendingInMs != null && pendingDate != null) {
                            val mins = ((ms - pendingInMs!!) / 60_000L).toInt().coerceAtLeast(0)
                            if (mins >= 5 && pendingDate!! < today) {
                                val prev = result[pendingDate!!]
                                val mergedLoc = if (prev?.second == "in-office" || pendingLoc == "in-office") {
                                    "in-office"
                                } else {
                                    "remote"
                                }
                                result[pendingDate!!] = (prev?.first ?: 0) + mins to mergedLoc
                            }
                            pendingInMs = null
                            pendingDate = null
                        }
                    }
                    result
                }
            } catch (_: Exception) {
                emptyMap()
            }
        }

        private fun parseForecastJson(
            context: Context,
            raw: String,
            earlierDays: Map<LocalDate, Pair<Int, String>>,
        ): ForecastData {
            val json = JSONObject(raw)
            val isClockedIn = json.optString("state") == "clocked_in" ||
                BillableStore.prefs(context).getBoolean(BillableStore.KEY_IS_CLOCKED_IN, false)
            val recordedMinutes = json.optInt("recordedMinutes", 0)
            val goalMinutes = json.optInt("goalMinutes", 4800).coerceAtLeast(60)

            val byDate = mutableMapOf<LocalDate, DayCell>()
            val upcomingArr = json.optJSONArray("upcomingWeek")
            var plannedFromWeek = 0
            if (upcomingArr != null) {
                for (i in 0 until upcomingArr.length()) {
                    val item = upcomingArr.optJSONObject(i) ?: continue
                    val d = runCatching { LocalDate.parse(item.optString("date")) }.getOrNull()
                        ?: continue
                    val mins = item.optInt("minutes", 0)
                    val status = item.optString("status", "off")
                    val loc = item.optString("location", "").takeIf { it.isNotBlank() }
                    byDate[d] = DayCell(d, mins, loc, status)
                    if (status == "planned") plannedFromWeek += mins
                }
            }

            val today = LocalDate.now(WARSAW_ZONE)
            val monday = today.with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY))
            val weekDays = (0 until 7).map { offset ->
                val date = monday.plusDays(offset.toLong())
                val fromApi = byDate[date]
                val fromHistory = earlierDays[date]
                when {
                    fromApi != null -> fromApi
                    fromHistory != null -> DayCell(
                        date = date,
                        minutes = fromHistory.first,
                        location = fromHistory.second,
                        status = "completed",
                    )
                    else -> DayCell(date, 0, null, "off")
                }
            }

            val nextObj = json.optJSONObject("nextShift")
            val nextLabel: String
            val nextLoc: String?
            if (nextObj != null) {
                val lbl = nextObj.optString("label", "")
                val mins = nextObj.optInt("minutes", 0)
                nextLabel = if (lbl.isNotBlank()) "$lbl · ${formatCompactHours(mins)}" else formatCompactHours(mins)
                nextLoc = nextObj.optString("location", "").takeIf { it.isNotBlank() }
            } else if (recordedMinutes >= goalMinutes) {
                nextLabel = "Goal met"
                nextLoc = null
            } else {
                nextLabel = "No shift planned"
                nextLoc = null
            }

            return ForecastData(
                isClockedIn = isClockedIn,
                recordedMinutes = recordedMinutes,
                plannedMinutes = plannedFromWeek,
                goalMinutes = goalMinutes,
                nextLabel = nextLabel,
                nextLocation = nextLoc,
                weekDays = weekDays,
            )
        }

        private fun buildDemoForecast(context: Context): ForecastData {
            val isClockedIn = BillableStore.prefs(context).getBoolean(BillableStore.KEY_IS_CLOCKED_IN, false)
            val today = LocalDate.now(WARSAW_ZONE)
            val monday = today.with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY))
            val mins = intArrayOf(360, 450, 450, 420, 420, 0, 0)
            val locs = arrayOf("remote", "in-office", "in-office", "remote", "remote", null, null)
            val week = (0 until 7).map { i ->
                val d = monday.plusDays(i.toLong())
                val status = when {
                    mins[i] == 0 -> "off"
                    d < today -> "completed"
                    d == today && isClockedIn -> "active"
                    else -> "planned"
                }
                DayCell(d, mins[i], locs[i], status)
            }
            return ForecastData(
                isClockedIn = isClockedIn,
                recordedMinutes = 3840,
                plannedMinutes = 1290,
                goalMinutes = 7200,
                nextLabel = "${today.plusDays(1).format(DateTimeFormatter.ofPattern("EEE, MMM d", Locale.US))} · 7h 30m",
                nextLocation = "in-office",
                weekDays = week,
            )
        }

        private fun renderToAll(
            context: Context,
            manager: AppWidgetManager,
            ids: IntArray,
            data: ForecastData?,
            needsSetup: Boolean,
        ) {
            for (id in ids) {
                val views = buildViews(context, data, needsSetup)
                manager.updateAppWidget(id, views)
            }
        }

        private fun buildViews(
            context: Context,
            data: ForecastData?,
            needsSetup: Boolean,
        ): RemoteViews {
            val views = RemoteViews(context.packageName, R.layout.work_hours_widget)

            val openIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val openPending = PendingIntent.getActivity(
                context,
                10,
                openIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            views.setOnClickPendingIntent(R.id.widget_root, openPending)

            val syncIntent = Intent(context, WorkHoursWidgetReceiver::class.java).apply {
                action = ACTION_SYNC
            }
            val syncPending = PendingIntent.getBroadcast(
                context,
                11,
                syncIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            views.setOnClickPendingIntent(R.id.widget_sync_button, syncPending)

            if (needsSetup || data == null) {
                views.setTextViewText(R.id.widget_eyebrow, "BILLABLE")
                views.setTextViewText(
                    R.id.widget_next_shift,
                    if (needsSetup) "Tap to configure" else "Syncing forecast…",
                )
                views.setViewVisibility(R.id.widget_location_pill, View.GONE)
                views.setViewVisibility(R.id.widget_live_badge, View.GONE)
                views.setTextViewText(R.id.widget_progress_summary, "–")
                views.setImageViewBitmap(R.id.widget_progress_bar, renderProgressBar(0f, 0f))
                for (i in 0 until 7) {
                    views.setTextViewText(DAY_LABEL_IDS[i], DAY_LABELS[i])
                    views.setTextViewText(DAY_HOURS_IDS[i], "–")
                    views.setInt(DAY_TILE_IDS[i], "setBackgroundResource", R.drawable.widget_day_tile)
                    views.setImageViewBitmap(DAY_BAR_IDS[i], renderDayBar(0f, COLOR_TRACK))
                }
                return views
            }

            val today = LocalDate.now(WARSAW_ZONE)
            views.setTextViewText(R.id.widget_eyebrow, "NEXT SHIFT")
            views.setTextViewText(R.id.widget_next_shift, data.nextLabel)

            if (data.nextLocation != null) {
                val isOffice = data.nextLocation == "in-office"
                views.setViewVisibility(R.id.widget_location_pill, View.VISIBLE)
                views.setTextViewText(R.id.widget_location_pill, if (isOffice) "Office" else "Remote")
                views.setTextColor(
                    R.id.widget_location_pill,
                    if (isOffice) COLOR_OFFICE_SOFT else COLOR_REMOTE_SOFT,
                )
                views.setInt(
                    R.id.widget_location_pill,
                    "setBackgroundResource",
                    if (isOffice) R.drawable.widget_pill_office else R.drawable.widget_pill_remote,
                )
            } else {
                views.setViewVisibility(R.id.widget_location_pill, View.GONE)
            }

            val maxDayMinutes = (data.weekDays.maxOfOrNull { it.minutes } ?: 480).coerceAtLeast(480)
            for (i in 0 until 7) {
                val cell = data.weekDays.getOrNull(i)
                val isToday = cell?.date == today
                views.setInt(
                    DAY_TILE_IDS[i],
                    "setBackgroundResource",
                    if (isToday) R.drawable.widget_day_tile_today else R.drawable.widget_day_tile,
                )
                views.setTextViewText(DAY_LABEL_IDS[i], DAY_LABELS[i])
                views.setTextColor(
                    DAY_LABEL_IDS[i],
                    if (isToday) COLOR_TEXT_PRIMARY else COLOR_TEXT_MUTED,
                )

                if (cell == null || cell.status == "off" || (cell.minutes == 0 && cell.status != "holiday")) {
                    views.setTextViewText(DAY_HOURS_IDS[i], "Off")
                    views.setTextColor(DAY_HOURS_IDS[i], COLOR_TEXT_DIM)
                    views.setImageViewBitmap(DAY_BAR_IDS[i], renderDayBar(0f, COLOR_TRACK))
                } else if (cell.status == "holiday") {
                    views.setTextViewText(DAY_HOURS_IDS[i], "Hol")
                    views.setTextColor(DAY_HOURS_IDS[i], COLOR_HOLIDAY)
                    views.setImageViewBitmap(DAY_BAR_IDS[i], renderDayBar(1f, Color.argb(90, 239, 68, 68)))
                } else {
                    val isOffice = cell.location == "in-office"
                    val isCompleted = cell.status == "completed"
                    val barColor = when {
                        isOffice && isCompleted -> COLOR_OFFICE
                        isOffice -> Color.argb(175, 245, 158, 11)
                        isCompleted -> COLOR_REMOTE
                        else -> Color.argb(175, 16, 185, 129)
                    }
                    val fraction = (cell.minutes.toFloat() / maxDayMinutes.toFloat()).coerceIn(0.18f, 1f)
                    views.setTextViewText(DAY_HOURS_IDS[i], formatTileHours(cell.minutes))
                    views.setTextColor(
                        DAY_HOURS_IDS[i],
                        if (isOffice) COLOR_OFFICE_SOFT else COLOR_REMOTE_SOFT,
                    )
                    views.setImageViewBitmap(DAY_BAR_IDS[i], renderDayBar(fraction, barColor))
                }
            }

            val recFrac = (data.recordedMinutes.toFloat() / data.goalMinutes.toFloat()).coerceIn(0f, 1f)
            val planFrac = (data.plannedMinutes.toFloat() / data.goalMinutes.toFloat()).coerceIn(0f, 1f - recFrac)
            val summary = if (data.plannedMinutes > 0) {
                "${formatCompactHours(data.recordedMinutes)} + ${formatCompactHours(data.plannedMinutes)} / ${formatCompactHours(data.goalMinutes)}"
            } else {
                "${formatCompactHours(data.recordedMinutes)} / ${formatCompactHours(data.goalMinutes)}"
            }
            views.setTextViewText(R.id.widget_progress_summary, summary)
            views.setViewVisibility(R.id.widget_live_badge, if (data.isClockedIn) View.VISIBLE else View.GONE)
            views.setImageViewBitmap(R.id.widget_progress_bar, renderProgressBar(recFrac, planFrac))

            return views
        }

        private fun renderDayBar(fillFraction: Float, fillColor: Int): Bitmap {
            val w = 72
            val h = 10
            val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bmp)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG)
            paint.color = COLOR_TRACK
            canvas.drawRoundRect(RectF(0f, 0f, w.toFloat(), h.toFloat()), 5f, 5f, paint)
            if (fillFraction > 0f) {
                paint.color = fillColor
                val fw = (w * fillFraction).coerceAtLeast(10f)
                canvas.drawRoundRect(RectF(0f, 0f, fw, h.toFloat()), 5f, 5f, paint)
            }
            return bmp
        }

        private fun renderProgressBar(completedFraction: Float, plannedFraction: Float): Bitmap {
            val w = 480
            val h = 16
            val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bmp)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG)
            val radius = h / 2f
            paint.color = COLOR_TRACK
            canvas.drawRoundRect(RectF(0f, 0f, w.toFloat(), h.toFloat()), radius, radius, paint)

            val doneEnd = (w * completedFraction).coerceIn(0f, w.toFloat())
            val planEnd = (doneEnd + w * plannedFraction).coerceIn(doneEnd, w.toFloat())
            if (planEnd > doneEnd) {
                paint.color = Color.argb(140, 99, 102, 241) // Indigo planned
                canvas.drawRoundRect(RectF((doneEnd - radius).coerceAtLeast(0f), 0f, planEnd, h.toFloat()), radius, radius, paint)
            }
            if (doneEnd > 0f) {
                paint.color = COLOR_SILVER // Silver completed total
                canvas.drawRoundRect(RectF(0f, 0f, doneEnd.coerceAtLeast(radius * 2), h.toFloat()), radius, radius, paint)
            }
            return bmp
        }

        private fun formatTileHours(minutes: Int): String {
            val h = minutes / 60
            val m = minutes % 60
            return if (m == 0) "${h}h" else String.format(Locale.US, "%.1fh", minutes / 60.0)
        }

        private fun formatCompactHours(minutes: Int): String {
            val h = minutes / 60
            val m = minutes % 60
            return if (m == 0) "${h}h" else "${h}h ${m}m"
        }
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        refreshAllWidgets(context)
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == ACTION_SYNC) {
            BillableStore.triggerHaptic(context)
            refreshAllWidgets(context)
        }
    }
}
