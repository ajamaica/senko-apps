package com.usesenko.app.ui.chat.blocks

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class RichBlockCommandPolicyTest {
    private fun fixture(): JSONObject {
        val name = "shared/blocks/fixtures/command_policy.json"
        val text = File("../../$name").takeIf { it.exists() }?.readText() ?: File("../../../$name").readText()
        return JSONObject(text)
    }

    private fun strings(a: org.json.JSONArray) = (0 until a.length()).map { a.getString(it) }

    @Test fun sharedFixtureCases() {
        val f = fixture()
        val allow = f.getJSONObject("allowlist").let { langs ->
            langs.keys().asSequence().associateWith { l ->
                langs.getJSONObject(l).let { cmds -> cmds.keys().asSequence().associateWith { c -> strings(cmds.getJSONArray(c)).toSet() } }
            }
        }
        val cases = f.getJSONArray("cases")
        assertEquals(13, cases.length())
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val args = strings(c.getJSONArray("args"))
            val argv = RichBlockCommandPolicy.argv(c.getString("language"), c.getString("command"), args, allow)
            assertEquals(c.getString("name"), c.getBoolean("allowed"), argv != null)
            if (argv != null) assertEquals(c.getString("name"), listOf(c.getString("command")) + args, argv)
        }
    }

    @Test fun shippedAllowlist() {
        assertEquals(mapOf("agenda" to mapOf("android-calendar" to setOf("create"))), RichBlockCommandPolicy.allowlist)
    }

    @Test fun shippedEntriesBuildArgv() {
        val args = listOf("create", "--title", "Dentist", "--start", "2026-10-01T15:00:00-06:00")
        assertEquals(listOf("android-calendar") + args, RichBlockCommandPolicy.argv("agenda", "android-calendar", args))
        assertNull(RichBlockCommandPolicy.argv("agenda", "android-calendar", listOf("delete", "--id", "1")))
        assertNull(RichBlockCommandPolicy.argv("checklist", "android-calendar", listOf("create")))
        assertNull(RichBlockCommandPolicy.argv("home", "apple-homekit", listOf("set")))
    }

    @Test fun notesPrefix() {
        assertEquals("[Card action] a\n\nhi", RichBlockNotes.prefixed("hi", listOf("[Card action] a")))
        assertEquals("hi", RichBlockNotes.prefixed("hi", emptyList()))
        assertEquals("android-reminders complete 'abc\n'", RichBlockCommandPolicy.display(listOf("android-reminders", "complete", "abc\n")))
    }
}
