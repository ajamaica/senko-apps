package com.usesenko.app.suggestions

object SuggestionOptIn {
    const val CARD_DISMISSED_KEY = "card-dismissed-v1"

    /** The Home card shows once the person has some history, until they answer it either way. */
    fun showsCard(sessionCount: Int, enabled: Boolean, dismissed: Boolean): Boolean =
        sessionCount >= 3 && !enabled && !dismissed

    /** What "Turn on" does about notification access; suggestions are turned on whatever it is. */
    enum class PermissionStep { NONE, ASK, OPEN_SETTINGS }

    /**
     * Asks only when access has never been asked for; opens the app's notification settings only when it was
     * already denied before this tap (a declined prompt, permanently or once, or notifications switched off).
     * [canAsk]: the runtime permission exists (API 33+) and is not granted. [askedBefore]: this app has asked for
     * it. [rationale]: the system would explain it again, which it does only after a decline.
     */
    fun permissionStep(notificationsOn: Boolean, canAsk: Boolean, askedBefore: Boolean, rationale: Boolean): PermissionStep =
        when {
            notificationsOn -> PermissionStep.NONE
            canAsk && !askedBefore && !rationale -> PermissionStep.ASK
            else -> PermissionStep.OPEN_SETTINGS
        }
}
