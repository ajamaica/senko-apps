package com.usesenko.app.decks

import com.usesenko.app.R
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

/**
 * The engine boundary's failure messages at display time (S4 Task 4 fix round 2): a known message shows in German from
 * values-de/strings_decks.xml, a `stale_revision: ` code is dropped, and unknown text shows as it is. iOS twin:
 * SlidesMessagesTests.swift.
 */
class SlidesMessagesTest {
    /** The module's values-de/strings_decks.xml, found from the working directory. */
    private val german: Map<String, String> by lazy {
        var dir: File? = File("").absoluteFile
        while (dir != null) {
            for (candidate in listOf("src/main", "app/src/main", "src/android/app/src/main").map { File(dir, "$it/res/values-de/strings_decks.xml") }) {
                if (candidate.isFile) {
                    return@lazy Regex("""<string name="(\w+)"[^>]*>([^<]*)</string>""").findAll(candidate.readText())
                        .associate { it.groupValues[1] to it.groupValues[2].replace("\\'", "'") }
                }
            }
            dir = dir.parentFile
        }
        throw AssertionError("values-de/strings_decks.xml not found above ${File("").absolutePath}")
    }
    private val names: Map<Int, String> by lazy { R.string::class.java.fields.associate { it.getInt(null) to it.name } }
    private fun inGerman(text: String) = SlidesMessages.shown(text) { id -> german.getValue(names.getValue(id)) }

    @Test fun aKnownMessageShowsInGerman() {
        assertEquals("Öffne zuerst eine Präsentation.", inGerman("Open a presentation first."))
        assertEquals("Die Präsentation wurde geschlossen.", inGerman("Presentation closed."))
    }

    @Test fun aStaleRevisionCodeIsDropped() {
        assertEquals("Diese Folien wurden geändert. Öffne den Texteditor erneut.",
            inGerman("stale_revision: These slides changed. Reopen the text editor."))
    }

    @Test fun unknownTextShowsAsItIs() {
        assertEquals("shape 7 has no text frame", inGerman("shape 7 has no text frame"))
        assertEquals("", inGerman(""))
    }
}
