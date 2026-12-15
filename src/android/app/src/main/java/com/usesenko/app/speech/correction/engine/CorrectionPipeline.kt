package com.usesenko.app.speech.correction

import android.util.Log
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull

data class CorrectionSuggestion(
    val original: String,
    val corrected: String,
    val hasChange: Boolean,
    val modelGroupUsed: String,
    val durationMs: Int,
    val rejectedReason: String? = null,
    val diffSummary: String = "",
)

/** Retrieves local evidence, requests a correction, then limits the accepted edit. */
class VoiceCorrectionEngine(
    private val sources: List<CorrectionSignalSource>,
    private val strategy: CorrectionStrategy,
    private val db: VoiceCorrectionDb?,
    private val segment: (String) -> List<String>,
    private val consent: () -> Boolean,
) {
    private data class Cached(val created: Long, val candidates: List<CorrectionCandidate>)
    private val cache = linkedMapOf<Pair<String, String>, Cached>()
    private val cacheLock = Mutex()
    private val weights = sources.associate { it.sourceIdentifier to it.defaultWeight }

    suspend fun correct(
        transcript: String,
        context: ConversationContext = ConversationContext.EMPTY,
    ): CorrectionSuggestion {
        val locale = "zh"
        val text = transcript.trim()
        fun unchanged(group: String, duration: Int, reason: String? = null) =
            CorrectionSuggestion(transcript, transcript, false, group, duration, reason)
        if (text.isEmpty()) return unchanged("none", 0, "empty_input")
        val started = System.currentTimeMillis()
        val evidence = retrieveCandidates(text, locale)
        val outcome = try {
            withTimeoutOrNull(VoiceCorrectionConfig.CORRECTION_BUDGET_MS) {
                strategy.correct(text, evidence, context, locale)
            }
        } catch (error: Exception) {
            Log.w("VoiceCorrection", "Correction request failed: ${error.javaClass.simpleName}")
            return unchanged("none", elapsed(started), "llm_error:${error.javaClass.simpleName}")
        } ?: return unchanged("none", elapsed(started), "llm_timeout")

        if (outcome.correctedText == text) return unchanged(outcome.modelGroupUsed, outcome.durationMs)
        if (VoiceCorrectionDiff.charChangeRatio(text, outcome.correctedText) > VoiceCorrectionConfig.MAX_CHAR_CHANGE_RATIO) {
            return unchanged(outcome.modelGroupUsed, outcome.durationMs, "diff_too_large")
        }
        val pairs = VoiceCorrectionDiff.tokenPairs(text, outcome.correctedText, segment)
        val summary = pairs.joinToString("，") { "${it.from}→${it.to}" }
        if (consent()) {
            db?.recordCorrectionEvent(text, outcome.correctedText, "suggested", summary.ifEmpty { null })
        }
        return CorrectionSuggestion(transcript, outcome.correctedText, true, outcome.modelGroupUsed,
            elapsed(started), diffSummary = summary)
    }

    suspend fun retrieveCandidates(transcript: String, locale: String): List<CorrectionCandidate> {
        val started = System.currentTimeMillis()
        val normalizer = PhoneticNormalizerRegistry.normalizer(locale) ?: return emptyList()
        val keys = tokens(transcript).filter { it.length >= 2 }.map(normalizer::normalize)
            .filter(String::isNotEmpty).distinct()
        if (keys.isEmpty()) return emptyList()
        val found = mutableListOf<CorrectionCandidate>()
        val missing = mutableListOf<String>()
        val now = System.currentTimeMillis()
        cacheLock.withLock {
            for (key in keys) {
                val cached = cache[locale to key]
                if (cached != null && now - cached.created < VoiceCorrectionConfig.CACHE_TTL_MS) {
                    found.addAll(cached.candidates)
                } else {
                    cache.remove(locale to key)
                    missing.add(key)
                }
            }
        }
        if (missing.isNotEmpty()) {
            val fetched = coroutineScope {
                sources.map { source -> async(Dispatchers.IO) {
                    try {
                        source.lookupCandidates(missing, locale, VoiceCorrectionConfig.MAX_CANDIDATES)
                    } catch (error: Exception) {
                        Log.w("VoiceCorrection", "Candidate source unavailable: ${source.sourceIdentifier} (${error.javaClass.simpleName})")
                        emptyList()
                    }
                } }.awaitAll().flatten()
            }
            val grouped = fetched.groupBy { it.phoneticKey }
            cacheLock.withLock {
                for (key in missing) cache[locale to key] = Cached(System.currentTimeMillis(), grouped[key].orEmpty())
                while (cache.size > VoiceCorrectionConfig.CACHE_LIMIT) cache.remove(cache.keys.first())
            }
            found.addAll(fetched)
        }
        val result = fuseForTest(found)
        val duration = elapsed(started)
        if (duration > VoiceCorrectionConfig.RETRIEVAL_BUDGET_MS) {
            Log.w("VoiceCorrection", "Candidate retrieval took ${duration}ms (budget ${VoiceCorrectionConfig.RETRIEVAL_BUDGET_MS}ms)")
        }
        return result
    }

    suspend fun clearCache() = cacheLock.withLock { cache.clear() }

    internal fun fuseForTest(candidates: List<CorrectionCandidate>): List<CorrectionCandidate> {
        fun score(candidate: CorrectionCandidate) = candidate.confidence * (weights[candidate.sourceIdentifier] ?: 0.5)
        val best = hashMapOf<String, CorrectionCandidate>()
        for (candidate in candidates) {
            val key = "${candidate.phoneticKey}|${candidate.term}"
            val previous = best[key]
            if (previous == null || score(candidate) > score(previous)) best[key] = candidate
        }
        return best.values.sortedByDescending(::score).take(VoiceCorrectionConfig.MAX_CANDIDATES)
    }

    fun warmUp() {
        tokens("预热分词词典")
        PhoneticNormalizerRegistry.normalizer("zh")?.normalize("你好")
    }

    private fun tokens(text: String): List<String> = runCatching { segment(text) }.getOrDefault(emptyList())
    private fun elapsed(started: Long): Int = (System.currentTimeMillis() - started).coerceIn(0, Int.MAX_VALUE.toLong()).toInt()
}
