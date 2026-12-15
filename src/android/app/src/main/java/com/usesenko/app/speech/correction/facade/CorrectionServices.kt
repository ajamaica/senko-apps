package com.usesenko.app.speech.correction

import android.content.Context
import android.util.Log
import com.usesenko.app.SenkoApp
import com.usesenko.app.data.db.AppDatabase
import com.usesenko.app.shared.TextSegmenter
import com.usesenko.app.ui.chat.ChatMessage
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/** Process-wide wiring for local correction, learning, and conversation context. */
object VoiceCorrection {
    private data class Services(
        val database: VoiceCorrectionDb,
        val segmenter: TextSegmenter,
        val frequency: BackgroundWordFrequency,
        val recorder: VoiceCorrectionRecorder,
        val vocabulary: TypedVocabularyBuilder?,
        val engine: VoiceCorrectionEngine?,
    )
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    @Volatile private var initialized = false
    @Volatile private var services: Services? = null

    @Synchronized fun ensureInitialized(context: Context) {
        if (initialized) return
        initialized = true
        val application = context.applicationContext
        val database = VoiceCorrectionDb.getInstance(application) ?: return
        val segmenter = TextSegmenter.getInstance(application)
        val frequency = BackgroundWordFrequency.getInstance(application)
        val app = (application as? SenkoApp)?.takeIf { it.subsystemsReady() }
        val dao = runCatching { app?.database?.chatDao() ?: AppDatabase.getInstance(application).chatDao() }.getOrNull()
        val engine = app?.let {
            VoiceCorrectionEngine(
                listOf(ConfusionDictionarySource(database), TypedVocabularySource(database)),
                LlmCorrectionStrategy(application, it.providerRepository), database,
                segmenter::segment, { VoiceCorrectionConsent.isEnabled(application) },
            )
        }
        services = Services(database, segmenter, frequency,
            VoiceCorrectionRecorder(application, database, segmenter::segment),
            dao?.let { TypedVocabularyBuilder(application, database, it, segmenter::posTag, segmenter::segment, frequency::rank) },
            engine)
    }

    fun engine(context: Context): VoiceCorrectionEngine? {
        ensureInitialized(context)
        return services?.engine
    }

    fun warmUp(context: Context) {
        ensureInitialized(context)
        scope.launch { services?.engine?.warmUp() }
    }

    fun buildConversationContext(context: Context, messages: List<ChatMessage>): ConversationContext {
        ensureInitialized(context)
        val current = services ?: return ConversationContext.EMPTY
        return CorrectionContextBuilder.build(toSourceMessages(messages), current.segmenter::segment, current.frequency::rank)
    }

    internal fun toSourceMessages(messages: List<ChatMessage>): List<CorrectionSourceMessage> = messages.mapNotNull { message ->
        val role = when (message.role) {
            "user" -> CorrectionSourceMessage.Role.USER
            "assistant" -> CorrectionSourceMessage.Role.ASSISTANT
            else -> return@mapNotNull null
        }
        val prose = if (role == CorrectionSourceMessage.Role.ASSISTANT) {
            message.toolBlocks.filter { it.isText }.map { it.content }.filter(String::isNotBlank)
                .joinToString("\n").ifBlank { message.content }
        } else message.content
        val text = TypedVocabularyBuilder.stripAttachmentMarkup(prose)
        if (text.isBlank()) null else CorrectionSourceMessage(role, text)
    }

    fun captureTranscriptEdit(context: Context, before: String, after: String, locale: String = "zh") {
        ensureInitialized(context)
        launchLearning { recorder.recordTranscriptEdit(before, after, locale) }
    }

    fun captureTextInputEdit(context: Context, before: String, after: String, locale: String = "zh") {
        ensureInitialized(context)
        launchLearning { recorder.recordTextInputEdit(before, after, locale) }
    }

    fun captureSuggestionAccepted(context: Context, original: String, corrected: String, summary: String) {
        ensureInitialized(context)
        launchLearning { recorder.recordSuggestionAccepted(original, corrected, summary) }
    }

    fun mineVocabularyIfNeeded(context: Context) {
        ensureInitialized(context)
        launchLearning { vocabulary?.buildIfNeeded() }
    }

    fun clearAllData(context: Context) {
        ensureInitialized(context)
        launchLearning { database.clearAll(); engine?.clearCache() }
    }

    suspend fun counts(context: Context): Map<String, Int> {
        ensureInitialized(context)
        return services?.database?.counts().orEmpty()
    }

    private fun launchLearning(operation: suspend Services.() -> Unit) {
        val current = services ?: return
        scope.launch {
            try { current.operation() }
            catch (error: Exception) { Log.w("VoiceCorrection", "Local correction operation failed: ${error.javaClass.simpleName}") }
        }
    }
}
