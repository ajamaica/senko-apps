package com.usesenko.app.publish

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Public
import androidx.compose.material.icons.outlined.Publish
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.key
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.usesenko.app.MainActivity
import com.usesenko.app.R
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.offload.ShizukuManager
import com.usesenko.app.security.AppLock
import com.usesenko.app.security.DeviceAuth
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoTheme
import com.usesenko.app.ui.theme.senkoAppDarkTheme
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull
import java.util.UUID
import com.usesenko.app.ui.theme.SenkoIconSize

/** What the sheet asks. [key] is what makes two asks "the same question". */
internal data class PublishConsentRequest(
    val kind: Kind,
    val name: String,
    /** The guest folder being published; null when deleting an app this chat has no folder for. */
    val folder: String?,
    /** The address being replaced or deleted; null for a first publish. */
    val url: String?,
    val files: Int,
    val bytes: Long,
    val showsTerms: Boolean,
    val key: String,
    val id: String = UUID.randomUUID().toString(),
) {
    enum class Kind { PUBLISH, REPLACE, DELETE }
}

internal enum class PublishConsentAnswer {
    ACCEPTED, CANCELLED, NEEDS_USER,
    /** The tap would have to be backed by the device's owner, and the device has no lock to do that with. */
    NEEDS_SCREEN_LOCK,
}

/**
 * Whether a publish sheet is waiting for an answer anywhere in the app. Tools that can send taps
 * or keys to the screen check this and refuse, so the agent cannot answer its own question.
 */
object PublishSheetPending {
    private val waiting = java.util.concurrent.atomic.AtomicInteger()
    val active: Boolean get() = waiting.get() > 0
    internal fun enter() { waiting.incrementAndGet() }
    internal fun exit() { waiting.decrementAndGet() }
}

/**
 * Holds the one question on screen and hands its answer to the command that is waiting. Only a
 * person's tap on the sheet can answer [PublishConsentAnswer.ACCEPTED]; nothing the agent can run
 * reaches [respond].
 *
 * [canShow] says whether someone is looking at Senko right now. When nobody is, the answer is
 * NEEDS_USER at once, so a run from the background never waits on a sheet nobody will see.
 */
internal class PublishConsentCoordinator(
    private val canShow: () -> Boolean,
    private val timeoutMs: Long = 5 * 60_000L,
    /** How long a closing sheet takes to leave the screen. */
    private val settleMs: Long = 400L,
) {
    @Volatile private var closedAt = System.nanoTime() - 3_600_000_000_000L
    private val lock = Any()
    private val waiting = HashMap<String, CompletableDeferred<PublishConsentAnswer>>()
    private var showing: Pair<PublishConsentRequest, CompletableDeferred<PublishConsentAnswer>>? = null
    private val oneSheet = Mutex()
    private val shown = MutableStateFlow<PublishConsentRequest?>(null)
    val pending: StateFlow<PublishConsentRequest?> = shown

    suspend fun ask(request: PublishConsentRequest): PublishConsentAnswer {
        if (!canShow()) return PublishConsentAnswer.NEEDS_USER
        PublishSheetPending.enter()
        try { return answer(request) } finally { PublishSheetPending.exit() }
    }

    private suspend fun answer(request: PublishConsentRequest): PublishConsentAnswer {
        // A second ask for the same thing joins the first: one sheet, one answer for both.
        val shared = CompletableDeferred<PublishConsentAnswer>()
        val earlier = synchronized(lock) { waiting[request.key] ?: null.also { waiting[request.key] = shared } }
        if (earlier != null) return earlier.await()
        var answer = PublishConsentAnswer.CANCELLED
        try {
            answer = oneSheet.withLock { show(request) }
            return answer
        } finally {
            synchronized(lock) { waiting.remove(request.key) }
            shared.complete(answer)
        }
    }

    private suspend fun show(request: PublishConsentRequest): PublishConsentAnswer {
        // The sheet before this one has to be fully gone first, or a tap meant for it lands here.
        val sinceLast = (System.nanoTime() - closedAt) / 1_000_000
        if (sinceLast in 0 until settleMs) delay(settleMs - sinceLast)
        // Asked again: the person may have left while another sheet was up.
        if (!canShow()) return PublishConsentAnswer.NEEDS_USER
        val tapped = CompletableDeferred<PublishConsentAnswer>()
        synchronized(lock) { showing = request to tapped; shown.value = request }
        try {
            // A sheet left open is not a yes, and not a no either: nobody was there to say.
            return withTimeoutOrNull(timeoutMs) { tapped.await() } ?: PublishConsentAnswer.NEEDS_USER
        } finally {
            synchronized(lock) { if (showing?.second === tapped) { showing = null; shown.value = null } }
            closedAt = System.nanoTime()
        }
    }

    /** The person's tap. [id] ties it to the sheet it was made on, so a late tap cannot answer the next one. */
    fun respond(id: String, accepted: Boolean) {
        synchronized(lock) {
            val current = showing ?: return
            if (current.first.id != id) return
            showing = null
            shown.value = null
            current.second.complete(if (accepted) PublishConsentAnswer.ACCEPTED else PublishConsentAnswer.CANCELLED)
        }
    }

    /** The sheet went away without a tap: Senko was left, or locked. That is Cancel. */
    fun dismissShown() {
        synchronized(lock) {
            val current = showing ?: return
            showing = null
            shown.value = null
            current.second.complete(PublishConsentAnswer.CANCELLED)
        }
    }
}

/** The app's one coordinator, fed by every activity that composes [PublishConsentHost]. */
internal object PublishConsent {
    private val lock = Any()
    private val resumed = HashSet<Any>()
    private val resumedMain = HashSet<Any>()
    private val started = HashSet<Any>()
    private var proving = false

    /** Someone has a Senko screen in front of them and the app is not locked. */
    fun someoneThere(): Boolean = synchronized(lock) { resumed.isNotEmpty() } && !AppLock.locked.value

    /** The main window, where chats live, is the screen in front. */
    fun mainInFront(): Boolean = synchronized(lock) { resumedMain.isNotEmpty() }

    val coordinator = PublishConsentCoordinator(canShow = ::someoneThere)

    /**
     * Whether a tap on Publish has to be backed by the device's owner (fingerprint, face or screen
     * lock). With the app lock on it always is. It also is whenever the agent has, or ever had on
     * this install, a system shell through Shizuku: a shell can leave something behind that taps the screen later,
     * which no check made while the sheet is up can see. A tap cannot unlock the device.
     */
    fun needsProof(): Boolean {
        val shellNow = runCatching { OffloadPermissionManager.getLevel("shizuku_cli") != OffloadPermissionManager.PermissionLevel.NOT_ALLOWED }.getOrDefault(true) ||
            runCatching { ShizukuManager.snapshot.value.state == ShizukuManager.State.READY }.getOrDefault(false)
        // Remembered for good: a job the shell left running outlives the switch being turned off.
        if (shellNow) runCatching { OffloadPermissionManager.markShizukuGranted() }
        return AppLock.enabled.value || shellNow || runCatching { OffloadPermissionManager.shizukuEverGranted }.getOrDefault(true)
    }

    suspend fun ask(request: PublishConsentRequest, context: Context): PublishConsentAnswer {
        // Proof is needed and the device has no lock to give it: nobody can answer safely.
        if (needsProof() && !DeviceAuth.isAvailable(context)) return PublishConsentAnswer.NEEDS_SCREEN_LOCK
        return coordinator.ask(request)
    }

    fun hostChanged(host: Any, state: Lifecycle.State, main: Boolean) {
        val nobodyLeft = synchronized(lock) {
            val isResumed = state.isAtLeast(Lifecycle.State.RESUMED)
            if (isResumed) resumed.add(host) else resumed.remove(host)
            if (isResumed && main) resumedMain.add(host) else resumedMain.remove(host)
            if (state.isAtLeast(Lifecycle.State.STARTED)) started.add(host) else started.remove(host)
            started.isEmpty() && !proving
        }
        // Paused but still visible (split screen, a system dialog) keeps the sheet; gone does not.
        if (nobodyLeft) coordinator.dismissShown()
    }

    fun hostGone(host: Any) = hostChanged(host, Lifecycle.State.DESTROYED, main = false)

    /** The system's unlock prompt covers Senko for a moment; that is not the person leaving. */
    suspend fun prove(context: Context, title: String): Boolean {
        synchronized(lock) { proving = true }
        try {
            return DeviceAuth.authenticate(context, title)
        } finally {
            val nobodyLeft = synchronized(lock) { proving = false; started.isEmpty() }
            if (nobodyLeft) coordinator.dismissShown()
        }
    }
}

/**
 * Shows the publish sheet over whatever screen of this activity is up, like [com.usesenko.app.ui.chat.OffloadPermissionHost]
 * does for permission prompts. The command that asked waits on the IPC worker until the sheet is answered.
 */
@Composable
fun PublishConsentHost() {
    val owner = LocalLifecycleOwner.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val state by owner.lifecycle.currentStateFlow.collectAsState()
    val locked by AppLock.locked.collectAsState()
    val request by PublishConsent.coordinator.pending.collectAsState()

    DisposableEffect(owner) {
        val host = Any()
        val main = context.findActivity() is MainActivity
        val observer = LifecycleEventObserver { source, _ -> PublishConsent.hostChanged(host, source.lifecycle.currentState, main) }
        owner.lifecycle.addObserver(observer)
        PublishConsent.hostChanged(host, owner.lifecycle.currentState, main)
        onDispose {
            owner.lifecycle.removeObserver(observer)
            PublishConsent.hostGone(host)
        }
    }
    LaunchedEffect(locked) { if (locked) PublishConsent.coordinator.dismissShown() }

    val current = request ?: return
    if (!state.isAtLeast(Lifecycle.State.STARTED) || locked) return
    // A sheet per question, so a press begun on one cannot land on the next.
    key(current.id) {
        val title = stringResource(current.titleRes())
        SenkoTheme(darkTheme = senkoAppDarkTheme()) {
            PublishConsentSheet(current) { accepted ->
                if (!accepted || !PublishConsent.needsProof()) PublishConsent.coordinator.respond(current.id, accepted)
                else scope.launch {
                    // A failed or cancelled unlock leaves the sheet up; the person can try again or cancel.
                    if (PublishConsent.prove(context.findActivity() ?: context, title)) PublishConsent.coordinator.respond(current.id, true)
                }
            }
        }
    }
}

private fun Context.findActivity(): Activity? {
    var current: Context? = this
    while (current is ContextWrapper) {
        if (current is Activity) return current
        current = current.baseContext
    }
    return null
}

private fun PublishConsentRequest.titleRes(): Int = when (kind) {
    PublishConsentRequest.Kind.PUBLISH -> R.string.publish_sheet_title_publish
    PublishConsentRequest.Kind.REPLACE -> R.string.publish_sheet_title_replace
    PublishConsentRequest.Kind.DELETE -> R.string.publish_sheet_title_delete
}

/** How long a sheet's buttons stay off after it appears. */
private const val ARMING_MS = 700L

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun PublishConsentSheet(request: PublishConsentRequest, onAnswer: (Boolean) -> Unit) {
    val delete = request.kind == PublishConsentRequest.Kind.DELETE
    // When one sheet follows another, the second tap of a double tap would land on the new one's
    // Publish. The buttons wake up only after the person has had time to see what this sheet says.
    var armed by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { delay(ARMING_MS); armed = true }
    ModalBottomSheet(
        // Swipe, Back and a tap outside all mean Cancel.
        onDismissRequest = { onAnswer(false) },
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = MaterialTheme.colorScheme.background,
        modifier = Modifier.testTag("publish.sheet"),
    ) {
        // A tap that comes through another app's window drawn on top is dropped: an overlay must
        // not be able to dress Publish up as something else.
        val view = LocalView.current
        DisposableEffect(view) {
            view.filterTouchesWhenObscured = true
            onDispose { }
        }
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp).padding(bottom = 20.dp),
        ) {
            // Also hides other apps' overlay windows while the sheet shows (Android 12+).
            com.usesenko.app.ui.components.ObscuredTouchGuard.Guard()
            Text(
                stringResource(request.titleRes()),
                style = MaterialTheme.typography.titleLarge,
                modifier = Modifier.semantics { heading() },
            )
            Spacer(Modifier.height(16.dp))
            // In full, never clipped: the person is agreeing to exactly this name.
            Text(request.name, style = MaterialTheme.typography.titleMedium)
            request.url?.let {
                Spacer(Modifier.height(2.dp))
                Text(it.removePrefix("https://"), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.primary)
            }
            if (!delete) {
                request.folder?.let {
                    Spacer(Modifier.height(2.dp))
                    // Without characters that could hide or reorder part of the path.
                    Text(PublishPacker.visible(it), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                Spacer(Modifier.height(2.dp))
                Text(
                    pluralStringResource(R.plurals.publish_sheet_files, request.files, request.files) + " · " +
                        android.text.format.Formatter.formatShortFileSize(LocalContext.current, request.bytes),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            Spacer(Modifier.height(16.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(
                    if (delete) Icons.Outlined.DeleteOutline else Icons.Outlined.Public, contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(SenkoIconSize.control),
                )
                Spacer(Modifier.width(12.dp))
                Text(
                    stringResource(when (request.kind) {
                        PublishConsentRequest.Kind.PUBLISH -> R.string.publish_sheet_public_note
                        PublishConsentRequest.Kind.REPLACE -> R.string.publish_sheet_replace_note
                        PublishConsentRequest.Kind.DELETE -> R.string.publish_sheet_delete_note
                    }),
                    style = MaterialTheme.typography.bodyMedium,
                )
            }
            if (request.showsTerms && !delete) {
                Spacer(Modifier.height(16.dp))
                HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                Spacer(Modifier.height(16.dp))
                Text(stringResource(R.string.publish_sheet_terms_title), style = MaterialTheme.typography.labelLarge)
                Spacer(Modifier.height(6.dp))
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    for (line in listOf(
                        R.string.publish_sheet_terms_scams, R.string.publish_sheet_terms_malware,
                        R.string.publish_sheet_terms_impersonation, R.string.publish_sheet_terms_illegal,
                    )) Text(
                        "•  " + stringResource(line),
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
            Spacer(Modifier.height(24.dp))
            SenkoActionButton(
                stringResource(when (request.kind) {
                    PublishConsentRequest.Kind.PUBLISH -> R.string.publish_sheet_action_publish
                    PublishConsentRequest.Kind.REPLACE -> R.string.publish_sheet_action_replace
                    PublishConsentRequest.Kind.DELETE -> R.string.publish_sheet_action_delete
                }),
                if (delete) Icons.Outlined.DeleteOutline else Icons.Outlined.Publish, { onAnswer(true) },
                kind = if (delete) SenkoActionKind.Destructive else SenkoActionKind.Primary,
                enabled = armed, fillWidth = true, modifier = Modifier.fillMaxWidth().testTag("publish.accept"),
            )
            Spacer(Modifier.height(SenkoSpace.s8))
            SenkoActionButton(stringResource(R.string.cancel), Icons.Outlined.Close, { onAnswer(false) }, kind = SenkoActionKind.Secondary,
                enabled = armed, fillWidth = true, modifier = Modifier.fillMaxWidth().testTag("publish.cancel"))
        }
    }
}
