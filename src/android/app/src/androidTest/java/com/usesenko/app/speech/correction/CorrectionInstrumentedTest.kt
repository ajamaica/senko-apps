package com.usesenko.app.speech.correction

import android.content.Context
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.shared.TextSegmenter
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Voice correction storage, capture and retrieval on a device, where ICU pinyin and the Jieba
 * segmenter exist. Uses the app's own correction database, emptied before every test.
 */
@RunWith(AndroidJUnit4::class)
class CorrectionInstrumentedTest {
    private val context: Context = InstrumentationRegistry.getInstrumentation().targetContext
    private val segment: (String) -> List<String> = { TextSegmenter.getInstance(context).segment(it) }

    private val db: VoiceCorrectionDb
        get() = VoiceCorrectionDb.getInstance(context).also { assertNotNull("correction storage unavailable", it) }!!

    private fun recorder() = VoiceCorrectionRecorder(context, db, segment)
    private fun key(text: String) = PinyinNormalizer.normalize(text)
    private fun consent(enabled: Boolean) = VoiceCorrectionConsent.setEnabled(context, enabled)

    private val unchanged = object : CorrectionStrategy {
        override val strategyIdentifier = "unchanged"
        override suspend fun correct(transcript: String, candidates: List<CorrectionCandidate>, context: ConversationContext, locale: String) =
            CorrectionOutcome(transcript, "none", 0)
    }

    private var consentBefore = false

    @Before
    fun startEmpty() {
        consentBefore = VoiceCorrectionConsent.isEnabled(context)
        consent(false)
        db.clearAll()
    }

    @After
    fun restoreConsent() {
        consent(consentBefore)
    }

    // Phonetic keys (shared with the other platform)

    @Test
    fun pinyinKeys() {
        assertEquals("zhangsan", key("张三"))
        assertEquals("shitang", key("食堂"))
        assertEquals(key("张三"), key("章三"))
        assertTrue(key("iPhone手机"), key("iPhone手机").contains("iphone"))
        assertEquals("", key("  "))
    }

    // Storage

    @Test
    fun confusionVariantsAccumulate() {
        val shitang = key("食堂")
        db.upsertConfusion(shitang, "石塘", "食堂", "zh", null, "")
        db.upsertConfusion(shitang, "十堂", "食堂", "zh", null, "")
        val rows = db.lookupConfusion(listOf(shitang), "zh", 0.0, 10)
        assertEquals(1, rows.size)
        assertEquals(2, rows.single().frequency)
        assertEquals(2, rows.single().variants.size)
    }

    @Test
    fun negativeFeedbackHidesAConfusion() {
        val zhangsan = key("张三")
        db.upsertConfusion(zhangsan, "张山", "张三", "zh", null, "")
        repeat(3) { db.recordNegativeFeedback(zhangsan, "张三", "zh") }
        assertTrue(db.lookupConfusion(listOf(zhangsan), "zh", VoiceCorrectionConfig.MIN_CONFUSION_CONFIDENCE, 10).isEmpty())
    }

    @Test
    fun vocabularyNeedsSeveralDays() {
        val shantui = key("闪退")
        db.upsertVocabulary("闪退", shantui, "zh", "n", null, 1, "2026-07-19")
        assertTrue(db.lookupVocabulary(listOf(shantui), "zh", 10).isEmpty())
        db.upsertVocabulary("闪退", shantui, "zh", "n", null, 2, "2026-07-20")
        val rows = db.lookupVocabulary(listOf(shantui), "zh", 10)
        assertEquals(1, rows.size)
        assertEquals(2, rows.single().distinctDays)
    }

    // Consent and capture

    @Test
    fun nothingIsLearnedWithoutConsent() {
        recorder().recordTranscriptEdit("张山说今天有空", "张三说今天有空")
        recorder().recordTextInputEdit("石塘", "食堂")
        assertEquals(0, db.counts()["confusion_dictionary"])
    }

    @Test
    fun transcriptFixIsLearned() {
        consent(true)
        recorder().recordTranscriptEdit("张山说今天有空", "张三说今天有空")
        val rows = db.lookupConfusion(listOf(key("张山")), "zh", 0.0, 10)
        assertFalse(rows.isEmpty())
        assertEquals("张三", rows.first().correctedTerm)
    }

    @Test
    fun typedFixIsLearned() {
        consent(true)
        recorder().recordTextInputEdit("石塘", "食堂")
        val rows = db.lookupConfusion(listOf(key("石塘")), "zh", 0.0, 10)
        assertFalse(rows.isEmpty())
        assertEquals("食堂", rows.first().correctedTerm)
    }

    @Test
    fun rewriteIsNotLearned() {
        consent(true)
        recorder().recordTextInputEdit("吃饭", "看电影")
        assertEquals(0, db.counts()["confusion_dictionary"])
    }

    @Test
    fun acceptedSuggestionIsLoggedNotLearned() {
        consent(true)
        recorder().recordSuggestionAccepted("张山说", "张三说", "张山→张三")
        val counts = db.counts()
        assertEquals(1, counts["correction_events"])
        assertEquals(0, counts["confusion_dictionary"])
    }

    // Retrieval end to end

    @Test
    fun learnedFixComesBackAsACandidate() {
        consent(true)
        recorder().recordTranscriptEdit("我们约在石塘见面", "我们约在食堂见面")
        val engine = VoiceCorrectionEngine(listOf(ConfusionDictionarySource(db, minConfidence = 0.0)), unchanged, db, segment) { true }
        val candidates = runBlocking { engine.retrieveCandidates("我们约在石塘见面", "zh") }
        assertTrue(candidates.toString(), candidates.any { it.term == "食堂" })
    }

    @Test
    fun failingSourceIsAskedAndGivesNoCandidates() {
        val lookups = AtomicInteger()
        val broken = object : CorrectionSignalSource {
            override val sourceIdentifier = "confusion_dictionary"
            override val defaultWeight = 1.0
            override fun lookupCandidates(phoneticKeys: List<String>, locale: String, limit: Int): List<CorrectionCandidate> {
                lookups.incrementAndGet()
                throw IllegalStateException("database closed")
            }
        }
        val engine = VoiceCorrectionEngine(listOf(broken), unchanged, null, segment) { false }
        val candidates = runBlocking { engine.retrieveCandidates("食堂在哪", "zh") }
        assertTrue(candidates.toString(), candidates.isEmpty())
        assertTrue("the failing source was never asked", lookups.get() > 0)
    }

    // Clearing

    @Test
    fun clearingEmptiesEveryTable() {
        consent(true)
        recorder().recordTranscriptEdit("张山说今天有空", "张三说今天有空")
        db.clearAll()
        val counts = db.counts()
        listOf("confusion_dictionary", "typed_vocabulary", "correction_events").forEach { assertEquals(it, 0, counts[it]) }
    }

    // Device resources

    @Test
    fun partOfSpeechTagsAndWordFrequenciesLoad() {
        val tags = TextSegmenter.getInstance(context).posTag("马云在杭州创办了阿里巴巴集团")
        assertTrue(tags.isNotEmpty())
        assertTrue(tags.toString(), tags.any { (_, tag) -> tag in setOf("nr", "ns", "nz", "nt", "nrt") })
        assertTrue(BackgroundWordFrequency.getInstance(context).size > 100)
    }
}
