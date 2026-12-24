package com.usesenko.app.decks.office

import org.json.JSONObject
import java.util.Locale

/**
 * More Tools' index of the catalog (spec §4.4). Rows show the catalog-name table's words ([SlideCatalogWords], English by
 * default for the pure callers); search matches the shown name, the shown group and the English name. iOS twin
 * SlideMoreTools.swift.
 */
object SlideMoreTools {
    /** [english] is the catalog's own label, which search also matches. */
    data class Entry(val index: Int, val command: String, val label: String, val group: String, val english: String = label) {
        val testTag: String get() = "slides.moretools.$index"
    }

    fun entries(catalog: JSONObject?, words: SlideCatalogWords = SlideCatalogWords.ENGLISH): List<Entry> {
        val controls = catalog?.optJSONArray("controls") ?: return emptyList()
        return (0 until controls.length()).map { i ->
            val control = controls.opt(i) as? JSONObject ?: return@map Entry(i, "", "", "")
            Entry(i, control.text("id"), label(control, words), control.text("group"), control.text("label"))
        }
    }

    /** The words a row shows: the entry's own label in [words]' language (entries sharing a command id keep theirs). */
    fun label(control: JSONObject, words: SlideCatalogWords = SlideCatalogWords.ENGLISH): String = words.word(control.text("label"))

    /** Strict typed read: a non-string (number, boolean, null) is "", never coerced. */
    private fun JSONObject.text(key: String): String = opt(key) as? String ?: ""

    fun sections(catalog: JSONObject?, search: String, words: SlideCatalogWords = SlideCatalogWords.ENGLISH): List<Pair<String, List<Entry>>> {
        // Case-folded in the user's locale (iOS: localizedCaseInsensitiveContains; the folding may differ, S4 revisits).
        val locale = Locale.getDefault()
        val query = search.trim().lowercase(locale)
        // A blank (non-object) entry keeps its index in `entries` but gets no row and no empty-name section.
        return entries(catalog, words)
            .filter {
                it.command.isNotEmpty() &&
                    (query.isEmpty() || "${it.label} ${words.word(it.group)} ${it.english}".lowercase(locale).contains(query))
            }
            .groupBy { it.group }   // LinkedHashMap: groups in order of first appearance
            .map { (group, entries) -> group to entries }
    }

    /** The list position of [group]'s header in [sections] (one header per section, then its rows), or null if absent. */
    fun headerIndex(sections: List<Pair<String, List<Entry>>>, group: String): Int? {
        var index = 0
        for ((name, entries) in sections) {
            if (name == group) return index
            index += 1 + entries.size
        }
        return null
    }

    /**
     * More Tools' one chance to open on the asking group: the first time the catalog is there ([catalogReady]) and the
     * screen hasn't had its chance yet ([scrolled] false), it jumps to the group's header ([headerIndex], null when a
     * restored search hides the group) and the chance is spent either way, so a later search that reveals the group
     * never jumps. Returns the index to scroll to (or null) and the new `scrolled`.
     */
    fun firstJump(scrolled: Boolean, catalogReady: Boolean, headerIndex: () -> Int?): Pair<Int?, Boolean> = when {
        scrolled -> null to true
        !catalogReady -> null to false
        else -> headerIndex() to true
    }

    fun entriesFor(command: String, catalog: JSONObject?, words: SlideCatalogWords = SlideCatalogWords.ENGLISH): List<Entry> =
        entries(catalog, words).filter { it.command == command }

    /** The entries of every command in [commands], in catalog order (an `entries` tool's menu: SmartArt's eleven, the guides' four). */
    fun entriesFor(commands: List<String>, catalog: JSONObject?, words: SlideCatalogWords = SlideCatalogWords.ENGLISH): List<Entry> =
        entries(catalog, words).filter { it.command in commands }

    fun control(entry: Entry, catalog: JSONObject?): JSONObject? = catalog?.optJSONArray("controls")?.optJSONObject(entry.index)

    /** No fields: runs at once with its preset params; any field opens its form. */
    fun needsForm(control: JSONObject): Boolean = (control.optJSONArray("fields")?.length() ?: 0) > 0
}
