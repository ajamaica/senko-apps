package com.usesenko.app.speech.correction

import android.content.Context
import com.usesenko.app.shared.SentenceSplitter

/** Writes admitted local corrections only while collection consent is enabled. */
class VoiceCorrectionRecorder(private val context: Context, private val db: VoiceCorrectionDb?, private val segment: (String) -> List<String>) {
    fun recordTranscriptEdit(before: String, after: String, locale: String = "zh", asrProvider: String = "") {
        record(before,after,locale,asrProvider,VoiceCorrectionDb.SOURCE_VOICE)
    }
    fun recordTextInputEdit(before: String, after: String, locale: String = "zh") {
        record(before,after,locale,"",VoiceCorrectionDb.SOURCE_TEXT)
    }
    fun recordSuggestionAccepted(original: String, corrected: String, summary: String) {
        if (!VoiceCorrectionConsent.isEnabled(context)) return
        db?.recordCorrectionEvent(original,corrected,"accepted",summary)
    }

    private fun record(before: String, after: String, locale: String, provider: String, source: String) {
        if (!VoiceCorrectionConsent.isEnabled(context)) return
        val database = db ?: return
        val original = before.trim()
        val corrected = after.trim()
        if (original.isEmpty() || corrected.isEmpty() || original == corrected) return
        val normalizer = PhoneticNormalizerRegistry.normalizer(locale) ?: return
        val originalSentences = SentenceSplitter.split(original)
        val correctedSentences = SentenceSplitter.split(corrected)
        val comparisons = if (originalSentences.size == correctedSentences.size) originalSentences.zip(correctedSentences)
            else listOf(original to corrected)
        comparisons.forEach { (old,new) ->
            if (old != new) VoiceCorrectionDiff.tokenPairs(old,new,segment).forEach { pair ->
                val verdict = CorrectionAdmission.judge(pair.from,pair.to,normalizer,old.length)
                val key = normalizer.normalize(pair.from)
                if (verdict.isAdmitted && key.isNotEmpty()) database.upsertConfusion(
                    key,pair.from,pair.to,locale,old.take(VoiceCorrectionConfig.CONTEXT_SAMPLE_CHARS),provider,source,
                )
            }
        }
    }

    companion object
}
