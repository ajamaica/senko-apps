package com.usesenko.app.ui.components

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ModelPickerRulesTest {
    private fun rules(search: String = "", selected: String? = null, member: String? = null,
                      select: (String?) -> Unit = {}, dismiss: () -> Unit = {}) =
        ModelPickerRules(search, selected, member, select, dismiss)

    @Test fun selectionIsWrittenBeforeTheSheetDismisses() {
        val calls = mutableListOf<String>()
        rules(select = { calls += "select:$it" }, dismiss = { calls += "dismiss" }).select("voice")
        assertEquals(listOf("select:voice", "dismiss"), calls)
    }

    @Test fun clearingTheOverrideSelectsNull() {
        val calls = mutableListOf<String?>()
        rules(select = { calls += it }).select(null)
        assertEquals(listOf<String?>(null), calls)
    }

    @Test fun blankSearchMatchesEverything() {
        assertTrue(rules(search = "   ").matches("anything"))
        assertTrue(rules().matches(""))
    }

    @Test fun searchIsTrimmedAndIgnoresCase() {
        assertTrue(rules(search = "  WHISP ").matches("Whisper 1"))
        assertFalse(rules(search = "whisp").matches("Nova"))
    }

    @Test fun anOverrideDecidesWhatIsInEffect() {
        val pinned = rules(selected = "a", member = "b")
        assertTrue(pinned.inEffect("a"))
        assertFalse(pinned.inEffect("b"))
    }

    @Test fun withoutAnOverrideTheGroupsMemberIsInEffect() {
        val following = rules(member = "b")
        assertTrue(following.inEffect("b"))
        assertFalse(following.inEffect("a"))
    }
}
