package com.usesenko.app.provider.voice

import com.usesenko.app.provider.gemini.GeminiRequests
import com.usesenko.app.provider.gemini.GeminiRequests.geminiKey
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject

class GeminiVoiceProvider(providerId: String, baseURL: String, apiKey: String?) : VoiceProvider(providerId, baseURL, apiKey) {
    companion object {
        private val voices = setOf("Kore", "Puck", "Charon", "Fenrir", "Aoede", "Leda", "Orus", "Zephyr")
    }
    override val supportsVoiceInput: Boolean get() = false
    override fun defaultVoiceOutputModel() = "gemini-2.5-flash-preview-tts"

    override fun buildVoiceOutputRequest(request: VoiceOutputRequest): Request {
        val voice = request.voice?.takeIf { it in voices } ?: "Kore"
        val config = JSONObject().put("responseModalities", JSONArray().put("AUDIO"))
            .put("speechConfig", JSONObject().put("voiceConfig", JSONObject()
                .put("prebuiltVoiceConfig", JSONObject().put("voiceName", voice))))
        val payload = JSONObject().put("contents", JSONArray().put(JSONObject()
            .put("parts", JSONArray().put(JSONObject().put("text", request.input)))))
            .put("generationConfig", config)
        // The default base already ends in /v1beta; add it only for a custom host without it.
        val own = effectiveBaseURL()
        val path = own.substringBefore('?')
        val base = if ("/v1beta" in path) own else path.trimEnd('/') + "/v1beta" + own.removePrefix(path)
        val url = GeminiRequests.url(base, "models/${request.model ?: defaultVoiceOutputModel()}:generateContent")
        return Request.Builder().url(url).geminiKey(apiKey)
            .post(payload.toString().toRequestBody("application/json; charset=utf-8".toMediaType())).build()
    }

    override suspend fun synthesize(request: VoiceOutputRequest): ByteArray =
        voiceResponses.geminiAudio(executeRequest(buildVoiceOutputRequest(request)))
}

class AzureTTSVoiceProvider(providerId: String, baseURL: String, apiKey: String?) : VoiceProvider(providerId, baseURL, apiKey) {
    override val supportsVoiceInput: Boolean get() = false
    override fun defaultVoiceOutputModel() = "azure-tts"
    /** A voice that speaks the app's language (its locale is the app's, see LocaleWrap), else English. */
    override fun defaultVoiceOutputVoice() = azureDefaultVoice(java.util.Locale.getDefault())

    override fun buildVoiceOutputRequest(request: VoiceOutputRequest): Request {
        val voice = request.voice ?: defaultVoiceOutputVoice()
        val language = voice.split('-').let { if (it.size >= 2) it.take(2).joinToString("-") else "en-US" }
        val text = request.input.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
        val ssml = "<speak version=\"1.0\" xmlns=\"http://www.w3.org/2001/10/synthesis\" xml:lang=\"$language\"><voice name=\"$voice\">$text</voice></speak>"
        return Request.Builder().url("${effectiveBaseURL()}/cognitiveservices/v1")
            .header("X-Microsoft-OutputFormat", "audio-24khz-48kbitrate-mono-mp3")
            .also { if (!apiKey.isNullOrEmpty()) it.header("Ocp-Apim-Subscription-Key", apiKey) }
            .post(ssml.toRequestBody("application/ssml+xml; charset=utf-8".toMediaType())).build()
    }
}

/** Azure's neural voice for [locale]'s language, one per language the app ships; English for any other. */
internal fun azureDefaultVoice(locale: java.util.Locale): String {
    val region = locale.country.uppercase()
    return when (locale.language) {
        "zh" -> when {
            region == "HK" || region == "MO" -> "zh-HK-HiuMaanNeural"
            region == "TW" || locale.script == "Hant" -> "zh-TW-HsiaoChenNeural"
            else -> "zh-CN-XiaoxiaoNeural"
        }
        "en" -> if (region == "GB") "en-GB-SoniaNeural" else "en-US-JennyNeural"
        "pt" -> if (region == "PT") "pt-PT-RaquelNeural" else "pt-BR-FranciscaNeural"
        "ar" -> "ar-SA-ZariyahNeural"
        "de" -> "de-DE-KatjaNeural"
        "es" -> "es-ES-ElviraNeural"
        "fil", "tl" -> "fil-PH-BlessicaNeural"
        "fr" -> "fr-FR-DeniseNeural"
        "hi" -> "hi-IN-SwaraNeural"
        "id", "in" -> "id-ID-GadisNeural"
        "it" -> "it-IT-ElsaNeural"
        "ja" -> "ja-JP-NanamiNeural"
        "ko" -> "ko-KR-SunHiNeural"
        "ms" -> "ms-MY-YasminNeural"
        "nl" -> "nl-NL-ColetteNeural"
        "pl" -> "pl-PL-ZofiaNeural"
        "ro" -> "ro-RO-AlinaNeural"
        "ru" -> "ru-RU-SvetlanaNeural"
        "th" -> "th-TH-PremwadeeNeural"
        "tr" -> "tr-TR-EmelNeural"
        "uk" -> "uk-UA-PolinaNeural"
        "vi" -> "vi-VN-HoaiMyNeural"
        else -> "en-US-JennyNeural"
    }
}
