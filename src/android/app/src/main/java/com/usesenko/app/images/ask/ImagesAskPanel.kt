package com.usesenko.app.images.ask

import androidx.annotation.MainThread
import com.usesenko.app.ui.editor.panel.EditorAskPanel
import java.util.UUID
import kotlinx.coroutines.CoroutineScope

/**
 * Ask Senko's panel on the open image (phase 4 plan Task 6; iOS twin: ImagesEditorModel's askHost and askSession): the
 * image's [ImagesEditorHost] and the chat session the shared panel shows. The lifecycle (close, drop, Done, backgrounding,
 * the bounded letting go) is [EditorAskPanel]'s, shared with Slides and Sheets; this adds the image: one host per open
 * image, another image drops it, and the host hears which chat its panel shows, so that chat's senko-images writes join
 * the running message ([ImagesEditorHost.messageHost]). Main thread.
 */
@MainThread
class ImagesAskPanel(scope: CoroutineScope, stopBoundMs: Long = 10_000) : EditorAskPanel<ImagesEditorHost>(scope, stopBoundMs) {
    /** The image the panel belongs to, if any. */
    val projectID: UUID? get() = host?.projectID

    /**
     * Shows the panel on the image [projectID]: the host and session it already has for that image, else new ones from
     * [make] (null when no image is open: nothing opens). The chip follows [withSelection] unless a message is running,
     * whose note keeps the chip it was sent with. Returns whether the panel opened.
     */
    fun open(projectID: UUID, withSelection: Boolean, make: () -> ImagesEditorHost?): Boolean {
        if (reopen(withSelection) { it.projectID == projectID }) return true
        drop()
        val made = make() ?: return false
        adopt(made, withSelection)
        val chat = session
        made.chatSessionID = { chat?.vm?.value?.currentSessionId }
        return true
    }

    /** ImagesModel published a new state: the panel's context line and Undo follow it. */
    fun imageChanged() {
        host?.imageChanged()
    }
}
