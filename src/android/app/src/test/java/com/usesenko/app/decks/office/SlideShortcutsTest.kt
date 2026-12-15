package com.usesenko.app.decks.office

import com.usesenko.app.office.core.OfficeShortcuts
import com.usesenko.app.office.core.OfficeShortcuts.SlideCommand
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The Slides shortcut table, its matching, what each command does and which deliveries run, against src/shared/decks/ui/shortcuts.json. iOS twin: SlideShortcutsTests. */
class SlideShortcutsTest {
    private val root by lazy { SlidesSharedCases.read("shared/decks/ui/shortcuts.json") }
    private fun JSONArray.objects() = List(length()) { getJSONObject(it) }
    private fun JSONArray.strings() = List(length()) { getString(it) }
    private fun modifiers(a: JSONArray) = a.strings().map { m -> OfficeShortcuts.Modifier.entries.single { it.value == m } }.toSet()

    @Test fun tableMatchesTheSharedFile() {
        val expected = root.getJSONArray("shortcuts").objects().map { s ->
            OfficeShortcuts.SlideShortcut(
                command = SlideCommand.entries.single { it.value == s.getString("command") },
                title = s.getString("title"),
                group = OfficeShortcuts.SlideGroup.entries.single { it.value == s.getString("group") },
                keys = s.getJSONArray("keys").objects().map { k ->
                    OfficeShortcuts.Key(
                        key = k.getString("key"),
                        modifiers = modifiers(k.getJSONArray("modifiers")),
                        hidden = k.optBoolean("hidden", false),
                        platforms = (k.optJSONArray("platforms")?.strings() ?: listOf("ios", "android")).toSet(),
                    )
                },
            )
        }
        assertEquals(expected.size, OfficeShortcuts.SLIDES.size)
        for ((actual, wanted) in OfficeShortcuts.SLIDES.zip(expected)) assertEquals(wanted.command.value, wanted, actual)
        assertEquals("every command once, in order", SlideCommand.entries.toList(), OfficeShortcuts.SLIDES.map { it.command })
        for (platform in listOf("ios", "android")) {
            val seen = HashMap<String, SlideCommand>()
            for (s in OfficeShortcuts.SLIDES) for (k in s.keys.filter { platform in it.platforms }) {
                val id = k.key + "+" + k.modifiers.map { it.value }.sorted().joinToString("+")
                assertNull("$platform $id: ${seen[id]} and ${s.command}", seen.put(id, s.command))
            }
        }
        val androidKeys = OfficeShortcuts.SLIDES.flatMap { it.keys }.filter { "android" in it.platforms }
        assertTrue("Android never uses Alt (AltGr)", androidKeys.none { OfficeShortcuts.Modifier.ALT in it.modifiers })
        assertTrue("no Android key uses iOS's Control", androidKeys.none { OfficeShortcuts.Modifier.CONTROL in it.modifiers })
    }

    @Test fun matchCases() {
        val cases = root.getJSONArray("match").objects()
        assertEquals(24, cases.size)
        for (c in cases) {
            val platforms = c.optString("platform").takeIf { it.isNotEmpty() }?.let { listOf(it) } ?: listOf("ios", "android")
            val expected = if (c.isNull("expected")) null else SlideCommand.entries.single { it.value == c.getString("expected") }
            for (platform in platforms) {
                assertEquals("${c.getString("name")} on $platform", expected,
                    OfficeShortcuts.matchSlide(c.getString("key"), modifiers(c.getJSONArray("modifiers")), platform))
            }
        }
    }

    /** JSON params as SlideKeys builds them: numbers as Double, booleans as Boolean. */
    private fun params(o: JSONObject): Map<String, Any> = o.keys().asSequence().associateWith { key ->
        when (val v = o.get(key)) { is Number -> v.toDouble(); else -> v }
    }

    /** What a key does for a selection, the engine's enabled set and a running task: run, swallow or pass (rulings 3–7, 22). */
    @Test fun whatEachCommandDoes() {
        val cases = root.getJSONArray("perform").objects()
        assertEquals(34, cases.size)
        for (c in cases) {
            val name = c.getString("name")
            val format = SlideSelectionFormat(
                kind = SlideSelectionFormat.Kind.entries.single { it.value == c.getString("kind") },
                bold = c.optBoolean("bold"), italic = c.optBoolean("italic"), underline = c.optBoolean("underline"),
            )
            val command = SlideCommand.entries.single { it.value == c.getString("command") }
            val outcome = SlideKeys.outcome(command, format, c.optInt("slide"), c.getJSONArray("enabled").strings().toSet(), c.optBoolean("busy"))
            val expect = c.optJSONObject("expect")
            when {
                expect == null -> assertEquals(name, SlideKeys.Outcome.Pass, outcome)
                expect.optBoolean("swallow") -> assertEquals(name, SlideKeys.Outcome.Swallow, outcome)
                expect.optString("ui") == "play" -> assertEquals(name, SlideKeys.Outcome.Run(SlideKeys.Action.Play), outcome)
                else -> assertEquals(name, SlideKeys.Outcome.Run(SlideKeys.Action.Run(expect.getString("run"), params(expect.getJSONObject("params")))), outcome)
            }
        }
    }

    /** Held keys repeat only the nudges, Undo and Redo; a repeat is never dropped; a second delivery of one press within 50 ms is (ruling 21). */
    @Test fun heldKeysAndDoubleDeliveries() {
        val nudges = setOf(SlideCommand.NUDGE_LEFT, SlideCommand.NUDGE_RIGHT, SlideCommand.NUDGE_UP, SlideCommand.NUDGE_DOWN,
            SlideCommand.NUDGE_LEFT_FAR, SlideCommand.NUDGE_RIGHT_FAR, SlideCommand.NUDGE_UP_FAR, SlideCommand.NUDGE_DOWN_FAR)
        for (command in SlideCommand.entries) {
            assertEquals(command.value, command in nudges || command == SlideCommand.UNDO || command == SlideCommand.REDO, SlideKeys.repeats(command))
            assertEquals(command.value, command in nudges, SlideKeys.offset(command) != null)
        }
        assertEquals(0.0 to -10.0, SlideKeys.offset(SlideCommand.NUDGE_UP_FAR))
        val deliveries = root.getJSONArray("deliveries").objects()
        assertEquals(12, deliveries.size)
        for (c in deliveries) {
            val command = SlideCommand.entries.single { it.value == c.getString("command") }
            val sinceLast = if (c.isNull("sinceLast")) null else c.getDouble("sinceLast")
            assertEquals(c.getString("name"), c.getBoolean("runs"), SlideKeys.runs(command, c.getBoolean("repeat"), sinceLast))
        }
    }

    /**
     * An event older than the last run (a negative gap: a synthetic or replayed event, eventTime 0) is not a second delivery
     * of that press, so it runs; only a gap in [0, 50 ms) is the same press (Task 7 review M2).
     */
    @Test fun anEarlierEventIsNotADuplicate() {
        assertTrue(SlideKeys.runs(SlideCommand.NUDGE_RIGHT, repeat = false, sinceLast = -1_000.0))
        assertTrue(SlideKeys.runs(SlideCommand.BOLD, repeat = false, sinceLast = -0.001))
        assertEquals(false, SlideKeys.runs(SlideCommand.BOLD, repeat = false, sinceLast = 0.0))
        assertEquals(false, SlideKeys.runs(SlideCommand.BOLD, repeat = false, sinceLast = 0.049))
    }

    /**
     * Every id a key can run is a catalog command (controls.json) or one the app already sends outside it (edit.select,
     * edit.undo, edit.redo). Both sets are read from the files, and `intent` ignores the enabled set, so a misspelt id
     * fails here (pre-flight D1).
     */
    @Test fun everyCommandIsInTheCatalog() {
        val catalog = SlidesSharedCases.read("shared/core/decks/engine/controls.json").getJSONArray("controls").objects()
            .map { it.getString("id") }.toSet() + setOf("edit.select", "edit.undo", "edit.redo")
        val ran = SlideCommand.entries.flatMap { command ->
            SlideSelectionFormat.Kind.entries.mapNotNull { kind -> (SlideKeys.intent(command, SlideSelectionFormat(kind = kind), 0) as? SlideKeys.Action.Run)?.id }
        }.toSet()
        assertEquals("every id a key runs: ${ran.sorted()}", 16, ran.size)
        assertTrue("not in the catalog: ${(ran - catalog).sorted()}", catalog.containsAll(ran))
        val named = root.getJSONArray("perform").objects().mapNotNull { it.optJSONObject("expect")?.optString("run")?.takeIf(String::isNotEmpty) }.toSet()
        assertTrue("perform cases outside the catalog: ${(named - catalog).sorted()}", catalog.containsAll(named))
    }
}
