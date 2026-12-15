package com.usesenko.app.speech.correction

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Splits text into consecutive two-character pieces, a stand-in for the real segmenter. */
private fun pairsOf(text: String): List<String> = text.chunked(2)

private val commonWords = setOf("今天", "可以", "我们", "hello")
private fun rankOf(word: String): Int? = if (word in commonWords) 1 else null

private class EngineScriptedStrategy(private val rewrite: (String) -> String) : CorrectionStrategy {
    var calls = 0
    override val strategyIdentifier = "scripted"
    override suspend fun correct(transcript: String, candidates: List<CorrectionCandidate>, context: ConversationContext, locale: String): CorrectionOutcome {
        calls++
        return CorrectionOutcome(rewrite(transcript), "sub", 1)
    }
}

private class EngineFailingStrategy : CorrectionStrategy {
    override val strategyIdentifier = "failing"
    override suspend fun correct(transcript: String, candidates: List<CorrectionCandidate>, context: ConversationContext, locale: String): CorrectionOutcome =
        throw IllegalStateException("model unavailable")
}

private class EngineCountingSource(
    override val sourceIdentifier: String,
    override val defaultWeight: Double,
    private val byKey: Map<String, List<CorrectionCandidate>> = emptyMap(),
) : CorrectionSignalSource {
    var lookups = 0
    override fun lookupCandidates(phoneticKeys: List<String>, locale: String, limit: Int): List<CorrectionCandidate> {
        lookups++
        return phoneticKeys.flatMap { byKey[it].orEmpty() }
    }
}

private fun engine(strategy: CorrectionStrategy = EngineScriptedStrategy { it }, sources: List<CorrectionSignalSource> = emptyList()) =
    VoiceCorrectionEngine(sources, strategy, db = null, segment = ::pairsOf, consent = { false })

class CorrectionEngineTest {
    private val spoken = "张山说今天有空"

    @Test
    fun blankInputIsRejectedWithoutAskingTheModel() = runBlocking {
        val strategy = EngineScriptedStrategy { it }
        val result = engine(strategy).correct("   ")
        assertEquals("empty_input", result.rejectedReason)
        assertFalse(result.hasChange)
        assertEquals(0, strategy.calls)
    }

    @Test
    fun unchangedAnswerIsNotAFailure() = runBlocking {
        val result = engine().correct("今天天气不错")
        assertFalse(result.hasChange)
        assertNull(result.rejectedReason)
        assertEquals("sub", result.modelGroupUsed)
    }

    @Test
    fun wholesaleRewriteIsRefused() = runBlocking {
        val result = engine(EngineScriptedStrategy { "完全不同的另外一段话内容在这里" }).correct(spoken)
        assertEquals("diff_too_large", result.rejectedReason)
        assertFalse(result.hasChange)
        assertEquals(spoken, result.corrected)
    }

    @Test
    fun modelFailureKeepsTheOriginal() = runBlocking {
        val result = engine(EngineFailingStrategy()).correct(spoken)
        assertTrue(result.rejectedReason.orEmpty(), result.rejectedReason.orEmpty().startsWith("llm_error:"))
        assertEquals(spoken, result.corrected)
        assertFalse(result.hasChange)
    }

    @Test
    fun smallFixIsAccepted() = runBlocking {
        val result = engine(EngineScriptedStrategy { it.replace("张山", "张三") }).correct(spoken)
        assertTrue(result.hasChange)
        assertNull(result.rejectedReason)
        assertEquals("张三说今天有空", result.corrected)
        assertTrue(result.diffSummary, result.diffSummary.contains("→"))
    }

    @Test
    fun localeWithoutPhoneticKeysSkipsTheSources() = runBlocking {
        val source = EngineCountingSource("confusion_dictionary", 1.0)
        assertTrue(engine(sources = listOf(source)).retrieveCandidates("hello there", "en").isEmpty())
        assertEquals(0, source.lookups)
    }

    @Test
    fun fusionKeepsTheBestWeightedCandidatePerTerm() {
        val fused = engine(sources = listOf(EngineCountingSource("confusion_dictionary", 1.0), EngineCountingSource("typed_vocabulary", 0.6)))
            .fuseForTest(
                listOf(
                    CorrectionCandidate("k", "食堂", 1.0, "typed_vocabulary", "e2"),
                    CorrectionCandidate("k", "食堂", 0.9, "confusion_dictionary", "e1"),
                ),
            )
        assertEquals(1, fused.size)
        assertEquals("食堂", fused.single().term)
        assertEquals("confusion_dictionary", fused.single().sourceIdentifier)
    }

    @Test
    fun fusionIsCappedAtTheCandidateLimit() {
        val many = (1..100).map { CorrectionCandidate("k$it", "term$it", 0.9, "confusion_dictionary", "e") }
        val fused = engine(sources = listOf(EngineCountingSource("confusion_dictionary", 1.0))).fuseForTest(many)
        assertEquals(VoiceCorrectionConfig.MAX_CANDIDATES, fused.size)
    }
}

class CorrectionStrategyTest {
    private val min = LlmCorrectionStrategy.MIN_OUTPUT_TOKENS

    @Test
    fun outputTokenBudget() {
        val cases = listOf(
            Pair(10, null) to min,
            Pair(10000, null) to 12000,
            Pair(10000, 800) to 800,
            Pair(10, 0) to min,
        )
        cases.forEach { (input, expected) ->
            assertEquals(input.toString(), expected, LlmCorrectionStrategy.correctionMaxTokens(input.first, input.second))
        }
    }

    @Test
    fun budgetLeavesRoomForHiddenReasoning() {
        assertTrue(min >= 2048)
    }

    @Test
    fun bareTranscriptHasNoReferenceBlocks() {
        val prompt = LlmCorrectionStrategy.buildPrompt("张山说今天有空", emptyList(), ConversationContext.EMPTY)
        listOf("常用词汇", "纠错记录", "最近上下文").forEach { assertFalse(it, prompt.contains(it)) }
        assertTrue(prompt.contains("原文：张山说今天有空"))
    }

    @Test
    fun everyKindOfEvidenceReachesThePrompt() {
        val candidates = listOf(
            CorrectionCandidate("k1", "闪退", 1.0, "typed_vocabulary", "闪退（常用词，出现5次）"),
            CorrectionCandidate("k2", "张三", 1.0, "confusion_dictionary", "张山→张三（出现3次）"),
        )
        val context = ConversationContext(rareTermsDigest = "挂载、鉴权", recentExcerpts = listOf("【用户·最新】你好。"))
        val prompt = LlmCorrectionStrategy.buildPrompt("张山说今天有空", candidates, context)
        listOf(
            "以下是该用户的常用词汇", "闪退", "以下是该用户过去的语音识别纠错记录", "张山→张三",
            "以下是近期对话中出现的少见词", "挂载、鉴权", "不是需要处理的内容", "【用户·最新】你好。",
        ).forEach { assertTrue("missing $it", prompt.contains(it)) }
    }

    @Test
    fun vocabularyBlockStaysInsideItsBudget() {
        val candidates = (1..500).map { CorrectionCandidate("k$it", "词汇$it", 1.0, "typed_vocabulary", "e") }
        val prompt = LlmCorrectionStrategy.buildPrompt("测试", candidates, ConversationContext.EMPTY)
        val block = prompt.substringAfter("仅供参考）：\n").substringBefore("\n\n")
        assertTrue("block is ${block.length} chars", block.length <= CorrectionContextBudget.VOCAB_BLOCK)
    }

    @Test
    fun responseWrappingIsRemoved() {
        val answer = "食堂在哪"
        val wrapped = listOf(
            "```\n$answer\n```",
            "```text\n$answer\n```",
            "修正后的文本：$answer",
            "Corrected: $answer",
            "\"$answer\"",
            "“$answer”",
            "「$answer」",
            "  $answer  ",
        )
        wrapped.forEach { raw -> assertEquals("raw <$raw>", answer, LlmCorrectionStrategy.cleanResponse(raw)) }
    }

    @Test
    fun unbalancedQuoteIsKept() {
        assertEquals("\"食堂在哪", LlmCorrectionStrategy.cleanResponse("\"食堂在哪"))
    }
}

class CorrectionContextBuilderTest {
    @Test
    fun rareContentScores() {
        val expected = listOf(
            "今天" to 0, "hello" to 0,
            "CppJieba" to 90, "HTTP" to 90, "read_image" to 90, "gpt5" to 90, "用iPhone" to 90,
            "something" to 20,
            "电话" to 40,
            "字".repeat(25) to 0, "12345" to 0, "" to 0,
        )
        expected.forEach { (term, score) -> assertEquals("term <$term>", score, RareContentScorer.score(term, ::rankOf)) }
        assertTrue(20 < RareContentScorer.DIGEST_THRESHOLD)
        assertTrue(RareContentScorer.score("鉴权", ::rankOf) > 40)
    }

    @Test
    fun noMessagesGiveAnEmptyContext() {
        assertTrue(CorrectionContextBuilder.build(emptyList(), ::pairsOf, ::rankOf).isEmpty)
    }

    @Test
    fun excerptsRunOldestToNewest() {
        val context = CorrectionContextBuilder.build(
            listOf(
                CorrectionSourceMessage(CorrectionSourceMessage.Role.USER, "很普通的一句话。"),
                CorrectionSourceMessage(CorrectionSourceMessage.Role.ASSISTANT, "也很普通的回复。"),
            ),
            ::pairsOf, ::rankOf,
        )
        assertEquals(2, context.recentExcerpts.size)
        assertTrue(context.recentExcerpts[0], context.recentExcerpts[0].contains("用户"))
        assertTrue(context.recentExcerpts[1], context.recentExcerpts[1].contains("最新"))
    }

    @Test
    fun excerptsStayInsideTheirBudget() {
        val long = "这是一段很长的内容。".repeat(200)
        val messages = List(12) { CorrectionSourceMessage(CorrectionSourceMessage.Role.USER, long) }
        val context = CorrectionContextBuilder.build(messages, ::pairsOf, ::rankOf)
        assertTrue(context.recentExcerpts.sumOf { it.length } <= CorrectionContextBudget.MESSAGE_EXCERPTS)
    }

    @Test
    fun rareDigestStaysInsideItsBudget() {
        val text = (1..300).joinToString("。") { "鉴权挂载$it" }
        val context = CorrectionContextBuilder.build(listOf(CorrectionSourceMessage(CorrectionSourceMessage.Role.USER, text)), ::pairsOf, ::rankOf)
        assertTrue(context.rareTermsDigest.orEmpty().length <= CorrectionContextBudget.RARE_DIGEST)
    }
}
