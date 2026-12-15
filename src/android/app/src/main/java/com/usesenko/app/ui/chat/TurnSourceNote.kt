package com.usesenko.app.ui.chat

/**
 * A hidden `<system-reminder>` prepended to one user turn (senko-wait resumes). The bubble shows only the
 * visible text; the stored row and the model see the note, and reload strips it (stripSystemReminders).
 */
internal object TurnSourceNote {
    fun persisted(note: String?, text: String): String = if (note.isNullOrEmpty()) text else "$note\n$text"
    fun model(note: String?, body: String): String = if (note.isNullOrEmpty()) body else "$note\n\n$body"
}
