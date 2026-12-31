package com.usesenko.app.browser

/** Serializes UI callbacks and coroutine drains while retaining a bounded event history. */
class InterceptedDialogQueue(private val maxEvents: Int = DEFAULT_MAX_EVENTS) {
    companion object { const val DEFAULT_MAX_EVENTS = 20 }
    data class Event(val kind: String, val message: String, val defaultText: String?, val pageURL: String?, val defaultResponse: String)
    private val events = ArrayList<Event>()
    private var dropped = 0

    @Synchronized
    fun record(kind: String, message: String, defaultText: String?, pageURL: String?, defaultResponse: String) {
        if (events.size >= maxEvents) {
            events.removeAt(0)
            dropped++
        }
        events.add(Event(kind, message, defaultText, pageURL, defaultResponse))
    }

    @Synchronized
    fun clear() {
        events.clear()
        dropped = 0
    }

    val size: Int get() = synchronized(this) { events.size }

    @Synchronized
    fun drainReport(): String? {
        if (events.isEmpty()) return null
        val report = buildString {
            val count = if (events.size == 1) "a dialog" else "${events.size} dialogs"
            append("[Browser Dialog Intercepted] The page tried to show $count, which was NOT shown to the user — this is headless automation and cannot wait for human input. The page was given the default response shown below and continued running.\n")
            for (event in events) {
                append("- ${event.kind}(): \"${event.message}\"")
                if (!event.defaultText.isNullOrEmpty()) append(" [default text: \"${event.defaultText}\"]")
                if (event.pageURL != null) append(" on ${event.pageURL}")
                append(" — page received `${event.defaultResponse}`\n")
            }
            if (dropped > 0) {
                val noun = if (dropped == 1) "dialog" else "dialogs"
                append("- ($dropped earlier $noun dropped; only the most recent $maxEvents are kept)\n")
            }
            append("If you need a different outcome, use execute_js to drive the page's DOM/JS state directly instead of relying on native dialogs (for example override window.confirm before triggering the action).\n\n[Original tool result below]\n\n")
        }
        clear()
        return report
    }
}
