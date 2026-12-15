package com.usesenko.app.suggestions

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SuggestionChatRuleTest {
    private fun user(text: String) = SuggestionChatRule.Row(false, text)
    private fun assistant(text: String?) = SuggestionChatRule.Row(true, text)

    @Test fun questionEndedOpen() {
        assertTrue(SuggestionChatRule.endedOpen(listOf(user("hi"), assistant("Shall I go on?"))))
        assertTrue(SuggestionChatRule.endedOpen(listOf(assistant("Is it ready؟"))))
        assertTrue(SuggestionChatRule.endedOpen(listOf(assistant("続けますか？"))))
        assertTrue(SuggestionChatRule.endedOpen(listOf(assistant("Which one?  \n"))))
    }

    @Test fun toolOnlyAssistantRowAfterQuestionStillOpen() {
        assertTrue(SuggestionChatRule.endedOpen(listOf(assistant("Which one?"), assistant(null))))
        assertTrue(SuggestionChatRule.endedOpen(listOf(assistant("Which one?"), assistant("  "))))
    }

    @Test fun userReplyAfterQuestionIsNotOpen() {
        assertFalse(SuggestionChatRule.endedOpen(listOf(assistant("Which one?"), user("The first"))))
    }

    @Test fun statementIsNotOpen() {
        assertFalse(SuggestionChatRule.endedOpen(listOf(assistant("Done."))))
        assertFalse(SuggestionChatRule.endedOpen(listOf(assistant("Which one?"), assistant("Done."))))
    }

    @Test fun noAssistantTextIsNotOpen() {
        assertFalse(SuggestionChatRule.endedOpen(emptyList()))
        assertFalse(SuggestionChatRule.endedOpen(listOf(user("hi?"))))
        assertFalse(SuggestionChatRule.endedOpen(listOf(assistant(null))))
    }
}
