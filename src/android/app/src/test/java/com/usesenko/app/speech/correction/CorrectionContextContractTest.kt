package com.usesenko.app.speech.correction

import com.usesenko.app.shared.SentenceSplitter
import org.junit.Assert.*
import org.junit.Test

class CorrectionContextContractTest {
    @Test fun prefixesDoNotTurnTitleCaseIntoAnInteriorCapital() {
        assertEquals(20,RareContentScorer.score("(Hello)") { null })
        assertEquals(20,RareContentScorer.score("éHello") { null })
        assertEquals(90,RareContentScorer.score("(OpenAI)") { null })
    }

    private fun message(text: String) = CorrectionSourceMessage(CorrectionSourceMessage.Role.USER,text)
    private fun words(text: String) = text.split(Regex("[\\s.!?。！？]+"))

    @Test fun textSentencesIncludeTheUnterminatedSuffixAndPreserveParagraphs() {
        assertEquals(listOf("One;","Two…","tail"),SentenceSplitter.split(" One; Two… tail "))
        assertEquals(listOf("one\ntwo"),SentenceSplitter.split("one\ntwo"))
        assertTrue(SentenceSplitter.split("  ").isEmpty())
    }

    @Test fun rareTermsRespectBackgroundVocabularyAndMixedScriptNames() {
        assertEquals(90,RareContentScorer.score("OpenAI") { null })
        assertEquals(0,RareContentScorer.score("OpenAI") { 10000 })
        assertEquals(75,RareContentScorer.score("龘") { null })
        assertEquals(40,RareContentScorer.score("中国") { null })
        assertEquals(0,RareContentScorer.score("123") { null })
    }

    @Test fun contextEmptinessUsesStoredFieldsWithoutTrimming() {
        assertTrue(ConversationContext.EMPTY.isEmpty)
        assertTrue(ConversationContext("").isEmpty)
        assertFalse(ConversationContext(" ").isEmpty)
        assertFalse(ConversationContext(null,listOf("")).isEmpty)
    }

    @Test fun recentGroundingRemainsWhenNoTermIsRare() {
        val context=CorrectionContextBuilder.build(listOf(message("Old ordinary sentence."),message("New ordinary sentence.")),::words){1}
        assertNull(context.rareTermsDigest)
        assertEquals(listOf("【用户·前第2条】Old ordinary sentence.","【用户·最新】New ordinary sentence."),context.recentExcerpts)
    }

    @Test fun olderMessagesContributeOnlyStrongEvidence() {
        val context=CorrectionContextBuilder.build(listOf(message("ordinary text."),message("OpenAI is useful."),message("recent one."),message("recent two.")),::words){null}
        assertEquals("OpenAI",context.rareTermsDigest)
        assertEquals(3,context.recentExcerpts.size)
        assertTrue(context.recentExcerpts.first().endsWith("OpenAI is useful."))
    }

    @Test fun excerptLabelsAreIncludedInTheGlobalBudget() {
        val context=CorrectionContextBuilder.build((0 until 12).map { message("API$it "+"a".repeat(590)+". Tail.") },::words){null}
        assertEquals(8,context.recentExcerpts.size)
        assertTrue(context.recentExcerpts.sumOf(String::length)<=CorrectionContextBudget.MESSAGE_EXCERPTS)
        assertTrue(context.recentExcerpts.last().endsWith("…"))
    }

    @Test fun segmenterFailureStillSuppliesRecentGrounding() {
        val context=CorrectionContextBuilder.build(listOf(message("API is useful.")),{error("segmenter unavailable")}){null}
        assertNull(context.rareTermsDigest)
        assertEquals(listOf("【用户·最新】API is useful."),context.recentExcerpts)
    }

    @Test fun digestDeduplicatesTermsAndFitsItsBudget() {
        val context=CorrectionContextBuilder.build(listOf(message((0 until 60).joinToString(" ") { "Product$it" })),::words){null}
        assertTrue(context.rareTermsDigest!!.length<=CorrectionContextBudget.RARE_DIGEST)
        val terms=context.rareTermsDigest.split('、')
        assertEquals(terms.size,terms.toSet().size)
    }
}
