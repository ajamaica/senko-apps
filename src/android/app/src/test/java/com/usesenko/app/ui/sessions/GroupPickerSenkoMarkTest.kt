package com.usesenko.app.ui.sessions

import java.io.File
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Icons here are decorative and absent from semantics, so the rule is pinned on the source. */
class GroupPickerSenkoMarkTest {
    private val source = File("src/main/java/com/usesenko/app/ui/sessions/GroupPickerSheet.kt").readText()

    @Test fun senkoSuggestionsUseTheMarkAndNeverASparkle() {
        assertFalse(source.contains("AutoAwesome"))
        assertTrue(source.contains("R.drawable.senko_mark"))
        assertTrue(Regex("""group-picker-merge",\s*\{ SenkoMark\(""").containsMatchIn(source))
        val suggest = source.substringAfter("suggest?.let").substringBefore("""testTag("group-picker-suggest")""")
        assertTrue(suggest.contains("R.drawable.senko_mark"))
    }

    @Test fun createButtonLeadsWithAnIcon() {
        val button = source.substringAfter("""testTag("group-picker-create")""").substringBefore("group_create")
        assertTrue(button.contains("Icon("))
    }

    @Test fun actionsUseTheSharedButtonsAndTheirMinimumHeight() {
        // Each action is a SenkoActionButton whose click is the picker's own create / request.
        val calls = Regex("""SenkoActionButton\((?:[^\n]*\n){0,2}[^\n]*""").findAll(source).map { it.value }.toList()
        assertTrue(calls.any { Regex("""\bcreate\b""").containsMatchIn(it) })
        assertTrue(calls.any { Regex("""\brequest\b""").containsMatchIn(it) })
    }
}
