package com.usesenko.app.ui.camera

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
import kotlinx.coroutines.delay
import java.util.Locale

/**
 * Live translation for text lines seen by the camera. A line whose language is
 * already on the device translates there; every other line goes to Senko's
 * model through [online], so pointing at a sign never asks for a download. A
 * language is downloaded only when the user asks ([download]). Results are
 * cached by [CameraLiveText.translationKey], and the newest lines go first.
 */
internal class CameraLiveTranslator(
    /** Translates lines into the named language, in the order given, with an empty string for a line it skipped. */
    private val online: suspend (lines: List<String>, target: String) -> List<String>,
) {
    /** Translation cache keyed by `CameraLiveText.translationKey`. */
    val translations = mutableStateMapOf<String, String>()
    /** Lines already in the target language: highlighted, never labelled. */
    val sameLanguage = mutableStateMapOf<String, Boolean>()
    /** The chosen language, or the one last detected. */
    var sourceLanguage by mutableStateOf<String?>(null); private set
    var problem by mutableStateOf<Int?>(null); private set
    /** Source language whose model is downloading, for the progress pill. */
    var downloading by mutableStateOf<String?>(null); private set
    /** A detected language the device could translate itself once downloaded, for the menu's offer. */
    var downloadable by mutableStateOf<String?>(null); private set
    var target = defaultTarget(); private set
    /** The language the user said the text is in, or null to detect it line by line. */
    var chosenSource: String? = null; private set

    private val pending = ArrayDeque<String>()
    private val forOnline = ArrayDeque<String>()
    private val attempted = HashSet<String>()
    private var visible: Set<String> = emptySet()
    private val wake = Channel<Unit>(Channel.CONFLATED)
    private val identifier = LanguageIdentification.getClient()
    private val translators = HashMap<String, Translator>()
    private val wanted = HashSet<String>()

    fun translation(text: String) = CameraLiveText.translationKey(text)?.let { translations[it] }

    fun submit(lines: List<CameraTextLine>) {
        var added = false
        val keys = HashSet<String>()
        for (line in lines) {
            val key = CameraLiveText.translationKey(line.text) ?: continue
            keys += key
            if (attempted.add(key)) { pending.addLast(key); added = true }
        }
        visible = keys
        if (added) wake.trySend(Unit)
    }

    /** Clears cached results when the target or the chosen source language changes. */
    fun reset(target: String, source: String?) {
        this.target = target
        chosenSource = source
        translators.values.forEach { it.close() }
        translators.clear()
        translations.clear(); sameLanguage.clear(); attempted.clear(); pending.clear(); forOnline.clear()
        sourceLanguage = source; problem = null; downloading = null; downloadable = null
    }

    /** The user's Download for offline use: lines in this language wait for it, then translate on the device. */
    fun download(source: String) {
        wanted += source
        retry()
    }

    fun retry() {
        problem = null
        attempted.clear()
        wake.trySend(Unit)
    }

    /** Runs while Translate is live; cancelling it leaves unfinished lines queued. */
    suspend fun run() {
        wake.trySend(Unit)
        while (wake.receiveCatching().isSuccess) {
            while (pending.isNotEmpty() || forOnline.isNotEmpty()) {
                while (pending.isNotEmpty()) {
                    val key = pending.removeLast()
                    try { translate(key) } catch (cancelled: CancellationException) {
                        pending.addLast(key); throw cancelled
                    } catch (_: Exception) {
                        // The device couldn't (unknown script, a failed model): Senko's model takes the line.
                        forOnline.addLast(key)
                    }
                }
                if (forOnline.isNotEmpty()) translateOnline()
            }
        }
    }

    private suspend fun translate(key: String) {
        val source = chosenSource ?: TranslateLanguage.fromLanguageTag(identifier.identifyLanguage(key).await())
        // No language the device knows: the model needs only the target.
        if (source == null) { forOnline.addLast(key); return }
        sourceLanguage = source
        if (source == target) { sameLanguage[key] = true; return }
        if (!modelsReady(source)) {
            if (source !in wanted) { downloadable = source; forOnline.addLast(key); return }
            downloading = source
            try {
                translator(source).downloadModelIfNeeded(DownloadConditions.Builder().build()).await()
            } catch (cancelled: CancellationException) { throw cancelled
            } catch (_: Exception) {
                wanted -= source
                problem = R.string.camera_translation_download_error
                forOnline.addLast(key)
                return
            } finally { downloading = null }
        }
        if (downloadable == source) downloadable = null
        translations[key] = translator(source).translate(key).await()
        problem = null
    }

    private fun translator(source: String) = translators.getOrPut(source) {
        Translation.getClient(TranslatorOptions.Builder().setSourceLanguage(source).setTargetLanguage(target).build())
    }

    /**
     * Sends the lines still in view to Senko's model, a batch at a time, after a moment for the reader to settle on
     * their text. What the camera has left behind is dropped and asked for again only if it comes back into view.
     */
    private suspend fun translateOnline() {
        delay(350)
        val language = target
        val batch = forOnline.reversed().filter { it in visible }.distinct().take(CameraLiveText.onlineBatch)
        attempted -= forOnline.toSet() - batch.toSet()
        forOnline.clear()
        if (batch.isEmpty()) return
        try {
            val results = online(batch, displayName(language, Locale.ENGLISH))
            if (language != target) return
            batch.zip(results).forEach { (key, text) -> if (text.isNotEmpty()) translations[key] = text }
            if (problem == R.string.camera_translation_online_error) problem = null
        } catch (cancelled: CancellationException) {
            attempted -= batch.toSet(); throw cancelled
        } catch (_: Exception) {
            if (language != target) return
            // Asked for again the next time the reader reports them.
            attempted -= batch.toSet()
            problem = R.string.camera_translation_online_error
            delay(3000)
        }
    }

    private suspend fun modelsReady(source: String): Boolean {
        val manager = RemoteModelManager.getInstance()
        return listOf(source, target).all { manager.isModelDownloaded(TranslateRemoteModel.Builder(it).build()).await() }
    }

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
