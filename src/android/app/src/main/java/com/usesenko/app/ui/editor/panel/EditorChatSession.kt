package com.usesenko.app.ui.editor.panel

import android.content.Context
import androidx.annotation.MainThread
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.chat.EditorAttachMode
import com.usesenko.app.ui.chat.attach
import com.usesenko.app.ui.chat.detach
import com.usesenko.app.ui.chat.dropHeldHandOff
import com.usesenko.app.ui.chat.editorHost
import com.usesenko.app.ui.editor.host.ChatEditorHost
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.navigation.newDraftSessionId
import java.lang.ref.WeakReference
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

/**
 * The Ask Senko panel's hold on a document's chat (iOS twin: EditorChatSession). [open] attaches the editor to the
 * document's one chat ViewModel; [close] detaches it, which stops a running reply (the editor's message ends STOPPED).
 * The app going to the background closes it too ([closeOnAppBackground]; spec §4.2: stop). Opening and closing never creates a
 * session row or changes the active chat: a row appears only on the first send (or a model pick, R10), and a draft
 * nobody sent from is dropped from the store on close. Main thread only. The editor owns the session; the panel shows it.
 * With [mode] [EditorAttachMode.TOOLS_ONLY] (a chat-opened browser) the chat stays a normal chat: [close] detaches
 * without stopping its reply and never drops it from the store.
 */
@MainThread
class EditorChatSession(
    val ref: DocumentRef,
    host: ChatEditorHost,
    /** How [open] attaches the editor. */
    val mode: EditorAttachMode = EditorAttachMode.EMBEDDED,
    /**
     * The editor keeps its pane on screen across a trip to the background (Code): a background close then keeps an
     * unsent draft's ViewModel (the composer) and a held hand-off, and the editor lets go of them with [release] when it
     * closes. False (the five other editors, whose panel closes): today's behaviour.
     */
    private val keepsChatOnBackground: Boolean = false,
) {
    /** Weak: the editor is usually the host and owns this session. */
    private val host = WeakReference(host)

    private val _vm = MutableStateFlow<ChatViewModel?>(null)

    /** The chat after the first [open]. It stays after [close] (detached) so the panel can finish disappearing. */
    val vm: StateFlow<ChatViewModel?> = _vm

    private val _isOpen = MutableStateFlow(false)

    /** Between [open] and [close]. */
    val isOpen: StateFlow<Boolean> = _isOpen

    private val _closes = MutableStateFlow(0)

    /**
     * Counts the closes of an open session, or of an [open] still loading. The panel calls its onClose when this
     * grows, so the editor takes the panel away even when the close came before the chat was attached.
     */
    val closes: StateFlow<Int> = _closes

    /** Bumped by every [open] that loads and every [close]: the latest call wins. */
    private var generation = 0

    /** The generation of the [open] still loading, if any. */
    private var pendingOpen: Int? = null

    /** The draft id this session uses while the document has no chat row yet, so a reopen finds the same draft. */
    private var draftId: String? = null

    /** The document's newest chat, else this session's draft id (the row is created on the first send). */
    suspend fun resolveSessionId(context: Context): String =
        ChatViewModelStore.documentSessionId(context, ref) ?: draftId ?: newDraftSessionId().also { draftId = it }

    /**
     * Loads the chat with [load] and attaches the editor to it. Does nothing while open. A later [open] or [close]
     * during the load supersedes this one (latest call wins).
     */
    suspend fun open(load: suspend () -> ChatViewModel) {
        if (_isOpen.value || host.get() == null) return
        val mine = ++generation
        pendingOpen = mine
        val vm = try {
            load()
        } finally {
            // A load cancelled with its panel (disposed mid-load) leaves nothing pending, so a later close isn't a close.
            if (pendingOpen == mine) pendingOpen = null
        }
        if (mine != generation) return
        open(vm)
    }

    /** Attaches the editor to [vm]. Does nothing while open, or once the editor is gone. */
    fun open(vm: ChatViewModel) {
        if (_isOpen.value) return
        val host = host.get() ?: return
        generation++
        pendingOpen = null
        vm.attach(host, mode)
        _vm.value = vm
        _isOpen.value = true
    }

    /**
     * Detaches the editor from the chat (stopping its reply only when embedded), or cancels an [open] still loading.
     * Idempotent. [background]: the app went to the background ([closeOnAppBackground]).
     */
    fun close(background: Boolean = false) {
        val cancelsLoad = pendingOpen != null
        pendingOpen = null
        generation++
        if (_isOpen.value) {
            _isOpen.value = false
            val keep = background && keepsChatOnBackground
            _vm.value?.let { vm ->
                // Only our own attachment: another editor may hold this chat since.
                val attached = vm.editorHost
                if (attached == null || attached === host.get()) vm.detach(dropHandOff = !keep)
                // A tools-only chat is someone else's (the chat that opened the browser): never drop it.
                if (!keep && mode == EditorAttachMode.EMBEDDED) releaseUnsentDraft(vm)
            }
        } else if (!cancelsLoad) {
            return
        }
        _closes.value += 1
    }

    /**
     * Closes when [processLifecycle] (the app's, `ProcessLifecycleOwner`) stops: the app went to the background (iOS:
     * didEnterBackground). The editor activity stopping alone doesn't close it, since the panel's own camera, file and
     * photo pickers and a tapped link's browser stop it too; nor does a rotation, which the process lifecycle doesn't
     * report. Returns the unbind.
     */
    fun closeOnAppBackground(processLifecycle: Lifecycle): () -> Unit {
        val lifecycle = processLifecycle
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP) close(background = true)
        }
        lifecycle.addObserver(observer)
        return { lifecycle.removeObserver(observer) }
    }

    /**
     * The editor closed for good (after [close]): what a background close kept for it goes, a held hand-off and an
     * unsent draft's ViewModel. Does nothing while open.
     */
    fun release() {
        if (_isOpen.value) return
        val vm = _vm.value ?: return
        if (vm.editorHost == null || vm.editorHost === host.get()) vm.dropHeldHandOff()
        releaseUnsentDraft(vm)
    }

    /** A draft nobody sent from (no row) leaves the store, so editors opened and closed don't pile up ViewModels. */
    internal fun releaseUnsentDraft(vm: ChatViewModel) {
        val draft = draftId ?: return
        if (vm.sessionId != draft || vm.realSessionId.isNotEmpty() || vm.isStreaming.value) return
        ChatViewModelStore.release(draft)
        draftId = null
    }
}
