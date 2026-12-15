package com.usesenko.app.decks.office

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The catalog-name table on Android (spec §6; S4 Tasks 4–5): every table key has its generated string, entries sharing a
 * command id keep their own names, a name the table doesn't know shows its English, and More Tools finds both words.
 * The words come from command-names.json here (the resources are the generated copy; the check keeps them current).
 * iOS twin: SlideCatalogNamesTests.swift.
 */
class SlideCatalogNamesTest {
    private val catalog = SlidesSharedCases.read("shared/core/decks/engine/controls.json")
    private val table = SlidesSharedCases.read("shared/decks/ui/command-names.json")

    private fun JSONArray.objects() = (0 until length()).map { getJSONObject(it) }

    /**
     * The table as slides_strings.py flattens it: English name (or option:<token>) → the [language]'s word; "en" gives the
     * English (an option's `en`, else the key).
     */
    private fun words(language: String): SlideCatalogWords {
        val map = HashMap<String, String>()
        fun pick(words: JSONObject, english: String) = if (language == "en") words.optString("en", english) else words.getString(language)
        table.getJSONArray("commands").objects().forEach { map[it.getString("en")] = pick(it, it.getString("en")) }
        for (section in listOf("groups", "fields")) table.optJSONObject(section)?.let { s -> s.keys().forEach { map[it] = pick(s.getJSONObject(it), it) } }
        table.optJSONObject("options")?.let { s -> s.keys().forEach { map["option:$it"] = pick(s.getJSONObject(it), it) } }
        table.optJSONObject("galleries")?.let { g -> g.keys().forEach { k -> g.getJSONObject(k).let { s -> s.keys().forEach { map[it] = pick(s.getJSONObject(it), it) } } } }
        return SlideCatalogWords { map[it] }
    }

    @Test fun everyTableKeyHasItsGeneratedString() {
        val keys = HashSet<String>()
        table.getJSONArray("commands").objects().forEach { keys += it.getString("en") }
        for (section in listOf("groups", "fields")) table.optJSONObject(section)?.keys()?.forEach { keys += it }
        assertTrue("missing: ${keys - SlideCatalogNameIds.ids.keys}", SlideCatalogNameIds.ids.keys.containsAll(keys))
    }

    @Test fun everyEntryIsNamedInTheLongAndCjkLanguages() {
        val rows = table.getJSONArray("commands").objects()
        val controls = catalog.getJSONArray("controls").objects()
        assertEquals("one row per catalog entry", controls.size, rows.size)
        for (language in listOf("de", "ru", "ja")) {
            val entries = SlideMoreTools.entries(catalog, words(language))
            rows.zip(entries).forEach { (row, entry) ->
                assertEquals(row.getString("command"), entry.command)
                assertEquals("$language: ${entry.command} ${entry.english}", row.getString(language), entry.label)
            }
        }
    }

    /** Review Focus 1: `shape.fill` has six catalog entries; each keeps its own name. */
    @Test fun repeatedCommandIdsKeepTheirOwnNames() {
        val fills = SlideMoreTools.entriesFor("shape.fill", catalog, words("de"))
        assertEquals(6, fills.size)
        assertEquals(6, fills.map { it.label }.toSet().size)
        assertEquals(setOf("Solid fill", "Fill transparency", "No fill", "Gradient fill", "Pattern fill", "Reset fill"), fills.map { it.english }.toSet())
    }

    /** Review Focus 2: a name the table doesn't know shows its English; no table shows the catalog as it is. */
    @Test fun anUnknownNameShowsItsEnglish() {
        assertEquals("A Brand New Command", words("de").word("A Brand New Command"))
        assertEquals("", words("de").word(""))
        assertEquals("Cut", SlideCatalogWords.ENGLISH.word("Cut"))
        assertEquals("Cut", SlideMoreTools.label(JSONObject().put("id", "edit.cut").put("label", "Cut")))
    }

    /** Ruling 7: the shown name, the shown group and the English name all find the tool. */
    @Test fun searchFindsTheShownAndTheEnglishName() {
        val german = words("de")
        fun found(search: String) = SlideMoreTools.sections(catalog, search, german).flatMap { it.second }.any { it.command == "edit.cut" }
        assertTrue(found(german.word("Cut")))
        assertTrue(found("Cut"))
        assertTrue(found(german.word("Clipboard")))
    }

    @Test fun everyOptionAndGalleryKeyHasItsGeneratedString() {
        val keys = HashSet<String>()
        table.getJSONObject("options").keys().forEach { keys += "option:$it" }
        table.getJSONObject("galleries").let { g -> g.keys().forEach { k -> keys += g.getJSONObject(k).keys().asSequence() } }
        assertTrue("missing: ${keys - SlideCatalogNameIds.ids.keys}", SlideCatalogNameIds.ids.keys.containsAll(keys))
        val options = catalog.getJSONArray("controls").objects().flatMap { c -> c.getJSONArray("fields").objects() }
            .flatMap { f -> f.optJSONArray("options")?.let { a -> (0 until a.length()).map { a.get(it).toString() } } ?: emptyList() }.toSet()
        assertTrue("options not in the table: ${options.filter { "option:$it" !in keys }}", options.all { "option:$it" in keys })
    }

    /** Review Focus 2 for options. */
    @Test fun anUnknownOptionIsSpelledOut() {
        assertEquals("No Such Token", words("de").option("noSuchToken"))
        assertEquals("Single", words("en").option("sng"))
    }

    /** Every effect option the export recorded is in the table, and reads naturally in English. */
    @Test fun everyEffectOptionIsNamed() {
        val effects = table.getJSONArray("effectOptions").let { a -> (0 until a.length()).map { a.getString(it) } }
        assertTrue(effects.containsAll(listOf("horzIn", "lb", "circleIn", "clockwise")))
        assertTrue("missing: ${effects.filter { "option:$it" !in SlideCatalogNameIds.ids }}", effects.all { "option:$it" in SlideCatalogNameIds.ids })
        assertEquals("Horizontal In", words("en").option("horzIn"))
    }

    /** The "Cut" transition has its own word (de "Schnitt"); the clipboard's Cut keeps its own. */
    @Test fun theCutTransitionIsNotTheClipboardsCut() {
        val german = words("de")
        val transition = table.getJSONObject("galleries").getJSONObject("transitions").getJSONObject("Cut (transition)").getString("de")
        assertEquals("Schnitt", transition)
        assertEquals(transition, german.word("Cut", "transition"))
        assertEquals(german.word("Cut"), table.getJSONArray("commands").objects().first { it.getString("command") == "edit.cut" }.getString("de"))
        assertEquals(german.word("Fade"), german.word("Fade", "transition"))
        val catalog = JSONObject().put("galleries", JSONObject().put("transitions", JSONArray().put(JSONObject().put("id", "cut").put("label", "Cut").put("category", "Subtle"))))
        assertEquals("Schnitt", SlideGallery.tiles(SlideGallery.TRANSITIONS, catalog, german).single().label)
        assertEquals("Cut", SlideGallery.tiles(SlideGallery.TRANSITIONS, catalog).single().label)
        assertEquals("Cut", words("en").word("Cut", "transition"))
    }

    @Test fun aTokenIsSpelledOutAsOnIos() {
        assertEquals("Bent Connector3", SlideCatalogWords.spelled("bentConnector3"))
        assertEquals("After Previous", SlideCatalogWords.spelled("afterPrevious"))
        assertEquals("35mm Slides", SlideCatalogWords.spelled("35mm Slides"))
    }
}
