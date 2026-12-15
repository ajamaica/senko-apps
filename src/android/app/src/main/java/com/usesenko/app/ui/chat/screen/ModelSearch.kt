package com.usesenko.app.ui.chat.screen

/** The model picker's search rule. */
internal object ModelSearch {

    /**
     * True when [query] is empty, is found in [text] ignoring case, or has all its characters in
     * [text] in order, also ignoring case.
     */
    fun matches(text: String, query: String): Boolean =
        query.isEmpty() || text.contains(query, ignoreCase = true) || isSubsequence(query, text)

    private fun isSubsequence(query: String, text: String): Boolean {
        var found = 0
        for (char in text) {
            if (char.equals(query[found], ignoreCase = true) && ++found == query.length) return true
        }
        return false
    }
}
