package com.usesenko.app.ui.camera

import android.content.Context
import android.net.ConnectivityManager
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.google.mlkit.common.model.DownloadConditions
import com.google.mlkit.common.model.RemoteModelManager
import com.google.mlkit.nl.languageid.LanguageIdentification
import com.google.mlkit.nl.translate.TranslateLanguage
import com.google.mlkit.nl.translate.TranslateRemoteModel
import com.google.mlkit.nl.translate.Translation
import com.google.mlkit.nl.translate.Translator
import com.google.mlkit.nl.translate.TranslatorOptions
import com.usesenko.app.R
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.channels.Channel
import java.util.Locale

/**
 * On-device live translation for text lines seen by the camera. Each line's
 * source language is detected separately, results are cached by
 * [CameraLiveText.translationKey], and the newest lines translate first.
 */
internal class CameraLiveTranslator(private val context: Context) {
    /** Translation cache keyed by `CameraLiveText.translationKey`. */
    val translations = mutableStateMapOf<String, String>()
    /** Lines already in the target language: highlighted, never labelled. */
    val sameLanguage = mutableStateMapOf<String, Boolean>()
    var sourceLanguage by mutableStateOf<String?>(null); private set
    var problem by mutableStateOf<Int?>(null); private set
    /** Source language whose model is downloading, for the progress pill. */
    var downloading by mutableStateOf<String?>(null); private set
    /** Source language waiting for consent to download over a metered network. */
    var awaitingConsent by mutableStateOf<String?>(null); private set
    var target = defaultTarget(); private set

    private val pending = ArrayDeque<String>()
    private val parked = ArrayDeque<String>()
    private val attempted = HashSet<String>()
    private val wake = Channel<Unit>(Channel.CONFLATED)
    private val identifier = LanguageIdentification.getClient()
    private val translators = HashMap<String, Translator>()
    private var meteredAllowed = false

    fun translation(text: String) = CameraLiveText.translationKey(text)?.let { translations[it] }

    fun submit(lines: List<CameraTextLine>) {
        var added = false
        for (line in lines) {
            val key = CameraLiveText.translationKey(line.text) ?: continue
            if (attempted.add(key)) { pending.addLast(key); added = true }
        }
        if (added) wake.trySend(Unit)
    }

    /** Clears cached results when the target language changes. */
    fun reset(target: String) {
        this.target = target
        translators.values.forEach { it.close() }
        translators.clear()
        translations.clear(); sameLanguage.clear(); attempted.clear(); pending.clear(); parked.clear()
        sourceLanguage = null; problem = null; downloading = null; awaitingConsent = null
    }

    /** Explicit consent to download language packs over mobile data for this session. */
    fun allowDownload() {
        meteredAllowed = true
        retry()
    }

    fun retry() {
        awaitingConsent = null; problem = null
        while (parked.isNotEmpty()) pending.addLast(parked.removeFirst())
        wake.trySend(Unit)
    }

    /** Runs while Translate is live; cancelling it leaves unfinished lines queued. */
    suspend fun run() {
        wake.trySend(Unit)
        while (wake.receiveCatching().isSuccess) {
            while (pending.isNotEmpty()) {
                val key = pending.removeLast()
                try { translate(key) } catch (cancelled: CancellationException) {
                    pending.addLast(key); throw cancelled
                } catch (_: Exception) {
                    // Leave untranslatable lines (unknown script, unsupported pair) as they are.
                }
            }
        }
    }

    private suspend fun translate(key: String) {
        val tag = identifier.identifyLanguage(key).await()
        val source = TranslateLanguage.fromLanguageTag(tag) ?: return
        sourceLanguage = source
        if (source == target) { sameLanguage[key] = true; return }
        val translator = translators.getOrPut(source) {
            Translation.getClient(TranslatorOptions.Builder().setSourceLanguage(source).setTargetLanguage(target).build())
        }
        if (!modelsReady(source)) {
            if (metered() && !meteredAllowed) { awaitingConsent = source; parked.addLast(key); return }
            downloading = source
            try {
                translator.downloadModelIfNeeded(DownloadConditions.Builder().build()).await()
            } catch (cancelled: CancellationException) { throw cancelled
            } catch (_: Exception) {
                problem = R.string.camera_translation_download_error
                parked.addLast(key)
                return
            } finally { downloading = null }
            // Lines parked behind this download can try again now.
            while (parked.isNotEmpty()) pending.addFirst(parked.removeLast())
        }
        translations[key] = translator.translate(key).await()
        problem = null
    }

    private suspend fun modelsReady(source: String): Boolean {
        val manager = RemoteModelManager.getInstance()
        return listOf(source, target).all { manager.isModelDownloaded(TranslateRemoteModel.Builder(it).build()).await() }
    }

    private fun metered() = context.getSystemService(ConnectivityManager::class.java)?.isActiveNetworkMetered ?: true

    fun close() {
        wake.close()
        translators.values.forEach { it.close() }
        translators.clear()
        identifier.close()
    }

    companion object {
        /** Languages supported by on-device translation, sorted by display name. */
        fun languages(): List<String> = TranslateLanguage.getAllLanguages().sortedBy { displayName(it).lowercase() }

        fun displayName(tag: String, locale: Locale = Locale.getDefault()): String =
            Locale.forLanguageTag(tag).getDisplayLanguage(locale).replaceFirstChar { it.titlecase(locale) }.ifBlank { tag }

        fun defaultTarget(): String = TranslateLanguage.fromLanguageTag(Locale.getDefault().language) ?: TranslateLanguage.ENGLISH
    }
}
