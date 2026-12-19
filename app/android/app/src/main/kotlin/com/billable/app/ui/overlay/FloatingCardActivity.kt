package com.billable.app.ui.overlay

import android.app.Activity
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.billable.app.BillableLiveUpdateSync
import com.billable.app.MainActivity
import com.billable.app.widget.WorkHoursWidgetReceiver
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.time.Instant
import java.util.Date
import java.util.Locale
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlin.math.max

data class FloatingCardSnapshot(
    val isClockedIn: Boolean,
    val activeSinceMs: Long? = null,
    val targetEndMs: Long? = null,
    val location: String? = null,
    val todaySeconds: Int = 0,
)

private enum class MutatingAction {
    Target,
    ClockAction,
}

private sealed interface OverlayUiState {
    data class Ready(
        val snapshot: FloatingCardSnapshot,
        val isSyncing: Boolean = false,
        val mutatingAction: MutatingAction? = null,
        val errorMessage: String? = null,
    ) : OverlayUiState

    data object NeedsSetup : OverlayUiState
}

class FloatingCardActivity : ComponentActivity() {

    companion object {
        const val EXTRA_IS_CLOCKED_IN = "com.billable.app.EXTRA_IS_CLOCKED_IN"
        const val EXTRA_ACTIVE_SINCE_MS = "com.billable.app.EXTRA_ACTIVE_SINCE_MS"
        const val EXTRA_TARGET_END_MS = "com.billable.app.EXTRA_TARGET_END_MS"
        const val EXTRA_LOCATION = "com.billable.app.EXTRA_LOCATION"
        const val EXTRA_TODAY_SECONDS = "com.billable.app.EXTRA_TODAY_SECONDS"

        private const val MOCK_KEY_ACTIVE_SINCE_MS = "demo_active_since_ms"
        private const val MOCK_KEY_TARGET_END_MS = "demo_target_end_ms"
        private const val MOCK_KEY_LOCATION = "demo_location"

        private val JSON_MEDIA_TYPE = "application/json; charset=utf-8".toMediaType()
        private val httpClient = OkHttpClient.Builder()
            .connectTimeout(5, TimeUnit.SECONDS)
            .readTimeout(6, TimeUnit.SECONDS)
            .writeTimeout(6, TimeUnit.SECONDS)
            .callTimeout(9, TimeUnit.SECONDS)
            .build()

        fun createLaunchIntent(
            context: Context,
            snapshot: FloatingCardSnapshot? = null,
        ): Intent {
            return Intent(context, FloatingCardActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION)
                if (snapshot != null) {
                    putExtra(EXTRA_IS_CLOCKED_IN, snapshot.isClockedIn)
                    snapshot.activeSinceMs?.let { putExtra(EXTRA_ACTIVE_SINCE_MS, it) }
                    snapshot.targetEndMs?.let { putExtra(EXTRA_TARGET_END_MS, it) }
                    snapshot.location?.let { putExtra(EXTRA_LOCATION, it) }
                    putExtra(EXTRA_TODAY_SECONDS, snapshot.todaySeconds)
                }
            }
        }

        fun createPendingIntent(
            context: Context,
            requestCode: Int = 201,
            snapshot: FloatingCardSnapshot? = null,
        ): PendingIntent {
            val intent = createLaunchIntent(context, snapshot)
            return PendingIntent.getActivity(
                context,
                requestCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
    }

    private var initialSnapshotState by mutableStateOf<FloatingCardSnapshot?>(null)
    private var launchNonce by mutableIntStateOf(0)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        disableWindowTransitions()
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),
        )

        initialSnapshotState = parseSnapshotFromIntent(intent)

        setContent {
            MaterialTheme(
                colorScheme = darkColorScheme(
                    primary = Emerald500,
                    background = Color.Transparent,
                    surface = Slate900,
                    onSurface = Slate50,
                ),
            ) {
                FloatingCardOverlayRoot(
                    launchNonce = launchNonce,
                    initialSnapshot = initialSnapshotState,
                    onLoadStatus = ::fetchAuthoritativeStatus,
                    onClockIn = ::performClockIn,
                    onClockOut = ::performClockOut,
                    onAdjustTargetDelta = ::performTargetDelta,
                    onSetTargetMinutes = ::performSetTargetMinutes,
                    onClearTarget = ::performClearTarget,
                    onOpenMainApp = ::openMainApp,
                    onDismissComplete = ::finishWithoutTransition,
                )
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        parseSnapshotFromIntent(intent)?.let { parsed ->
            initialSnapshotState = parsed
        }
        launchNonce++
    }

    private fun disableWindowTransitions() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            overrideActivityTransition(Activity.OVERRIDE_TRANSITION_OPEN, 0, 0)
            overrideActivityTransition(Activity.OVERRIDE_TRANSITION_CLOSE, 0, 0)
        } else {
            @Suppress("DEPRECATION")
            overridePendingTransition(0, 0)
        }
    }

    private fun finishWithoutTransition() {
        finish()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            @Suppress("DEPRECATION")
            overridePendingTransition(0, 0)
        }
    }

    private fun openMainApp() {
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        startActivity(intent)
        finishWithoutTransition()
    }

    private fun parseSnapshotFromIntent(intent: Intent?): FloatingCardSnapshot? {
        if (intent == null || !intent.hasExtra(EXTRA_IS_CLOCKED_IN)) {
            val prefs = getSharedPreferences(WorkHoursWidgetReceiver.PREFS_NAME, Context.MODE_PRIVATE)
            return if (prefs.contains(WorkHoursWidgetReceiver.KEY_IS_CLOCKED_IN)) {
                FloatingCardSnapshot(
                    isClockedIn = prefs.getBoolean(WorkHoursWidgetReceiver.KEY_IS_CLOCKED_IN, false),
                )
            } else {
                null
            }
        }
        val activeSince = intent.getLongExtra(EXTRA_ACTIVE_SINCE_MS, -1L).takeIf { it > 0L }
        val targetEnd = intent.getLongExtra(EXTRA_TARGET_END_MS, -1L).takeIf { it > 0L }
        val location = intent.getStringExtra(EXTRA_LOCATION)?.takeIf { it.isNotBlank() }
        val todaySeconds = intent.getIntExtra(EXTRA_TODAY_SECONDS, 0).coerceAtLeast(0)
        return FloatingCardSnapshot(
            isClockedIn = intent.getBooleanExtra(EXTRA_IS_CLOCKED_IN, false),
            activeSinceMs = activeSince,
            targetEndMs = targetEnd,
            location = location,
            todaySeconds = todaySeconds,
        )
    }

    private fun readCredentials(): Pair<String, String>? {
        val prefs = getSharedPreferences(WorkHoursWidgetReceiver.PREFS_NAME, Context.MODE_PRIVATE)
        val baseUrl = prefs.getString(WorkHoursWidgetReceiver.KEY_API_URL, null)
            ?.trim()
            ?.trimEnd('/')
            ?: ""
        val token = WorkHoursWidgetReceiver.loadDeviceToken(applicationContext).trim()
        if (baseUrl.isEmpty() || token.isEmpty()) return null
        return baseUrl to token
    }

    private fun readMockSnapshot(): FloatingCardSnapshot {
        val prefs = getSharedPreferences(WorkHoursWidgetReceiver.PREFS_NAME, Context.MODE_PRIVATE)
        val isClockedIn = prefs.getBoolean(WorkHoursWidgetReceiver.KEY_IS_CLOCKED_IN, false)
        val activeSince = prefs.getLong(MOCK_KEY_ACTIVE_SINCE_MS, -1L).takeIf { isClockedIn && it > 0L }
        val targetEnd = prefs.getLong(MOCK_KEY_TARGET_END_MS, -1L).takeIf { isClockedIn && it > 0L }
        val location = prefs.getString(MOCK_KEY_LOCATION, null)?.takeIf { isClockedIn && it.isNotBlank() }
        val todaySeconds = if (activeSince != null) {
            ((System.currentTimeMillis() - activeSince) / 1000L).toInt().coerceAtLeast(0)
        } else {
            0
        }
        return FloatingCardSnapshot(
            isClockedIn = isClockedIn,
            activeSinceMs = activeSince,
            targetEndMs = targetEnd,
            location = location,
            todaySeconds = todaySeconds,
        )
    }

    private fun saveMockSnapshot(snapshot: FloatingCardSnapshot) {
        val prefs = getSharedPreferences(WorkHoursWidgetReceiver.PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit().apply {
            putBoolean(WorkHoursWidgetReceiver.KEY_IS_CLOCKED_IN, snapshot.isClockedIn)
            if (snapshot.isClockedIn && snapshot.activeSinceMs != null) {
                putLong(MOCK_KEY_ACTIVE_SINCE_MS, snapshot.activeSinceMs)
            } else {
                remove(MOCK_KEY_ACTIVE_SINCE_MS)
            }
            if (snapshot.isClockedIn && snapshot.targetEndMs != null) {
                putLong(MOCK_KEY_TARGET_END_MS, snapshot.targetEndMs)
            } else {
                remove(MOCK_KEY_TARGET_END_MS)
            }
            if (snapshot.isClockedIn && !snapshot.location.isNullOrBlank()) {
                putString(MOCK_KEY_LOCATION, snapshot.location)
            } else {
                remove(MOCK_KEY_LOCATION)
            }
        }.apply()
    }

    private suspend fun fetchAuthoritativeStatus(): Result<FloatingCardSnapshot?> =
        withContext(Dispatchers.IO) {
            val creds = readCredentials() ?: return@withContext Result.success(null)
            val (baseUrl, token) = creds
            if (baseUrl == WorkHoursWidgetReceiver.MOCK_BASE_URL) {
                return@withContext Result.success(readMockSnapshot())
            }
            val liveRequest = Request.Builder()
                .url("$baseUrl/api/v1/live")
                .get()
                .addHeader("Authorization", "Bearer $token")
                .build()
            runCatching {
                httpClient.newCall(liveRequest).execute().use { response ->
                    if (response.code == 404) {
                        val fallback = Request.Builder()
                            .url("$baseUrl/api/v1/status")
                            .get()
                            .addHeader("Authorization", "Bearer $token")
                            .build()
                        httpClient.newCall(fallback).execute().use { statusRes ->
                            parseStatusResponse(statusRes)
                        }
                    } else {
                        parseStatusResponse(response)
                    }
                }
            }
        }

    private suspend fun performClockIn(location: String, targetMinutes: Int?): Result<FloatingCardSnapshot> =
        withContext(Dispatchers.IO) {
            val creds = readCredentials()
                ?: return@withContext Result.failure(IllegalStateException("Setup required"))
            val (baseUrl, token) = creds
            if (baseUrl == WorkHoursWidgetReceiver.MOCK_BASE_URL) {
                val nowMs = System.currentTimeMillis()
                val snapshot = FloatingCardSnapshot(
                    isClockedIn = true,
                    activeSinceMs = nowMs,
                    targetEndMs = targetMinutes?.takeIf { it > 0 }?.let { nowMs + it * 60_000L },
                    location = location,
                    todaySeconds = 0,
                )
                saveMockSnapshot(snapshot)
                syncNativeSurfaces(snapshot)
                return@withContext Result.success(snapshot)
            }
            val payload = JSONObject().apply {
                put("requestId", UUID.randomUUID().toString())
                put("source", "android_widget")
                put("location", location)
                if (targetMinutes != null) put("targetMinutes", targetMinutes)
            }
            val request = Request.Builder()
                .url("$baseUrl/api/v1/clock-in")
                .post(payload.toString().toRequestBody(JSON_MEDIA_TYPE))
                .addHeader("Authorization", "Bearer $token")
                .build()
            runCatching {
                httpClient.newCall(request).execute().use { response ->
                    val snapshot = parseStatusResponse(response)
                    syncNativeSurfaces(snapshot)
                    snapshot
                }
            }
        }

    private suspend fun performClockOut(): Result<FloatingCardSnapshot> =
        withContext(Dispatchers.IO) {
            val creds = readCredentials()
                ?: return@withContext Result.failure(IllegalStateException("Setup required"))
            val (baseUrl, token) = creds
            if (baseUrl == WorkHoursWidgetReceiver.MOCK_BASE_URL) {
                val snapshot = FloatingCardSnapshot(isClockedIn = false)
                saveMockSnapshot(snapshot)
                syncNativeSurfaces(snapshot)
                return@withContext Result.success(snapshot)
            }
            val payload = JSONObject().apply {
                put("requestId", UUID.randomUUID().toString())
                put("source", "android_widget")
            }
            val request = Request.Builder()
                .url("$baseUrl/api/v1/clock-out")
                .post(payload.toString().toRequestBody(JSON_MEDIA_TYPE))
                .addHeader("Authorization", "Bearer $token")
                .build()
            runCatching {
                httpClient.newCall(request).execute().use { response ->
                    val snapshot = parseStatusResponse(response)
                    syncNativeSurfaces(snapshot)
                    snapshot
                }
            }
        }

    private suspend fun performTargetDelta(deltaMinutes: Int): Result<FloatingCardSnapshot> =
        patchShiftTarget(JSONObject().apply { put("deltaMinutes", deltaMinutes) })

    private suspend fun performSetTargetMinutes(targetMinutes: Int): Result<FloatingCardSnapshot> =
        patchShiftTarget(JSONObject().apply { put("targetMinutes", targetMinutes) })

    private suspend fun performClearTarget(): Result<FloatingCardSnapshot> =
        patchShiftTarget(JSONObject().apply { put("targetMinutes", JSONObject.NULL) })

    private suspend fun patchShiftTarget(payload: JSONObject): Result<FloatingCardSnapshot> =
        withContext(Dispatchers.IO) {
            val creds = readCredentials()
                ?: return@withContext Result.failure(IllegalStateException("Setup required"))
            val (baseUrl, token) = creds
            if (baseUrl == WorkHoursWidgetReceiver.MOCK_BASE_URL) {
                val current = readMockSnapshot()
                if (!current.isClockedIn) {
                    return@withContext Result.failure(IllegalStateException("Not clocked in"))
                }
                val activeSince = current.activeSinceMs ?: System.currentTimeMillis()
                val newTarget = when {
                    payload.has("deltaMinutes") -> {
                        val base = current.targetEndMs ?: (activeSince + 8 * 3600_000L)
                        (base + payload.optInt("deltaMinutes") * 60_000L)
                            .coerceAtLeast(activeSince + 15 * 60_000L)
                    }
                    payload.has("targetMinutes") && payload.isNull("targetMinutes") -> null
                    payload.has("targetMinutes") -> {
                        val mins = payload.optInt("targetMinutes")
                        if (mins > 0) activeSince + mins * 60_000L else null
                    }
                    else -> current.targetEndMs
                }
                val updated = current.copy(targetEndMs = newTarget)
                saveMockSnapshot(updated)
                syncNativeSurfaces(updated)
                return@withContext Result.success(updated)
            }
            val request = Request.Builder()
                .url("$baseUrl/api/v1/shift/target")
                .patch(payload.toString().toRequestBody(JSON_MEDIA_TYPE))
                .addHeader("Authorization", "Bearer $token")
                .build()
            runCatching {
                httpClient.newCall(request).execute().use { response ->
                    val snapshot = parseStatusResponse(response)
                    syncNativeSurfaces(snapshot)
                    snapshot
                }
            }
        }

    private fun parseStatusResponse(response: okhttp3.Response): FloatingCardSnapshot {
        val rawBody = response.body?.string().orEmpty()
        if (!response.isSuccessful || rawBody.isBlank()) {
            val errMsg = runCatching {
                JSONObject(rawBody).optJSONObject("error")?.optString("message")
            }.getOrNull()
            throw IllegalStateException(errMsg ?: "HTTP ${response.code}")
        }
        val json = JSONObject(rawBody)
        val state = json.optString("state", "")
        if (state != "clocked_in" && state != "clocked_out") {
            throw IllegalStateException("Unexpected state: $state")
        }
        val activeSinceMs = json.optString("activeSince", "").takeIf { it.isNotBlank() }?.let(::parseIsoMs)
        val targetEndMs = json.optString("targetClockOutUtc", "").takeIf { it.isNotBlank() }?.let(::parseIsoMs)
        val latest = json.optJSONObject("latestEvent")
        val location = json.optString("activeLocation", "").takeIf { it.isNotBlank() }
            ?: latest?.optString("location", "")?.takeIf {
                it.isNotBlank() && state == "clocked_in" && latest.optString("eventType") == "clock_in"
            }
        val todaySeconds = json.optInt("todaySeconds", 0).coerceAtLeast(0)
        return FloatingCardSnapshot(
            isClockedIn = state == "clocked_in",
            activeSinceMs = activeSinceMs,
            targetEndMs = targetEndMs,
            location = location,
            todaySeconds = todaySeconds,
        )
    }

    private suspend fun syncNativeSurfaces(snapshot: FloatingCardSnapshot) {
        val prefs = getSharedPreferences(WorkHoursWidgetReceiver.PREFS_NAME, Context.MODE_PRIVATE)
        prefs.edit().putBoolean(WorkHoursWidgetReceiver.KEY_IS_CLOCKED_IN, snapshot.isClockedIn).apply()
        val syncTime = SimpleDateFormat("HH:mm", Locale.getDefault()).format(Date())
        WorkHoursWidgetReceiver.triggerHaptic(applicationContext)
        BillableLiveUpdateSync.sync(
            context = applicationContext,
            isClockedIn = snapshot.isClockedIn,
            activeSinceMs = snapshot.activeSinceMs,
            targetEndMs = snapshot.targetEndMs,
            location = snapshot.location,
        )
        withContext(Dispatchers.Main) {
            WorkHoursWidgetReceiver.updateAllWidgets(applicationContext, snapshot.isClockedIn, syncTime)
        }
    }

    private fun parseIsoMs(raw: String): Long? {
        return runCatching { Instant.parse(raw.trim()).toEpochMilli() }.getOrNull()
    }
}

private val Slate900 = Color(0xFF0F172A)
private val Slate800 = Color(0xFF1E293B)
private val Slate700 = Color(0xFF334155)
private val Slate500 = Color(0xFF64748B)
private val Slate400 = Color(0xFF94A3B8)
private val Slate50 = Color(0xFFF8FAFC)
private val Emerald500 = Color(0xFF10B981)
private val Emerald950 = Color(0xFF022C22)
private val Amber400 = Color(0xFFFBBF24)
private val RedTint = Color(0xFF2B1419)
private val RedBorder = Color(0xFF7F1D1D)
private val Red400 = Color(0xFFF87171)
private val Red600 = Color(0xFFDC2626)

@Composable
private fun FloatingCardOverlayRoot(
    launchNonce: Int,
    initialSnapshot: FloatingCardSnapshot?,
    onLoadStatus: suspend () -> Result<FloatingCardSnapshot?>,
    onClockIn: suspend (location: String, targetMinutes: Int?) -> Result<FloatingCardSnapshot>,
    onClockOut: suspend () -> Result<FloatingCardSnapshot>,
    onAdjustTargetDelta: suspend (deltaMinutes: Int) -> Result<FloatingCardSnapshot>,
    onSetTargetMinutes: suspend (targetMinutes: Int) -> Result<FloatingCardSnapshot>,
    onClearTarget: suspend () -> Result<FloatingCardSnapshot>,
    onOpenMainApp: () -> Unit,
    onDismissComplete: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    var visible by remember { mutableStateOf(false) }
    var isDismissing by remember { mutableStateOf(false) }

    var uiState by remember {
        mutableStateOf<OverlayUiState>(
            OverlayUiState.Ready(
                snapshot = initialSnapshot ?: FloatingCardSnapshot(isClockedIn = false),
                isSyncing = true,
            ),
        )
    }

    var nowMs by remember { mutableLongStateOf(System.currentTimeMillis()) }
    var confirmingClockOut by remember { mutableStateOf(false) }
    var selectedLocation by remember { mutableStateOf("remote") }
    var selectedTargetMinutes by remember { mutableIntStateOf(480) }

    fun dismiss() {
        if (isDismissing) return
        isDismissing = true
        visible = false
        scope.launch {
            delay(180)
            onDismissComplete()
        }
    }

    BackHandler(enabled = !isDismissing) { dismiss() }

    LaunchedEffect(launchNonce) {
        visible = true
        isDismissing = false
        confirmingClockOut = false
        val baseSnapshot = initialSnapshot
            ?: (uiState as? OverlayUiState.Ready)?.snapshot
            ?: FloatingCardSnapshot(isClockedIn = false)
        uiState = OverlayUiState.Ready(
            snapshot = baseSnapshot,
            isSyncing = true,
        )
        val result = onLoadStatus()
        result.fold(
            onSuccess = { loaded ->
                uiState = if (loaded == null) {
                    OverlayUiState.NeedsSetup
                } else {
                    OverlayUiState.Ready(snapshot = loaded, isSyncing = false)
                }
            },
            onFailure = { err ->
                val current = (uiState as? OverlayUiState.Ready)?.snapshot
                    ?: FloatingCardSnapshot(isClockedIn = false)
                uiState = OverlayUiState.Ready(
                    snapshot = current,
                    isSyncing = false,
                    errorMessage = err.message ?: "Sync failed",
                )
            },
        )
    }

    LaunchedEffect(initialSnapshot) {
        if (initialSnapshot != null) {
            val current = uiState as? OverlayUiState.Ready
            if (current != null && current.isSyncing) {
                uiState = current.copy(snapshot = initialSnapshot)
            }
        }
    }

    LaunchedEffect(Unit) {
        while (true) {
            delay(1000)
            nowMs = System.currentTimeMillis()
        }
    }

    LaunchedEffect(confirmingClockOut) {
        if (confirmingClockOut) {
            delay(4000)
            confirmingClockOut = false
        }
    }

    val scrimAlpha by animateFloatAsState(
        targetValue = if (visible) 0.42f else 0f,
        animationSpec = tween(durationMillis = 180, easing = FastOutSlowInEasing),
        label = "scrimAlpha",
    )

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color.Black.copy(alpha = scrimAlpha))
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                onClick = ::dismiss,
            ),
        contentAlignment = Alignment.TopCenter,
    ) {
        AnimatedVisibility(
            visible = visible,
            enter = fadeIn(tween(180)) + slideInVertically(tween(200, easing = FastOutSlowInEasing)) { -it / 5 },
            exit = fadeOut(tween(160)) + slideOutVertically(tween(160)) { -it / 5 },
        ) {
            Surface(
                modifier = Modifier
                    .windowInsetsPadding(WindowInsets.statusBars)
                    .padding(top = 8.dp, start = 12.dp, end = 12.dp)
                    .widthIn(max = 440.dp)
                    .fillMaxWidth()
                    .clickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = null,
                        onClick = {},
                    ),
                shape = RoundedCornerShape(20.dp),
                color = Slate900,
                border = BorderStroke(1.dp, Slate700),
                shadowElevation = 12.dp,
            ) {
                when (val state = uiState) {
                    is OverlayUiState.NeedsSetup -> SetupCardContent(
                        onClose = ::dismiss,
                        onOpenMainApp = onOpenMainApp,
                    )

                    is OverlayUiState.Ready -> {
                        val snap = state.snapshot
                        val showHeaderSpinner =
                            state.isSyncing || state.mutatingAction == MutatingAction.Target

                        Column(
                            modifier = Modifier.padding(horizontal = 20.dp, vertical = 16.dp),
                        ) {
                            CardHeader(
                                isClockedIn = snap.isClockedIn,
                                locationLabel = formatLocationLabel(snap.location),
                                showSpinner = showHeaderSpinner,
                                onOpenMainApp = onOpenMainApp,
                                onClose = ::dismiss,
                            )

                            Spacer(modifier = Modifier.height(12.dp))

                            if (snap.isClockedIn) {
                                ClockedInSection(
                                    snapshot = snap,
                                    nowMs = nowMs,
                                    mutatingAction = state.mutatingAction,
                                    confirmingClockOut = confirmingClockOut,
                                    onAdjustDelta = { delta ->
                                        if (state.mutatingAction != null) return@ClockedInSection
                                        confirmingClockOut = false
                                        uiState = state.copy(
                                            mutatingAction = MutatingAction.Target,
                                            errorMessage = null,
                                        )
                                        scope.launch {
                                            onAdjustTargetDelta(delta).fold(
                                                onSuccess = { updated ->
                                                    uiState = OverlayUiState.Ready(snapshot = updated)
                                                },
                                                onFailure = { err ->
                                                    uiState = state.copy(
                                                        mutatingAction = null,
                                                        errorMessage = err.message ?: "Update failed",
                                                    )
                                                },
                                            )
                                        }
                                    },
                                    onSetTarget = { targetMinutes ->
                                        if (state.mutatingAction != null) return@ClockedInSection
                                        confirmingClockOut = false
                                        uiState = state.copy(
                                            mutatingAction = MutatingAction.Target,
                                            errorMessage = null,
                                        )
                                        scope.launch {
                                            onSetTargetMinutes(targetMinutes).fold(
                                                onSuccess = { updated ->
                                                    uiState = OverlayUiState.Ready(snapshot = updated)
                                                },
                                                onFailure = { err ->
                                                    uiState = state.copy(
                                                        mutatingAction = null,
                                                        errorMessage = err.message ?: "Update failed",
                                                    )
                                                },
                                            )
                                        }
                                    },
                                    onClearTarget = {
                                        if (state.mutatingAction != null) return@ClockedInSection
                                        confirmingClockOut = false
                                        uiState = state.copy(
                                            mutatingAction = MutatingAction.Target,
                                            errorMessage = null,
                                        )
                                        scope.launch {
                                            onClearTarget().fold(
                                                onSuccess = { updated ->
                                                    uiState = OverlayUiState.Ready(snapshot = updated)
                                                },
                                                onFailure = { err ->
                                                    uiState = state.copy(
                                                        mutatingAction = null,
                                                        errorMessage = err.message ?: "Update failed",
                                                    )
                                                },
                                            )
                                        }
                                    },
                                    onClockOutTap = {
                                        if (state.mutatingAction != null) return@ClockedInSection
                                        if (!confirmingClockOut) {
                                            confirmingClockOut = true
                                        } else {
                                            confirmingClockOut = false
                                            uiState = state.copy(
                                                mutatingAction = MutatingAction.ClockAction,
                                                errorMessage = null,
                                            )
                                            scope.launch {
                                                onClockOut().fold(
                                                    onSuccess = { updated ->
                                                        uiState = OverlayUiState.Ready(snapshot = updated)
                                                    },
                                                    onFailure = { err ->
                                                        uiState = state.copy(
                                                            mutatingAction = null,
                                                            errorMessage = err.message ?: "Clock out failed",
                                                        )
                                                    },
                                                )
                                            }
                                        }
                                    },
                                )
                            } else {
                                ClockedOutSection(
                                    todaySeconds = snap.todaySeconds,
                                    selectedLocation = selectedLocation,
                                    selectedTargetMinutes = selectedTargetMinutes,
                                    isMutating = state.mutatingAction == MutatingAction.ClockAction,
                                    onSelectLocation = { selectedLocation = it },
                                    onSelectTarget = { selectedTargetMinutes = it },
                                    onClockIn = {
                                        if (state.mutatingAction != null) return@ClockedOutSection
                                        uiState = state.copy(
                                            mutatingAction = MutatingAction.ClockAction,
                                            errorMessage = null,
                                        )
                                        val targetArg = selectedTargetMinutes.takeIf { it > 0 }
                                        scope.launch {
                                            onClockIn(selectedLocation, targetArg).fold(
                                                onSuccess = { updated ->
                                                    uiState = OverlayUiState.Ready(snapshot = updated)
                                                },
                                                onFailure = { err ->
                                                    uiState = state.copy(
                                                        mutatingAction = null,
                                                        errorMessage = err.message ?: "Clock in failed",
                                                    )
                                                },
                                            )
                                        }
                                    },
                                )
                            }

                            if (state.errorMessage != null) {
                                Spacer(modifier = Modifier.height(12.dp))
                                Text(
                                    text = state.errorMessage,
                                    color = Amber400,
                                    fontSize = 12.sp,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun CardHeader(
    isClockedIn: Boolean,
    locationLabel: String?,
    showSpinner: Boolean,
    onOpenMainApp: () -> Unit,
    onClose: () -> Unit,
) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Row(
            modifier = Modifier
                .offset(x = (-4).dp)
                .clip(RoundedCornerShape(8.dp))
                .semantics { contentDescription = "Open Billable" }
                .clickable(role = Role.Button, onClick = onOpenMainApp)
                .padding(horizontal = 4.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (isClockedIn) {
                PulsingActiveDot()
            } else {
                Box(
                    modifier = Modifier
                        .size(8.dp)
                        .clip(CircleShape)
                        .background(Slate500),
                )
            }
            Spacer(modifier = Modifier.width(8.dp))
            Text(
                text = "Billable",
                color = Slate50,
                fontSize = 14.sp,
                fontWeight = FontWeight.SemiBold,
            )
            if (isClockedIn && locationLabel != null) {
                Text(
                    text = " · $locationLabel",
                    color = Slate400,
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Medium,
                )
            }
        }
        if (showSpinner) {
            Spacer(modifier = Modifier.width(4.dp))
            CircularProgressIndicator(
                modifier = Modifier.size(12.dp),
                strokeWidth = 1.5.dp,
                color = Slate400,
            )
        }
        Spacer(modifier = Modifier.weight(1f))
        Box(
            modifier = Modifier
                .offset(x = 12.dp)
                .size(44.dp)
                .clip(RoundedCornerShape(12.dp))
                .semantics { contentDescription = "Close" }
                .clickable(role = Role.Button, onClick = onClose),
            contentAlignment = Alignment.Center,
        ) {
            Canvas(modifier = Modifier.size(14.dp)) {
                val stroke = 1.75.dp.toPx()
                drawLine(
                    color = Slate400,
                    start = Offset(0f, 0f),
                    end = Offset(size.width, size.height),
                    strokeWidth = stroke,
                    cap = StrokeCap.Round,
                )
                drawLine(
                    color = Slate400,
                    start = Offset(size.width, 0f),
                    end = Offset(0f, size.height),
                    strokeWidth = stroke,
                    cap = StrokeCap.Round,
                )
            }
        }
    }
}

@Composable
private fun PulsingActiveDot() {
    val pulseTransition = rememberInfiniteTransition(label = "statusPulse")
    val pulseAlpha by pulseTransition.animateFloat(
        initialValue = 1f,
        targetValue = 0.35f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 1200, easing = FastOutSlowInEasing),
            repeatMode = RepeatMode.Reverse,
        ),
        label = "dotAlpha",
    )
    Box(
        modifier = Modifier
            .size(8.dp)
            .alpha(pulseAlpha)
            .clip(CircleShape)
            .background(Emerald500),
    )
}

@Composable
private fun ClockedInSection(
    snapshot: FloatingCardSnapshot,
    nowMs: Long,
    mutatingAction: MutatingAction?,
    confirmingClockOut: Boolean,
    onAdjustDelta: (Int) -> Unit,
    onSetTarget: (Int) -> Unit,
    onClearTarget: () -> Unit,
    onClockOutTap: () -> Unit,
) {
    val activeSinceMs = snapshot.activeSinceMs
    val targetEndMs = snapshot.targetEndMs
    val elapsedMs = if (activeSinceMs != null) max(0L, nowMs - activeSinceMs) else 0L
    val remainingMs = if (targetEndMs != null) targetEndMs - nowMs else null
    val isCountdown = remainingMs != null && remainingMs > 0L
    val isOvertime = remainingMs != null && remainingMs <= 0L

    val heroText = if (isCountdown) {
        formatClockHms(remainingMs!!)
    } else {
        formatClockHms(elapsedMs)
    }

    val modeTag = when {
        isCountdown -> "Left"
        isOvertime -> "Overtime"
        else -> "Elapsed"
    }

    val subtitleText = when {
        targetEndMs != null && isCountdown ->
            "Ends ${formatLocalTime(targetEndMs)} · ${formatShortDuration(elapsedMs)} elapsed"
        targetEndMs != null && isOvertime ->
            "Target ${formatLocalTime(targetEndMs)} reached"
        activeSinceMs != null ->
            "Started ${formatLocalTime(activeSinceMs)}"
        else ->
            "Active shift"
    }

    val progressFraction = if (activeSinceMs != null && targetEndMs != null && targetEndMs > activeSinceMs) {
        ((nowMs - activeSinceMs).toFloat() / (targetEndMs - activeSinceMs).toFloat()).coerceIn(0f, 1f)
    } else {
        null
    }

    val isBusy = mutatingAction != null
    val isClockingOut = mutatingAction == MutatingAction.ClockAction

    Row(
        verticalAlignment = Alignment.Bottom,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(
            text = heroText,
            style = TextStyle(
                color = if (isOvertime) Amber400 else Slate50,
                fontSize = 36.sp,
                fontWeight = FontWeight.Bold,
                fontFeatureSettings = "tnum",
                letterSpacing = (-0.5).sp,
            ),
        )
        Text(
            text = modeTag,
            modifier = Modifier.padding(bottom = 6.dp),
            color = if (isOvertime) Amber400 else Slate400,
            fontSize = 13.sp,
            fontWeight = FontWeight.Medium,
        )
    }

    Spacer(modifier = Modifier.height(4.dp))

    Text(
        text = subtitleText,
        style = TextStyle(
            color = Slate400,
            fontSize = 13.sp,
            fontWeight = FontWeight.Medium,
            fontFeatureSettings = "tnum",
        ),
    )

    if (progressFraction != null) {
        Spacer(modifier = Modifier.height(12.dp))
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(4.dp)
                .clip(RoundedCornerShape(2.dp))
                .background(Slate800),
        ) {
            Box(
                modifier = Modifier
                    .fillMaxWidth(progressFraction)
                    .height(4.dp)
                    .clip(RoundedCornerShape(2.dp))
                    .background(if (isOvertime) Amber400 else Emerald500),
            )
        }
    }

    // Target control bound tightly to the timer/progress group (12.dp above)
    Spacer(modifier = Modifier.height(12.dp))

    if (targetEndMs != null) {
        val items = listOf(
            ActionStripItem("−30m") { onAdjustDelta(-30) },
            ActionStripItem("+15m") { onAdjustDelta(15) },
            ActionStripItem("+30m") { onAdjustDelta(30) },
            ActionStripItem("+60m") { onAdjustDelta(60) },
            ActionStripItem("Clear", isSubtle = true, onClick = onClearTarget),
        )
        ActionStrip(
            items = items,
            enabled = !isBusy,
        )
    } else {
        val items = listOf(
            ActionStripItem("4h target") { onSetTarget(240) },
            ActionStripItem("6h target") { onSetTarget(360) },
            ActionStripItem("8h target") { onSetTarget(480) },
        )
        ActionStrip(
            items = items,
            enabled = !isBusy,
        )
    }

    // Clear visual separation (20.dp) before the destructive Clock Out CTA
    Spacer(modifier = Modifier.height(20.dp))

    Button(
        onClick = onClockOutTap,
        enabled = !isBusy,
        modifier = Modifier
            .fillMaxWidth()
            .height(48.dp),
        shape = RoundedCornerShape(12.dp),
        border = if (confirmingClockOut) null else BorderStroke(1.dp, RedBorder),
        colors = ButtonDefaults.buttonColors(
            containerColor = if (confirmingClockOut) Red600 else RedTint,
            contentColor = if (confirmingClockOut) Slate50 else Red400,
            disabledContainerColor = Slate800,
            disabledContentColor = Slate500,
        ),
    ) {
        if (isClockingOut) {
            CircularProgressIndicator(
                modifier = Modifier.size(18.dp),
                strokeWidth = 2.dp,
                color = Slate50,
            )
        } else {
            Text(
                text = if (confirmingClockOut) "Tap again to Clock Out" else "Clock Out",
                fontSize = 14.sp,
                fontWeight = FontWeight.Bold,
            )
        }
    }
}

private data class ActionStripItem(
    val label: String,
    val isSubtle: Boolean = false,
    val onClick: () -> Unit,
)

@Composable
private fun ActionStrip(
    items: List<ActionStripItem>,
    enabled: Boolean,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(44.dp)
            .clip(RoundedCornerShape(12.dp))
            .background(Slate800),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        items.forEachIndexed { idx, item ->
            if (idx > 0) {
                Box(
                    modifier = Modifier
                        .width(1.dp)
                        .height(20.dp)
                        .background(Slate700),
                )
            }
            Box(
                modifier = Modifier
                    .weight(1f)
                    .height(44.dp)
                    .clickable(enabled = enabled, onClick = item.onClick),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = item.label,
                    color = when {
                        !enabled -> Slate500
                        item.isSubtle -> Slate400
                        else -> Slate50
                    },
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 1,
                    softWrap = false,
                )
            }
        }
    }
}

@Composable
private fun ClockedOutSection(
    todaySeconds: Int,
    selectedLocation: String,
    selectedTargetMinutes: Int,
    isMutating: Boolean,
    onSelectLocation: (String) -> Unit,
    onSelectTarget: (Int) -> Unit,
    onClockIn: () -> Unit,
) {
    Text(
        text = "Off shift",
        color = Slate50,
        fontSize = 24.sp,
        fontWeight = FontWeight.Bold,
    )
    Spacer(modifier = Modifier.height(4.dp))
    Text(
        text = "Today ${formatShortDuration(todaySeconds * 1000L)}",
        style = TextStyle(
            color = Slate400,
            fontSize = 13.sp,
            fontWeight = FontWeight.Medium,
            fontFeatureSettings = "tnum",
        ),
    )

    Spacer(modifier = Modifier.height(16.dp))

    Text(
        text = "Mode",
        color = Slate400,
        fontSize = 11.sp,
        fontWeight = FontWeight.SemiBold,
        letterSpacing = 0.4.sp,
    )
    Spacer(modifier = Modifier.height(4.dp))
    SegmentedSelector(
        options = listOf("remote" to "Remote", "in-office" to "In-Office"),
        selected = selectedLocation,
        enabled = !isMutating,
        onSelect = onSelectLocation,
    )

    Spacer(modifier = Modifier.height(12.dp))

    Text(
        text = "Target",
        color = Slate400,
        fontSize = 11.sp,
        fontWeight = FontWeight.SemiBold,
        letterSpacing = 0.4.sp,
    )
    Spacer(modifier = Modifier.height(4.dp))
    SegmentedSelector(
        options = listOf(240 to "4h", 360 to "6h", 480 to "8h", 0 to "Open"),
        selected = selectedTargetMinutes,
        enabled = !isMutating,
        onSelect = onSelectTarget,
    )

    Spacer(modifier = Modifier.height(20.dp))

    Button(
        onClick = onClockIn,
        enabled = !isMutating,
        modifier = Modifier
            .fillMaxWidth()
            .height(48.dp),
        shape = RoundedCornerShape(12.dp),
        colors = ButtonDefaults.buttonColors(
            containerColor = Emerald500,
            contentColor = Emerald950,
            disabledContainerColor = Slate800,
            disabledContentColor = Slate500,
        ),
    ) {
        if (isMutating) {
            CircularProgressIndicator(
                modifier = Modifier.size(18.dp),
                strokeWidth = 2.dp,
                color = Emerald950,
            )
        } else {
            Text(
                text = "Clock In",
                fontSize = 14.sp,
                fontWeight = FontWeight.Bold,
            )
        }
    }
}

@Composable
private fun <T> SegmentedSelector(
    options: List<Pair<T, String>>,
    selected: T,
    enabled: Boolean,
    onSelect: (T) -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(44.dp)
            .clip(RoundedCornerShape(12.dp))
            .background(Slate800)
            .padding(4.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        options.forEach { (value, label) ->
            val isSelected = value == selected
            Box(
                modifier = Modifier
                    .weight(1f)
                    .height(36.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .background(if (isSelected) Slate700 else Color.Transparent)
                    .clickable(enabled = enabled) { onSelect(value) },
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = label,
                    color = if (isSelected) Slate50 else Slate400,
                    fontSize = 13.sp,
                    fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Medium,
                )
            }
        }
    }
}

@Composable
private fun SetupCardContent(
    onClose: () -> Unit,
    onOpenMainApp: () -> Unit,
) {
    Column(modifier = Modifier.padding(horizontal = 20.dp, vertical = 16.dp)) {
        CardHeader(
            isClockedIn = false,
            locationLabel = null,
            showSpinner = false,
            onOpenMainApp = onOpenMainApp,
            onClose = onClose,
        )
        Spacer(modifier = Modifier.height(12.dp))
        Text(
            text = "Setup required",
            color = Slate50,
            fontSize = 18.sp,
            fontWeight = FontWeight.SemiBold,
        )
        Spacer(modifier = Modifier.height(16.dp))
        Button(
            onClick = onOpenMainApp,
            modifier = Modifier
                .fillMaxWidth()
                .height(48.dp),
            shape = RoundedCornerShape(12.dp),
            colors = ButtonDefaults.buttonColors(
                containerColor = Emerald500,
                contentColor = Emerald950,
            ),
        ) {
            Text(
                text = "Open Billable",
                fontSize = 14.sp,
                fontWeight = FontWeight.Bold,
            )
        }
    }
}

private fun formatLocationLabel(location: String?): String? = when (location) {
    "in-office" -> "In-Office"
    "remote" -> "Remote"
    else -> null
}

private fun formatLocalTime(epochMs: Long): String {
    return SimpleDateFormat("HH:mm", Locale.getDefault()).format(Date(epochMs))
}

private fun formatClockHms(durationMs: Long): String {
    val totalSeconds = max(0L, durationMs / 1000L)
    val hours = totalSeconds / 3600L
    val minutes = (totalSeconds % 3600L) / 60L
    val seconds = totalSeconds % 60L
    return String.format(Locale.US, "%d:%02d:%02d", hours, minutes, seconds)
}

private fun formatShortDuration(durationMs: Long): String {
    val totalMinutes = max(0L, durationMs / 60_000L)
    val hours = totalMinutes / 60L
    val minutes = totalMinutes % 60L
    return if (hours > 0) "${hours}h ${minutes}m" else "${minutes}m"
}
