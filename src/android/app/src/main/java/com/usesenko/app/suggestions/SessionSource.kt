package com.usesenko.app.suggestions

/** Values of `ChatSessionEntity.source` that mark a chat Senko started on its own. */
object SessionSource {
    const val NUDGE = "nudge"
    const val SCHEDULED = "scheduled"
    const val AUTOMATION = "automation"

    fun isProactive(source: String?): Boolean =
        source == NUDGE || source == AUTOMATION || source == SCHEDULED
}
