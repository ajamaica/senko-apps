package com.usesenko.app.ui.chat

import android.util.Log
import com.usesenko.app.data.FileMentionIndex
import com.usesenko.app.ui.chat.core.MentionMenuMachine

// Glue between the composer's @-file picker flows and the pure
// MentionMenuMachine (iOS AIChatViewModel mention*).

/**
 * Open, refresh or close the picker for the composer's [text] and [caret].
 * The slash menu wins: while it is open the picker stays closed.
 */
internal fun ChatViewModel.updateMentionMenuState(text: String, caret: Int) {
    if (_showSlashMenu.value) return dismissMentionMenu()
    val anchor = MentionMenuMachine.anchorAt(text, caret)
    if (anchor == MentionMenuMachine.NO_ANCHOR) return dismissMentionMenu()

    val filter = MentionMenuMachine.filterAt(text, anchor, caret)
    _mentionAnchor.value = anchor
    _mentionFilter.value = filter
    if (_showMentionMenu.value) {
        // The list for the new filter arrives asynchronously; only repair a
        // missing highlight here, the picker clamps it when the list lands.
        if (_mentionSelectedIndex.value < 0) _mentionSelectedIndex.value = 0
        return
    }

    _showMentionMenu.value = true
    // Row 0 pre-selected so a hardware Return commits the top match.
    _mentionSelectedIndex.value = 0
    val scanSession = realSessionId.ifEmpty { sessionId }
    if (scanSession.isNotEmpty()) fileMentionIndex.refreshIfNeeded(scanSession)
    Log.i(ChatViewModel.TAG, "mention menu open anchor=$anchor filter=\"$filter\"")
}

/** Close the picker and reset its state; a no-op when it is already closed. */
internal fun ChatViewModel.dismissMentionMenu() {
    if (!_showMentionMenu.value) return
    _showMentionMenu.value = false
    _mentionFilter.value = ""
    _mentionAnchor.value = MentionMenuMachine.NO_ANCHOR
    _mentionSelectedIndex.value = -1
}

/** Hardware Up: previous row, wrapping to the last. */
internal fun ChatViewModel.mentionMenuUp() {
    MentionMenuMachine.highlightUp(_mentionSelectedIndex.value, mentionEntries.value.size)
        ?.let { _mentionSelectedIndex.value = it }
}

/** Hardware Down: next row, wrapping to the first. */
internal fun ChatViewModel.mentionMenuDown() {
    MentionMenuMachine.highlightDown(_mentionSelectedIndex.value, mentionEntries.value.size)
        ?.let { _mentionSelectedIndex.value = it }
}

/**
 * Return pressed: insert the highlighted match (or the top one). Null when
 * there are no matches, so the caller falls through to send-on-enter.
 */
internal fun ChatViewModel.executeSelectedMention(currentText: String, currentCaret: Int): Pair<String, Int>? {
    val entries = mentionEntries.value
    if (entries.isEmpty()) return null
    val row = MentionMenuMachine.rowToCommit(_mentionSelectedIndex.value, entries.size)
    return selectMention(entries[row], currentText, currentCaret)
}

/**
 * Replace the active `@token` with `@<linuxPath> ` and return the new text
 * and caret (after the space), as iOS selectMention sets inputText and
 * pendingCaret together. The picker closes BEFORE the caller writes the text
 * back, so the resulting text-change callback cannot reopen it. Without an
 * active token the input comes back unchanged.
 */
internal fun ChatViewModel.selectMention(
    entry: FileMentionIndex.Entry,
    currentText: String,
    currentCaret: Int,
): Pair<String, Int> {
    val anchor = _mentionAnchor.value
    // Closed first, also when the anchor turns out stale: the caller's text write must not reopen it.
    dismissMentionMenu()
    return MentionMenuMachine.insertPath(currentText, anchor, entry.linuxPath) ?: (currentText to currentCaret)
}
