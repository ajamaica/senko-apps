package com.usesenko.app.browser

/**
 * Whether a script Senko wrote (`execute_js`) ran on the page a tab shows: it can go on clicking or reading there until
 * the page is left, long after the action returned. Main thread.
 */
internal class AgentScriptMark {
    var isSet = false
        private set
    /** Another page has been asked for since the script ran. */
    private var leaving = false

    fun scriptRan() {
        isSet = true
        leaving = false
    }

    fun pageStarted() { leaving = true }

    /** Another document is shown. The report can come late, after a script ran on that very page: then the mark stays. */
    fun pageCommitted() {
        if (leaving) isSet = false
        leaving = false
    }
}
