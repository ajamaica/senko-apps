package com.usesenko.app.ui.settings.backup

/** Text pieces of the restore result that are not plain resource lookups. */
internal object BackupReportLines {
    /** At most this many names are listed; the rest are counted. */
    const val MAX_NAMES = 10

    /** [names] joined with [separator], the first [MAX_NAMES] only, then [more] (the list and how many more). */
    fun names(names: List<String>, separator: String, more: (String, Int) -> String): String {
        val shown = names.take(MAX_NAMES).joinToString(separator)
        return if (names.size > MAX_NAMES) more(shown, names.size - MAX_NAMES) else shown
    }
}
