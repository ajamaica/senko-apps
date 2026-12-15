package com.usesenko.app.speech.correction

import org.junit.Assert.*
import org.junit.Test

class CorrectionCoreContractTest {
    @Test fun tokenizerFailuresLeaveCharacterEditsAvailable() {
        assertEquals(listOf(VoiceCorrectionDiff.Pair("k","s"),VoiceCorrectionDiff.Pair("e","i")),
            VoiceCorrectionDiff.tokenPairs("kitten","sitting") { error("tokenizer unavailable") })
    }

    @Test fun languageHelperFailuresFallBackWithoutAbortingTheBatch() {
        assertEquals(listOf(Triple("fallback",2,null)),VocabularyFilter.candidates("text",
            { error("tagger unavailable") }, { listOf("fallback","fallback") }))
        assertTrue(VocabularyFilter.candidates("text",{ emptyList() },{ error("segmenter unavailable") }).isEmpty())
    }

    private val identity = object : PhoneticNormalizer {
        override val locale = "test"
        override fun normalize(text: String) = text.lowercase()
    }

    @Test fun lcsPreservesUnchangedAnchorsAndGroupsAdjacentEdits() {
        assertEquals(listOf(LcsDiff.Op.Equal(listOf("a")), LcsDiff.Op.Replace(listOf("b", "c"), listOf("x")),
            LcsDiff.Op.Equal(listOf("d"))), LcsDiff.diff(listOf("a","b","c","d"),listOf("a","x","d")))
    }

    @Test fun pureInsertionsAndDeletionsDoNotBecomeLearnedPairs() {
        assertTrue(VoiceCorrectionDiff.tokenPairs("ab","ba") { listOf(it) }.isEmpty())
        assertEquals(listOf(LcsDiff.Op.Insert(listOf("x"))),LcsDiff.diff(emptyList(),listOf("x")))
        assertEquals(listOf(LcsDiff.Op.Delete(listOf("x"))),LcsDiff.diff(listOf("x"),emptyList()))
    }

    @Test fun separateEditsRetainTheirExpandedTokenWindows() {
        val callbacks = mutableListOf<String>()
        assertEquals(listOf(VoiceCorrectionDiff.Pair("kitten","sittin"),VoiceCorrectionDiff.Pair("kitten","sittin")),
            VoiceCorrectionDiff.tokenPairs("kitten","sitting") { callbacks.add(it);listOf(it) })
        assertEquals(listOf("kitten"), callbacks)
    }

    @Test fun correctionPairsRejectLargeLengthChanges() {
        assertTrue(VoiceCorrectionDiff.tokenPairs("foo bar baz","foo X baz") { it.split(' ') }.isEmpty())
    }

    @Test fun distanceAndRatioUseUtf16CharactersConsistently() {
        assertEquals(3,PinyinNormalizer.levenshtein("kitten","sitting"))
        assertEquals(1.0,PinyinNormalizer.similarity("",""),0.0)
        assertEquals(0.0,VoiceCorrectionDiff.charChangeRatio("",""),0.0)
        assertEquals(0.5,VoiceCorrectionDiff.charChangeRatio("😀","😃"),0.0)
    }

    @Test fun registryUsesLanguagePrefixWithoutInventingFallbacks() {
        assertSame(PinyinNormalizer,PhoneticNormalizerRegistry.normalizer("ZH_Hant_TW"))
        assertNull(PhoneticNormalizerRegistry.normalizer("en-US"))
        assertNull(PhoneticNormalizerRegistry.normalizer(" zh-CN "))
    }

    @Test fun globalEditsAndReordersAreRejectedBeforeSimilarity() {
        assertTrue(CorrectionAdmission.judge("abcdefg","abcdefg",identity,1) is CorrectionAdmission.Verdict.RejectedTooGlobal)
        assertSame(CorrectionAdmission.Verdict.RejectedReorder,CorrectionAdmission.judge("abc","bca",identity,10))
        assertEquals("homophone(sim=0.67)",CorrectionAdmission.judge("cat","kat",identity,10).reason)
    }

    @Test fun onlySpansLongerThanATermAreCheckedForLocality() {
        assertEquals(6, CorrectionAdmission.Config.MAX_TERM_LENGTH)
        assertEquals("homophone(sim=0.83)",CorrectionAdmission.judge("abcdef","abcdeg",identity,6).reason)
        assertEquals("homophone(sim=0.83)",CorrectionAdmission.judge(" abcdef ","abcdeg",identity,0).reason)
        assertEquals("too_global(loc=1.00)",CorrectionAdmission.judge("abcdefg","abcdefh",identity,7).reason)
        assertEquals("too_global(loc=1.00)",CorrectionAdmission.judge("abcdef","abcdefg",identity,7).reason)
        assertEquals("homophone(sim=0.86)",CorrectionAdmission.judge("abcdefg","abcdefh",identity,12).reason)
    }

    @Test fun admissionSeparatesNumbersAcronymsAndLatinPronunciations() {
        assertTrue(CorrectionAdmission.isDigitTermNormalization("十个","10个"))
        assertFalse(CorrectionAdmission.isDigitTermNormalization("一二","三4"))
        assertTrue(CorrectionAdmission.isAcronymRelated("api","applicationprogramminginterface"))
        assertFalse(CorrectionAdmission.isLatinOrigin("API中文"))
        assertTrue(CorrectionAdmission.isLatinPhoneticSimilar("cat","kat"))
    }

    @Test fun vocabularyThresholdsHonorCommonWordsNamesAndAsciiSignals() {
        assertEquals(VocabularyFilter.Decision.Rejected("stopword_blacklist"),VocabularyFilter.evaluate("THE",null) { null })
        assertEquals(VocabularyFilter.Decision.Rejected("low_score(1)"),VocabularyFilter.evaluate("中国","n") { 3000 })
        val name=VocabularyFilter.evaluate("中国","nr") { 3000 } as VocabularyFilter.Decision.Accepted
        assertEquals(3,name.score)
        assertEquals(2,name.breakdown.posTag)
        assertTrue(VocabularyFilter.evaluate("中国",null) { 3001 } is VocabularyFilter.Decision.Accepted)
    }

    @Test fun candidateOrderCountsAndFinalPosTagRemainStable() {
        assertEquals(listOf(Triple("one",2,"nz"),Triple("two",1,"v")),VocabularyFilter.candidates("text",
            { listOf("one" to "n","two" to "v","one" to "nz") }, { error("tagged input must not be segmented again") }))
        assertEquals(listOf(Triple("one",2,null)),VocabularyFilter.candidates("text",{ emptyList() },{ listOf("one","one") }))
    }

    @Test fun rankParserIgnoresInvalidRowsAndKeepsExplicitRanks() {
        assertEquals(mapOf("alpha" to 12,"beta" to 3),BackgroundWordFrequency.parse(sequenceOf("# heading","alpha 12","bare","beta\t3","oops nope")))
    }

    @Test fun correctionBudgetsPreserveAndroidPolicy() {
        assertEquals(15000L,VoiceCorrectionConfig.CORRECTION_BUDGET_MS)
        assertEquals(20,VoiceCorrectionConfig.MAX_CANDIDATES)
        assertEquals(5000,CorrectionContextBudget.MESSAGE_CONTEXT_TOTAL)
        assertEquals(4800,CorrectionContextBudget.MESSAGE_EXCERPTS)
    }
}
