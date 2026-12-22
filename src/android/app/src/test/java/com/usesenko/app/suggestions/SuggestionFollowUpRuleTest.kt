package com.usesenko.app.suggestions

import com.usesenko.app.suggestions.SuggestionFollowUpRule.Outcome
import com.usesenko.app.suggestions.SuggestionFollowUpRule.Refusal
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.ZoneId

class SuggestionFollowUpRuleTest {
    private val zone = ZoneId.of("America/Mexico_City")
    private val now = SuggestionFollowUpRule.localTime("2026-12-22 14:00", zone)!!
    private val arguments = mapOf(
        "follow_up_topic" to "Lisbon trip", "follow_up_at" to "2026-12-24 10:00",
        "follow_up_text" to "Your Lisbon trip is on Friday. Want a packing list?",
        "follow_up_prompt" to "Make a packing list for my Lisbon trip.", "follow_up_quote" to "flying to Lisbon on Friday",
    )

    private fun make(
        vararg changes: Pair<String, String>, spoken: List<String> = listOf("Hey, I'm flying to Lisbon on Friday!"),
        declined: Set<String> = emptySet(), waiting: List<SuggestionFollowUp> = emptyList(),
    ) = SuggestionFollowUpRule.make(JSONObject(arguments + changes), "Lisbon on Friday", "2026-12-22.md", "c1", spoken, declined, waiting, now, zone)

    private fun refusal(outcome: Outcome) = (outcome as? Outcome.Refused)?.refusal
    private fun kept() = (make() as Outcome.Kept).followUp

    @Test fun groundedFollowUpIsKeptAndRoundTrips() {
        assertEquals("lisbon-trip", kept().topic)
        assertEquals(SuggestionFollowUpRule.localTime("2026-12-24 10:00", zone), kept().fireAt)
        assertEquals(kept(), SuggestionFollowUp.fromJson(JSONObject(kept().toJson().toString())))
    }

    @Test fun wordsThePersonNeverTypedAreRefused() {
        assertEquals(Refusal.NOT_SAID, refusal(make(spoken = listOf("Set an alarm for 7"))))
        assertEquals(Refusal.NOT_SAID, refusal(make(spoken = emptyList())))
        assertEquals(Refusal.NOT_SAID, refusal(make("follow_up_quote" to "on")))
        assertEquals(Refusal.NOT_SAID, refusal(make("follow_up_quote" to "!!!!!!!!!!")))
        assertEquals("a pasted document", Refusal.NOT_SAID, refusal(make(spoken = listOf("word ".repeat(400) + "flying to Lisbon on Friday"))))
    }

    @Test fun quoteMatchesWholeWordsAnyCaseAndOtherScripts() {
        assertTrue(SuggestionFollowUpRule.isSaid("FLYING to  lisbon", listOf("I'm flying to Lisbon.")))
        assertFalse(SuggestionFollowUpRule.isSaid("lying to Lisbon", listOf("I'm flying to Lisbon.")))
        assertTrue(SuggestionFollowUpRule.isSaid("金曜に出発", listOf("来週の金曜に出発します")))
        assertTrue(SuggestionFollowUpRule.isSaid("शुक्रवार को दिल्ली", listOf("मैं शुक्रवार को दिल्ली जा रहा हूँ।")))
    }

    @Test fun timeMustBeRealAndInRange() {
        assertEquals(Refusal.BAD_TIME, refusal(make("follow_up_at" to "Friday")))
        assertEquals(Refusal.BAD_TIME, refusal(make("follow_up_at" to "2026-02-30 10:00")))
        for (at in listOf("2026-12-22 15:00", "2026-12-20 10:00", "2027-06-01 10:00"))
            assertEquals(Refusal.OUT_OF_RANGE, refusal(make("follow_up_at" to at)))
    }

    @Test fun missingLongDeclinedAndTooManyAreRefused() {
        assertEquals(Refusal.INCOMPLETE, refusal(make("follow_up_text" to " ")))
        assertEquals(Refusal.TOO_LONG, refusal(make("follow_up_text" to "a".repeat(141))))
        assertEquals(Refusal.DECLINED, refusal(make(declined = setOf("lisbon-trip"))))
        val others = (0 until SuggestionFollowUpRule.MAX_KEPT).map { kept().copy(topic = "t$it") }
        assertEquals(Refusal.FULL, refusal(make(waiting = others)))
        assertNull(refusal(make(waiting = others.dropLast(1) + kept())))
    }

    @Test fun followUpGoesWithItsNoteAndItsChat() {
        fun entry(text: String) = "<!-- 2026-12-22 14:00:00 -->\n$text\n\n"
        assertTrue(SuggestionFollowUpRule.logHolds(entry("Likes tea") + entry("Lisbon on Friday"), "Lisbon on Friday"))
        assertFalse(SuggestionFollowUpRule.logHolds(entry("Lisbon on Friday, cancelled"), "Lisbon on Friday"))
        assertFalse(SuggestionFollowUpRule.logHolds("", "Lisbon on Friday"))
        val all = listOf(kept())
        assertEquals(all, SuggestionFollowUpRule.valid(all, { true }, { true }))
        assertTrue(SuggestionFollowUpRule.valid(all, { false }, { true }).isEmpty())
        assertTrue(SuggestionFollowUpRule.valid(all, { true }, { false }).isEmpty())
    }
}
