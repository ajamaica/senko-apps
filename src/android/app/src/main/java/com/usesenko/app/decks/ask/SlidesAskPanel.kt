package com.usesenko.app.decks.ask

import androidx.annotation.MainThread
import com.usesenko.app.ui.editor.panel.EditorAskPanel
import kotlinx.coroutines.CoroutineScope

/**
 * Ask Senko's panel on the open deck (phase 3 plan Task 8; iOS twin: DeckModel's askHost and askSession): the deck's
 * [SlidesEditorHost] and the chat session the shared panel shows. DeckModel owns one; DeckScreen hosts the panel while
 * [isOpen]. The lifecycle (close, drop, Done, backgrounding, the bounded letting go) is [EditorAskPanel]'s, shared with
 * Sheets; this adds the deck: one host per open deck, and another deck drops it. Main thread.
 */
@MainThread
class SlidesAskPanel(scope: CoroutineScope, stopBoundMs: Long = 10_000) : EditorAskPanel<SlidesEditorHost>(scope, stopBoundMs) {
    /** The deck the panel belongs to, if any. */
    val projectID: String? get() = host?.projectID

    /**
     * Shows the panel on the deck [projectID]: the host and session it already has for that deck, else new ones from
     * [make] (null when no deck is open: nothing opens). The chip follows [withSelection] unless a message is running,
     * whose note keeps the chip it was sent with. Returns whether the panel opened.
     */
    fun open(projectID: String, withSelection: Boolean, make: () -> SlidesEditorHost?): Boolean {
        if (reopen(withSelection) { it.projectID == projectID }) return true
        drop()
        val made = make() ?: return false
        adopt(made, withSelection)
        return true
    }

    /** DeckModel published a new state or title: the panel's context line and Undo follow it. */
    fun deckChanged() {
        host?.deckChanged()
    }
}
