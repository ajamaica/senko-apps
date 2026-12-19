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

    @Test fun formattedQuestionEmojiFollowUpAndChoicesCardEndedOpen() {
        assertTrue(SuggestionChatRule.endedOpen(listOf(assistant("**Should I add this to your calendar?**"))))
        assertTrue(SuggestionChatRule.endedOpen(listOf(assistant("Want me to go ahead? 😊"))))
        assertTrue(SuggestionChatRule.endedOpen(listOf(assistant("Want me to draft that email? Just let me know."))))
        assertTrue(SuggestionChatRule.endedOpen(listOf(assistant("Should I add a reminder? (I can keep it brief.)"))))
        assertTrue(SuggestionChatRule.endedOpen(listOf(assistant("Pick a flight:\n```choices\n{\"prompt\":\"Which?\",\"options\":[{\"label\":\"8:05 AM\"}]}\n```"))))
        assertFalse(SuggestionChatRule.endedOpen(listOf(assistant("What is recursion? It is a function calling itself. It requires a base case to stop."))))
    }
}
