package com.usesenko.app.videos.ask

import androidx.annotation.MainThread
import com.usesenko.app.ui.editor.panel.EditorAskPanel
import java.util.UUID
import kotlinx.coroutines.CoroutineScope

/**
 * Ask Senko's panel on the open video project (phase 4 plan Task 8; iOS twin: VideosModel's askHost and askSession): the
 * project's [VideosEditorHost] and the chat session the shared panel shows. The lifecycle (close, drop, Done,
 * backgrounding, the bounded letting go) is [EditorAskPanel]'s, shared with Slides, Sheets and Photos; this adds the
 * project: one host per open project, another project drops it, and the host hears which chat its panel shows, so that
 * chat's senko-videos writes join the running message ([VideosEditorHost.messageHost]). Main thread.
 */
@MainThread
class VideosAskPanel(scope: CoroutineScope, stopBoundMs: Long = 10_000) : EditorAskPanel<VideosEditorHost>(scope, stopBoundMs) {
    /** The project the panel belongs to, if any. */
    val projectID: UUID? get() = host?.projectID

    /**
     * Shows the panel on the project [projectID]: the host and session it already has for that project, else new ones from
     * [make] (null when no project is open: nothing opens). [scope]: what the entry point is about (a context-bar or menu
     * target, VideosAsk.scope); null or the whole sequence is no chip. The chip follows it unless a message is running, whose
     * note keeps the chip it was sent with. Returns whether the panel opened.
     */
    fun open(projectID: UUID, scope: VideosAskScope?, make: () -> VideosEditorHost?): Boolean {
        val chip = scope?.takeUnless { it == VideosAskScope.Sequence }
        host?.takeIf { it.projectID == projectID && !processing }?.offered = chip
        if (reopen(chip != null) { it.projectID == projectID }) return true
        drop()
        val made = make() ?: return false
        made.offered = chip
        adopt(made, chip != null)
        val chat = session
        made.chatSessionID = { chat?.vm?.value?.currentSessionId }
        return true
    }

    /** VideosModel showed a new snapshot or playhead: the panel's context line and Undo follow it. */
    fun projectChanged() {
        host?.projectChanged()
    }
}
