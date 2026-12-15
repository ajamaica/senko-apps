package com.usesenko.app.speech.correction

import android.content.Context
import android.util.Log
import com.usesenko.app.data.db.ChatDao
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.withContext
import org.json.JSONArray

/** Mines eligible text from user messages without changing the conversation itself. */
class TypedVocabularyBuilder(
    private val context: Context,
    private val db: VoiceCorrectionDb?,
    private val dao: ChatDao,
    private val posTag: (String) -> List<Pair<String, String>>,
    private val segment: (String) -> List<String>,
    private val rank: (String) -> Int?,
) {
    // A build asked for while one runs is dropped, not queued.
    private val buildLock = Mutex()

    suspend fun buildIfNeeded(force: Boolean = false) {
        val store = db ?: return
        val previous = store.metaValue("vocab_last_build_time")?.toDoubleOrNull() ?: 0.0
        if (!force && System.currentTimeMillis() / 1000.0 - previous < 3600.0) return
        build(force)
    }

    suspend fun build(force: Boolean = false) {
        if (!buildLock.tryLock()) return
        try { mine(force) } finally { buildLock.unlock() }
    }

    private suspend fun mine(force: Boolean) = withContext(Dispatchers.IO) {
        val store = db ?: return@withContext
        if (!VoiceCorrectionConsent.isEnabled(context)) return@withContext
        val since = if (force) 0L else store.metaValue("vocab_last_built_at")?.toLongOrNull() ?: 0L
        val messages = try {
            dao.loadUserMessagesSince(since, 500)
        } catch (error: Exception) {
            Log.w("VoiceVocabulary", "Unable to load messages for vocabulary mining: ${error.javaClass.simpleName}")
            return@withContext
        }
        if (messages.isEmpty()) return@withContext
        val normalizer = PhoneticNormalizerRegistry.normalizer("zh") ?: return@withContext
        var newest = since
        for (message in messages) {
            newest = maxOf(newest, message.createdAt)
            val text = stripAttachmentMarkup(extractText(message.partsJson))
            if (text.isEmpty()) continue
            val day = VoiceCorrectionDb.dayKey(message.createdAt / 1000.0)
            for ((term, occurrences, tag) in VocabularyFilter.candidates(text, posTag, segment)) {
                if (VocabularyFilter.evaluate(term, tag, rank) !is VocabularyFilter.Decision.Accepted) continue
                val key = normalizer.normalize(term)
                if (key.isEmpty()) continue
                store.upsertVocabulary(term, key, "zh", tag, rank(term), occurrences, day)
            }
        }
        store.setMetaValue("vocab_last_built_at", newest.toString())
        store.setMetaValue("vocab_last_build_time", (System.currentTimeMillis() / 1000.0).toString())
    }

    internal fun extractText(partsJson: String): String = try {
        val parts = JSONArray(partsJson)
        buildList {
            for (index in 0 until parts.length()) {
                val part = parts.optJSONObject(index) ?: continue
                if (part.optString("type") == "text") {
                    val text = part.optString("text")
                    if (text.isNotEmpty()) add(text)
                }
            }
        }.joinToString("\n")
    } catch (_: Exception) {
        ""
    }

    companion object {
        internal fun stripAttachmentMarkup(text: String): String {
            val opening = "<user-attached-files>"
            val closing = "</user-attached-files>"
            val start = text.indexOf(opening)
            val end = if (start >= 0) text.indexOf(closing, start + opening.length) else -1
            return (if (end >= 0) text.removeRange(start, end + closing.length) else text).trim()
        }
    }
}
