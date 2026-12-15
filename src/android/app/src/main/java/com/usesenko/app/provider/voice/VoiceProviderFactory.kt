package com.usesenko.app.provider.voice

import android.util.Log
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType

/** Voice eligibility and construction use the same route and stored credential. */
object VoiceProviderFactory {
    private val routing = VoiceProviderRouting()

    fun make(instance: ProviderInstance, apiKey: String?): VoiceProvider? = routing.make(instance, apiKey)
    fun supports(instance: ProviderInstance, apiKey: String?): Boolean = routing.supports(instance, apiKey)

    /** Xunfei credentials are appId;key;secret, with whitespace and empty segments ignored. */
    fun splitCompound(value: String?): List<String> {
        if (value.isNullOrEmpty()) return emptyList()
        return value.split(';').map { it.trim() }.filter { it.isNotEmpty() }
    }
}

/** Resolve a deferred constructor; capability queries never instantiate a provider or log creation. */
internal class VoiceProviderRouting(
    private val construct: (() -> VoiceProvider) -> VoiceProvider = { it() },
) {
    private enum class Route(vararg val markers: String) {
        GROQ("groq.com"), ALIBABA("dashscope"), MINIMAX("minimax"),
        DOUBAO("openspeech.bytedance", "volcano"), XUNFEI("xfyun"), MIMO("xiaomimimo"),
        ELEVENLABS("elevenlabs"), AZURE("tts.speech.microsoft.com"), DEEPGRAM("deepgram"),
        OPENAI, OPENROUTER, XAI, GEMINI,
    }

    fun make(instance: ProviderInstance, apiKey: String?): VoiceProvider? =
        prepare(instance, apiKey)?.let(construct)

    fun supports(instance: ProviderInstance, apiKey: String?): Boolean = prepare(instance, apiKey) != null

    private fun prepare(instance: ProviderInstance, apiKey: String?): (() -> VoiceProvider)? {
        if (instance.id == com.usesenko.app.managed.SenkoApiClient.INSTANCE_ID) return { SenkoManagedVoiceProvider() }
        val custom = instance.customBaseURL
        val normalized = custom.orEmpty().lowercase()
        // Keep ordered substring matching: changing vendor detection changes request protocols.
        val route = when (instance.providerType) {
            ProviderType.openAI, ProviderType.openAIResponses ->
                Route.entries.firstOrNull { route -> route.markers.any { it in normalized } } ?: Route.OPENAI
            ProviderType.openRouter -> Route.OPENROUTER
            ProviderType.xAI -> Route.XAI
            ProviderType.gemini -> Route.GEMINI
            ProviderType.anthropic -> Route.MINIMAX.takeIf { "minimax" in normalized }
            ProviderType.kimiCode, ProviderType.antigravity, ProviderType.unsupported, ProviderType.onDevice -> null
        } ?: return null
        val id = instance.id
        return when (route) {
            Route.XUNFEI -> {
                val parts = VoiceProviderFactory.splitCompound(apiKey)
                if (parts.size < 3) null else ({ XunfeiVoiceProvider(id, parts[0], parts[1], parts[2]) })
            }
            Route.DOUBAO -> ({
                Log.i("VoiceFactory", "Doubao voice provider: base=${com.usesenko.app.util.SecretRedaction.address(normalized.toString())} keyLen=${apiKey?.length ?: -1}")
                DoubaoVoiceProvider(id, apiKey)
            })
            Route.AZURE -> ({ AzureTTSVoiceProvider(id, custom.orEmpty().removeSuffix("/cognitiveservices"), apiKey) })
            Route.GROQ -> ({ GroqVoiceProvider(id, custom.orEmpty(), apiKey) })
            Route.ALIBABA -> ({ AlibabaVoiceProvider(id, custom.orEmpty(), apiKey) })
            Route.MINIMAX -> ({ MiniMaxVoiceProvider(id, custom.orEmpty(), apiKey) })
            Route.MIMO -> ({ MimoVoiceProvider(id, custom.orEmpty(), apiKey) })
            Route.ELEVENLABS -> ({ ElevenLabsVoiceProvider(id, custom.orEmpty(), apiKey) })
            Route.DEEPGRAM -> ({ DeepgramVoiceProvider(id, custom.orEmpty(), apiKey) })
            Route.OPENAI -> ({ VoiceProvider(id, custom ?: "https://api.openai.com", apiKey) })
            Route.OPENROUTER -> ({ OpenRouterVoiceProvider(id, custom ?: "https://openrouter.ai/api", apiKey) })
            Route.XAI -> ({ XAIVoiceProvider(id, custom ?: "https://api.x.ai", apiKey) })
            Route.GEMINI -> ({ GeminiVoiceProvider(id, custom ?: "https://generativelanguage.googleapis.com/v1beta", apiKey) })
        }
    }
}

private class SenkoManagedVoiceProvider : VoiceProvider("senko-managed", "") {
    override val supportsVoiceInput: Boolean get() = false
    override suspend fun synthesize(request: VoiceOutputRequest): ByteArray =
        com.usesenko.app.managed.SenkoApiClient.mediaRequest("audio/speech",
            org.json.JSONObject().put("model", "senko-voice").put("input", request.input).put("voice", "default"))
}
