package com.usesenko.app.speech

import android.content.Context
import android.speech.tts.TextToSpeech
import com.usesenko.app.logging.AppLogger
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.util.Locale

/** Discovers installed system voices once a nonempty result is available. */
object SystemTtsVoiceCatalog {
    data class SystemVoice(val name: String, val label: String, val locale: Locale, val networkRequired: Boolean)
    private val discovery = Mutex()
    private var cached: List<SystemVoice> = emptyList()

    suspend fun voices(context: Context): List<SystemVoice> = discovery.withLock {
        if (cached.isNotEmpty()) return@withLock cached
        val ready = CompletableDeferred<Int>()
        val engine = TextToSpeech(context.applicationContext) { status -> ready.complete(status) }
        try {
            val status = withTimeoutOrNull(4_000) { ready.await() }
            val available = if (status == TextToSpeech.SUCCESS) runCatching { engine.voices }.getOrNull() else null
            val displayLocale = Locale.getDefault()
            val result = available.orEmpty()
                .filterNot { TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED in it.features }
                .map { voice ->
                    val locale = voice.locale
                    val suffix = voice.name.substringAfter("-x-", "").substringBefore('-')
                    val label = locale.getDisplayName(displayLocale).ifBlank { locale.toLanguageTag() } +
                        (if (suffix.isNotEmpty()) " · $suffix" else "") +
                        (if (voice.isNetworkConnectionRequired) " ☁" else "")
                    SystemVoice(voice.name, label, locale, voice.isNetworkConnectionRequired)
                }
                .sortedWith(compareBy<SystemVoice> { priority(it.locale.language, displayLocale.language) }
                    .thenBy { it.locale.toLanguageTag() }.thenBy { it.label })
            AppLogger.info("SystemTtsVoiceCatalog", "System voice discovery returned ${result.size} voices (status=$status)")
            cached = result
            result
        } finally {
            runCatching { engine.shutdown() }
        }
    }

    private fun priority(language: String, preferred: String): Int = when (language) {
        preferred -> 0
        "en" -> 1
        "zh" -> 2
        else -> 3
    }
}
