package com.usesenko.app.browser

import android.os.SystemClock

/** How long after Senko's last action on a tab its links are still Senko's. A checkout often redirects on a timer. */
private const val AGENT_LINK_WINDOW_MS = 15_000L

/** Whether a link on a tab is Senko's rather than the person's, from when Senko last used it. */
internal fun agentDriven(running: Boolean, sinceEndedMs: Long?, touchedSince: Boolean): Boolean =
    running || (sinceEndedMs != null && !touchedSince && sinceEndedMs < AGENT_LINK_WINDOW_MS)

/** A tab that is gone counts as Senko's. */
internal fun isAgentDriven(activity: BrowserAgentActivity?): Boolean = activity?.driven ?: true

/**
 * When Senko last used one tab. Kept apart from the tab's `inUse`, which drives the busy overlay and ends as soon as a
 * click or a typed line returns, before the page has reacted to it. Senko clicks and types with page scripts, never with
 * touch events, so a touch on the page is the person's.
 */
class BrowserAgentActivity(private val now: () -> Long = SystemClock::elapsedRealtime) {
    private var running = 0
    private var endedAt: Long? = null
    private var touched = false

    @Synchronized fun started() { running++ }

    @Synchronized fun ended() {
        running = (running - 1).coerceAtLeast(0)
        acted()
    }

    /** An action over as soon as it is made (a load, a reload, going back). */
    @Synchronized fun acted() {
        endedAt = now()
        touched = false
    }

    /** This tab is a popup of the tab [opener] tells of (null: gone): opened by Senko, its links are Senko's too. */
    fun openedFrom(opener: BrowserAgentActivity?) { if (isAgentDriven(opener)) acted() }

    @Synchronized fun personTouched() { touched = true }

    val driven: Boolean
        @Synchronized get() = agentDriven(running > 0, endedAt?.let { now() - it }, touched)
}
