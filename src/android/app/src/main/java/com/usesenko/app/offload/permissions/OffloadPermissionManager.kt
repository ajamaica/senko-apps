package com.usesenko.app.offload

import android.content.Context
import android.content.SharedPreferences
import com.usesenko.app.browser.BrowserConfirmationAnswer
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.FlowCollector
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.InternalCoroutinesApi
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.withTimeoutOrNull
import java.util.UUID

/** Coordinates tool decisions and Android permission UI without replacing an active caller. */
object OffloadPermissionManager {
    enum class PermissionLevel { BYPASS, ASK_ONCE, NOT_ALLOWED }
    enum class PermissionCategory(val displayName: String) { PRIVACY("Privacy"), MEDIA("Media"), SYSTEM("System"), INTEGRATIONS("Integrations") }
    data class ToolPermissionInfo(val toolName: String, val displayName: String, val category: PermissionCategory, val defaultLevel: PermissionLevel, val showInSettings: Boolean = true)
    data class PermissionRequest(val toolName: String, val toolTitle: String, val description: String, val sessionId: String, val id: String = UUID.randomUUID().toString())
    enum class Response { ALLOW_SESSION, ALLOW_ONCE, DENY_SESSION }
    enum class AndroidPermissionResult { GRANTED, DENIED, TIMEOUT }
    data class AndroidPermissionRequest(val permissions: List<String>)
    data class SettingsGateRequest(val id: String, val title: String, val message: String, val settingsAction: String, val requiresPackageUri: Boolean, val positiveLabel: String? = null, val negativeLabel: String? = null)
    enum class SettingsGateDecision { OPEN, CANCEL }
    /** The picture beside an action card's app name. */
    enum class ConfirmationIcon { NONE, BUILD_MACHINE }
    /**
     * An action card. [code] is text the person must be able to read whole before answering (a command, a machine's
     * details): drawn in the code face with no line limit, and Allow stays off until its end has been on screen.
     * [allowLabel] and [denyLabel] are the buttons' words when "Allow" and "Don't allow" don't say what happens (null:
     * those). iOS twin: ActionConfirmation (PermissionGate.swift).
     */
    data class ActionConfirmation(
        val title: String,
        val app: String,
        val subject: String,
        val detail: String,
        val id: String = UUID.randomUUID().toString(),
        val icon: ConfirmationIcon = ConfirmationIcon.NONE,
        val code: String? = null,
        val allowLabel: String? = null,
        val denyLabel: String? = null,
    )

    /** `senko-machines`'s permission row. */
    const val MACHINES_TOOL = "machines"
    /** "Website scripts": a script Senko runs on a web page from a chat outside the Browser's own. */
    const val BROWSER_SCRIPT_TOOL = "browser_script"
    const val OFFLOAD_GLOBAL_SESSION_ID = "offload-global"
    const val SYSTEM_DIALOG_TIMEOUT_MS = 120_000L
    const val SETTINGS_GATE_TIMEOUT_MS = 120_000L
    const val PROMPT_TIMEOUT_MS = 60_000L
    /** How long an action card ([confirmAnswer]) waits for an answer once it shows, like iOS's. */
    const val CONFIRMATION_TIMEOUT_MS = 120_000L

    /**
     * Each tool's level when the person has not chosen one; [getLevel] reads a stored choice first. A level is stored
     * only when the person picks it, so a changed default reaches exactly the tools nobody chose for. The personal-data
     * tools ask first. The rows the app uses: today's, plus Code's while Code is on.
     */
    val toolRegistry: List<ToolPermissionInfo> = toolRegistryFor(com.usesenko.app.code.core.CodeFeature.isEnabled)

    /** Every row, with Code's and Build machines' (right after Images) or exactly today's list (pure, for tests). */
    fun toolRegistryFor(code: Boolean): List<ToolPermissionInfo> = listOf(
        ToolPermissionInfo("calendar", "Calendar", PermissionCategory.PRIVACY, PermissionLevel.ASK_ONCE),
        ToolPermissionInfo("location", "Location", PermissionCategory.PRIVACY, PermissionLevel.ASK_ONCE),
        ToolPermissionInfo("clipboard", "Clipboard", PermissionCategory.PRIVACY, PermissionLevel.ASK_ONCE),
        ToolPermissionInfo("contacts", "Contacts", PermissionCategory.PRIVACY, PermissionLevel.ASK_ONCE),
        ToolPermissionInfo("photos", "Photos", PermissionCategory.PRIVACY, PermissionLevel.ASK_ONCE),
        ToolPermissionInfo("images", "Images", PermissionCategory.PRIVACY, PermissionLevel.ASK_ONCE),
    ) + (if (code) listOf(
        ToolPermissionInfo("code", "Code", PermissionCategory.PRIVACY, PermissionLevel.ASK_ONCE),
        // Build machines: on (Allow, the default) the tool itself asks on a card for every change and every command
        // (MachinesOffloadHandler), so it is never checked at dispatch and has no "allow for this chat"; Don't allow
        // turns the tool off.
        ToolPermissionInfo(MACHINES_TOOL, "Build machines", PermissionCategory.PRIVACY, PermissionLevel.BYPASS),
    ) else emptyList()) + listOf(
        ToolPermissionInfo("documents", "Documents", PermissionCategory.PRIVACY, PermissionLevel.ASK_ONCE),
        ToolPermissionInfo("slides", "Slides", PermissionCategory.PRIVACY, PermissionLevel.ASK_ONCE),
        ToolPermissionInfo("sheets", "Sheets", PermissionCategory.PRIVACY, PermissionLevel.ASK_ONCE),
        ToolPermissionInfo("videos", "Videos", PermissionCategory.PRIVACY, PermissionLevel.ASK_ONCE),
        // Website scripts: execute_js in a chat outside the Browser's own (BrowserTabPool.scriptPermission). The Browser's
        // chat asks on a card before every script whatever this says.
        ToolPermissionInfo(BROWSER_SCRIPT_TOOL, "Website scripts", PermissionCategory.PRIVACY, PermissionLevel.BYPASS),
        ToolPermissionInfo("sensors", "Motion & Sensors", PermissionCategory.PRIVACY, PermissionLevel.BYPASS),
        ToolPermissionInfo("nfc", "NFC", PermissionCategory.PRIVACY, PermissionLevel.BYPASS),
        ToolPermissionInfo("speak", "Text-to-Speech", PermissionCategory.MEDIA, PermissionLevel.BYPASS, false),
        ToolPermissionInfo("media_player", "Media Player", PermissionCategory.MEDIA, PermissionLevel.BYPASS, false),
        ToolPermissionInfo("speech_recognition", "Speech Recognition", PermissionCategory.MEDIA, PermissionLevel.BYPASS, false),
        ToolPermissionInfo("alarm", "Alarms & Timers", PermissionCategory.SYSTEM, PermissionLevel.BYPASS, false),
        ToolPermissionInfo("weather", "Weather", PermissionCategory.SYSTEM, PermissionLevel.BYPASS, false),
        // Reading other apps' notifications (android-notification list); posting Senko's own is not gated.
        ToolPermissionInfo("notification", "Notifications", PermissionCategory.SYSTEM, PermissionLevel.ASK_ONCE),
        ToolPermissionInfo("device_info", "Device Info", PermissionCategory.SYSTEM, PermissionLevel.BYPASS, false),
        ToolPermissionInfo("shizuku_cli", "android-shizuku-cli", PermissionCategory.INTEGRATIONS, PermissionLevel.NOT_ALLOWED),
    )
    @Volatile private lateinit var prefs: SharedPreferences
    private val grants = mutableMapOf<String, MutableMap<String, Boolean>>()
    private val promptSerial = Mutex()
    private val androidSerial = Mutex()
    private val settingsSerial = Mutex()
    private val tools = PendingSlot<PermissionRequest, Boolean>()
    private val android = PendingSlot<AndroidPermissionRequest, AndroidPermissionResult>()
    private val settings = PendingSlot<SettingsGateRequest, SettingsGateDecision>()
    private val confirmations = PendingSlot<ActionConfirmation, Boolean>()
    val pendingRequest: StateFlow<PermissionRequest?> = tools.state
    val pendingAndroidPermission: StateFlow<AndroidPermissionRequest?> = android.state
    val pendingSettingsGate: StateFlow<SettingsGateRequest?> = settings.state
    val pendingConfirmation: StateFlow<ActionConfirmation?> = confirmations.state

    fun init(context: Context) { prefs = context.getSharedPreferences("offload_permissions", Context.MODE_PRIVATE) }
    fun getLevel(toolName: String): PermissionLevel {
        // A name with no row is refused, never let through: a typo or a new tool must not run unasked.
        val info = toolRegistry.firstOrNull { it.toolName == toolName } ?: run {
            com.usesenko.app.logging.AppLogger.warning("Permissions", "refused a tool with no permission row")
            return PermissionLevel.NOT_ALLOWED
        }
        val saved = prefs.getString("level_$toolName", null)
        return saved?.let { runCatching { PermissionLevel.valueOf(it) }.getOrNull() } ?: info.defaultLevel
    }
    fun setLevel(toolName: String, level: PermissionLevel) {
        prefs.edit().putString("level_$toolName", level.name).apply()
        if (toolName == "shizuku_cli" && level != PermissionLevel.NOT_ALLOWED) markShizukuGranted()
    }

    /**
     * Whether the agent was ever allowed a system shell on this install. It never goes back to
     * false: something the shell started can still be running after the permission is taken away,
     * so the publish sheet keeps asking for the device owner's unlock.
     */
    val shizukuEverGranted: Boolean get() = prefs.getBoolean(SHIZUKU_EVER_GRANTED, false)
    fun markShizukuGranted() { if (!shizukuEverGranted) prefs.edit().putBoolean(SHIZUKU_EVER_GRANTED, true).apply() }
    private const val SHIZUKU_EVER_GRANTED = "shizuku_ever_granted"
    fun resetAll() { prefs.edit().apply { toolRegistry.forEach { remove("level_${it.toolName}") } }.apply() }
    fun hasAskedForPermission(context: Context, permission: String) = context.getSharedPreferences("offload_permissions_asked", Context.MODE_PRIVATE).getBoolean(permission, false)
    fun markPermissionAsked(context: Context, permission: String) { context.getSharedPreferences("offload_permissions_asked", Context.MODE_PRIVATE).edit().putBoolean(permission, true).apply() }
    fun clearSessionGrants(sessionId: String) { synchronized(grants) { grants.remove(sessionId) } }
    private fun sessionDecision(tool: String, session: String): Boolean? = synchronized(grants) { grants[session]?.get(tool) }

    suspend fun checkPermission(toolName: String, toolTitle: String, sessionId: String): Boolean = ask(toolName, toolTitle, sessionId) ?: false
    suspend fun ask(toolName: String, toolTitle: String, sessionId: String, timeoutMs: Long = PROMPT_TIMEOUT_MS): Boolean? {
        when (getLevel(toolName)) {
            PermissionLevel.BYPASS -> return true
            PermissionLevel.NOT_ALLOWED -> return false
            PermissionLevel.ASK_ONCE -> Unit
        }
        sessionDecision(toolName, sessionId)?.let { return it }
        return shownWithin(promptSerial, timeoutMs) {
            sessionDecision(toolName, sessionId)?.let { return@shownWithin it }
            withTimeoutOrNull(timeoutMs) {
                tools.show(PermissionRequest(toolName, toolTitle,
                    "Allow ${toolRegistry.first { it.toolName == toolName }.displayName} access?", sessionId))
            }
        }
    }
    fun respondToRequest(response: Response, requestId: String? = null) {
        tools.respond(response != Response.DENY_SESSION, { requestId == null || it.id == requestId }) { request ->
            if (response != Response.ALLOW_ONCE) synchronized(grants) {
                grants.getOrPut(request.sessionId) { mutableMapOf() }[request.toolName] = response == Response.ALLOW_SESSION
            }
        }
    }
    /** [confirmAnswer] as a yes or no: anything but an Allow is no. */
    suspend fun confirm(confirmation: ActionConfirmation, timeoutMs: Long = PROMPT_TIMEOUT_MS): Boolean =
        confirmAnswer(confirmation, timeoutMs) == BrowserConfirmationAnswer.ALLOWED

    /**
     * Shows [confirmation] after any card or permission request ahead of it (one queue, in arrival order) and waits for the
     * answer. No answer within [timeoutMs] of the card showing is [BrowserConfirmationAnswer.UNANSWERED], and so is a card
     * still queued [timeoutMs] after it was asked (its caller's time ran out, so it never shows). Cancellable: a cancelled
     * caller's card goes away (or never shows) and the cancellation is rethrown.
     */
    suspend fun confirmAnswer(confirmation: ActionConfirmation, timeoutMs: Long = CONFIRMATION_TIMEOUT_MS): BrowserConfirmationAnswer =
        shownWithin(promptSerial, timeoutMs) {
            when (withTimeoutOrNull(timeoutMs) { confirmations.show(confirmation) }) {
                true -> BrowserConfirmationAnswer.ALLOWED
                false -> BrowserConfirmationAnswer.DECLINED
                null -> null
            }
        } ?: BrowserConfirmationAnswer.UNANSWERED
    fun respondToConfirmation(allowed: Boolean, confirmationId: String) { confirmations.respond(allowed, { it.id == confirmationId }) }

    suspend fun requestAndroidPermission(permissions: List<String>): AndroidPermissionResult =
        shownWithin(androidSerial, SYSTEM_DIALOG_TIMEOUT_MS) {
            withTimeoutOrNull(SYSTEM_DIALOG_TIMEOUT_MS) { android.show(AndroidPermissionRequest(permissions)) }
        } ?: AndroidPermissionResult.TIMEOUT
    fun respondToAndroidPermission(result: AndroidPermissionResult) { android.respond(result) }
    fun respondToAndroidPermission(granted: Boolean) = respondToAndroidPermission(if (granted) AndroidPermissionResult.GRANTED else AndroidPermissionResult.DENIED)

    suspend fun requestSettingsGate(request: SettingsGateRequest, check: () -> Boolean): AndroidPermissionResult =
        shownWithin(settingsSerial, SETTINGS_GATE_TIMEOUT_MS) {
            withTimeoutOrNull(SETTINGS_GATE_TIMEOUT_MS) {
                when (settings.show(request)) {
                    SettingsGateDecision.CANCEL -> AndroidPermissionResult.DENIED
                    SettingsGateDecision.OPEN -> { while (!check()) delay(500); AndroidPermissionResult.GRANTED }
                }
            }
        } ?: AndroidPermissionResult.TIMEOUT
    fun respondToSettingsGate(decision: SettingsGateDecision) { settings.respond(decision) }
    /**
     * Runs [shown] holding [serial], so one prompt of its kind is on screen at a time. Each prompt's time to answer starts
     * when it shows ([shown] sets it), not when it is queued (R14 I3/M2): one queued behind another still gets its full
     * time. A queue wait is bounded too, by [notAfterMs] from now: past that the caller's own time ran out (the
     * invocation that asked may be gone), so the prompt never shows and the result is null, a timeout.
     */
    private suspend fun <T> shownWithin(serial: Mutex, notAfterMs: Long, shown: suspend () -> T?): T? {
        if (withTimeoutOrNull(notAfterMs) { serial.lock() } == null) return null
        try { return shown() } finally { serial.unlock() }
    }

    suspend fun pollForPermissionGrant(check: () -> Boolean, timeoutMs: Long = 5_000L, intervalMs: Long = 500L): Boolean =
        withTimeoutOrNull(timeoutMs) { while (!check()) delay(intervalMs); true } ?: false
}

/** The serial mutex belongs to the caller; identity checks protect cancellation cleanup. */
private class PendingSlot<Q, R> {
    private val lock = Any()
    // Each ticket has a different deferred, even when successive request values are equal.
    // StateFlow must not conflate those distinct UI handoffs for a delayed collector.
    private val visible = MutableStateFlow<Pair<Q, CompletableDeferred<R>>?>(null)
    @OptIn(InternalCoroutinesApi::class)
    val state: StateFlow<Q?> = object : StateFlow<Q?> {
        override val value: Q? get() = visible.value?.first
        override val replayCache: List<Q?> get() = listOf(value)
        override suspend fun collect(collector: FlowCollector<Q?>): Nothing {
            visible.collect { collector.emit(it?.first) }
        }
    }
    private var active: Pair<Q, CompletableDeferred<R>>? = null
    suspend fun show(request: Q): R {
        val waiting = request to CompletableDeferred<R>(currentCoroutineContext()[Job])
        synchronized(lock) { check(active == null); active = waiting; visible.value = waiting }
        try { return waiting.second.await() }
        finally { synchronized(lock) { if (active === waiting) { active = null; visible.value = null } }; waiting.second.cancel() }
    }
    fun respond(result: R, accepts: (Q) -> Boolean = { true }, accepted: (Q) -> Unit = {}) {
        synchronized(lock) {
            val waiting = active ?: return
            if (!accepts(waiting.first) || waiting.second.isCompleted) return
            accepted(waiting.first)
            active = null
            visible.value = null
            waiting.second.complete(result)
        }
    }
}
