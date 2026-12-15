package com.usesenko.app.suggestions

import java.net.URLEncoder

/** The deep link a suggestion notification opens. */
object SuggestionLink {
    /** Absent values are omitted; values are percent-encoded. `at` is the suggestion's fire time in epoch milliseconds. */
    fun uri(suggestion: PlannedSuggestion): String {
        val parts = listOfNotNull(
            "kind" to suggestion.kind.raw,
            suggestion.taskId?.let { "task" to it },
            suggestion.sessionId?.let { "session" to it },
            "at" to suggestion.fireAt.toString(),
        )
        return "senko://action/suggestion?" + parts.joinToString("&") { (k, v) -> "$k=${encode(v)}" }
    }

    private fun encode(value: String): String = URLEncoder.encode(value, "UTF-8").replace("+", "%20")
}
