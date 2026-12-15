package com.usesenko.app.ui.voice

import android.content.Context
import android.net.ConnectivityManager
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.google.mlkit.common.model.DownloadConditions
import com.google.mlkit.common.model.RemoteModelManager
import com.google.mlkit.nl.languageid.LanguageIdentification
import com.google.mlkit.nl.languageid.LanguageIdentificationOptions
import com.google.mlkit.nl.translate.TranslateLanguage
import com.google.mlkit.nl.translate.TranslateRemoteModel
import com.google.mlkit.nl.translate.Translation
import com.google.mlkit.nl.translate.Translator
import com.google.mlkit.nl.translate.TranslatorOptions
import com.usesenko.app.ui.camera.await
import kotlinx.coroutines.CancellationException

/** What on-device translation managed; anything but [Done] lets the caller fall back to the cloud. */
internal sealed interface OnDeviceResult {
    data class Done(val text: String) : OnDeviceResult
    /** The pair isn't available on device. */
    data object Unsupported : OnDeviceResult
    /** A language pack must download over a metered network first. */
    data class NeedsConsent(val language: String) : OnDeviceResult
    data object Failed : OnDeviceResult
}

/** On-device translation and language ID for Voice, sharing ML Kit's language packs with the camera. */
internal class VoiceTranslator(private val context: Context) {
    /** Language pack downloading right now, for the banner. */
    var downloading by mutableStateOf<String?>(null); private set
    private var meteredAllowed = false
    private val identifier = LanguageIdentification.getClient(
        LanguageIdentificationOptions.Builder().setConfidenceThreshold(0.5f).build())
    private val translators = HashMap<Pair<String, String>, Translator>()

    fun allowMeteredDownloads() { meteredAllowed = true }

    /** Most likely language of [text] and its confidence, or null when undetermined. */
    suspend fun identify(text: String): Pair<String, Float>? = try {
        identifier.identifyPossibleLanguages(text).await()
            .filter { it.languageTag != "und" }
            .maxByOrNull { it.confidence }
            ?.let { it.languageTag to it.confidence }
    } catch (cancelled: CancellationException) { throw cancelled } catch (_: Exception) { null }

    suspend fun translate(text: String, sourceTag: String, targetTag: String): OnDeviceResult {
        val source = TranslateLanguage.fromLanguageTag(VoiceLanguageCatalog.translateCode(sourceTag)) ?: return OnDeviceResult.Unsupported
        val target = TranslateLanguage.fromLanguageTag(VoiceLanguageCatalog.translateCode(targetTag)) ?: return OnDeviceResult.Unsupported
        if (source == target) return OnDeviceResult.Done(text)
        return try {
            val translator = translators.getOrPut(source to target) {
                Translation.getClient(TranslatorOptions.Builder().setSourceLanguage(source).setTargetLanguage(target).build())
            }
            if (!modelsReady(source, target)) {
                if (metered() && !meteredAllowed) return OnDeviceResult.NeedsConsent(if (isDownloaded(source)) target else source)
                downloading = if (isDownloaded(source)) target else source
                try { translator.downloadModelIfNeeded(DownloadConditions.Builder().build()).await() }
                finally { downloading = null }
            }
            OnDeviceResult.Done(translator.translate(text).await())
        } catch (cancelled: CancellationException) { throw cancelled } catch (_: Exception) { OnDeviceResult.Failed }
    }

    private suspend fun isDownloaded(code: String) =
        RemoteModelManager.getInstance().isModelDownloaded(TranslateRemoteModel.Builder(code).build()).await()

    private suspend fun modelsReady(source: String, target: String) = isDownloaded(source) && isDownloaded(target)

    private fun metered() = context.getSystemService(ConnectivityManager::class.java)?.isActiveNetworkMetered ?: true

    fun close() {
        translators.values.forEach { it.close() }
        translators.clear()
        identifier.close()
    }

    companion object {
        fun translateCodes(): Set<String> = TranslateLanguage.getAllLanguages().toSet()
    }
}
