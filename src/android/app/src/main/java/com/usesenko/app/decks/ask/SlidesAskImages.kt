package com.usesenko.app.decks.ask

import com.usesenko.app.SenkoApp
import com.usesenko.app.data.model.LLMMediaAttachment
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.LLMResponse
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.normalizeModalities
import com.usesenko.app.managed.SenkoApiClient
import com.usesenko.app.provider.LLMProvider
import com.usesenko.app.provider.ProviderFactory
import com.usesenko.app.provider.openai.OpenAIProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Where senko_image gets its picture (spec §3.1): the managed `senko-image` model, or a fake in tests. */
interface SlidesImageGenerator {
    /** PNG, JPEG or WebP bytes showing [prompt]. Cancelling the caller cancels the request. */
    suspend fun generate(prompt: String, size: String, quality: String): ByteArray
}

/** No Senko account image model is set up (no managed `senko-image` entry). */
class SlidesImageUnavailable : Exception(SlidesAsk.Refusals.IMAGE_UNAVAILABLE)

/**
 * The managed `senko-image` path the chat reaches through `senko-model-use` (spec §3.1; Global Constraints): the Senko
 * account's image entry, [ProviderFactory.create] for the `senko-managed` instance, and [OpenAIProvider.generateImage], which
 * goes through SenkoApiClient.mediaRequest with its account and billing rules. No other provider. One request per
 * senko_image call: nothing here retries, so a picture is never asked for (or billed) twice. iOS twin:
 * ManagedSlidesImageGenerator in SlidesAskImages.swift.
 */
class ManagedSlidesImageGenerator(
    /** The managed image model's instance and entry; null without a Senko account image model. */
    private val entry: suspend () -> Pair<ProviderInstance, ModelEntry>?,
    /** The request itself: the managed provider's generateImage (tests replace it; it never runs in tests). */
    private val request: suspend (instance: ProviderInstance, model: LLMModel, prompt: String, size: String, quality: String) -> LLMResponse,
    /** The error text when the answer has no picture; DeckModel passes it from the resources (deck_ask_image_empty). */
    private val emptyMessage: String = EMPTY,
) : SlidesImageGenerator {
    /** The app's managed path: [managedEntry] and [managedRequest]. */
    constructor(app: SenkoApp, emptyMessage: String = EMPTY) :
        this({ managedEntry(app) }, { instance, model, prompt, size, quality -> managedRequest(app, instance, model, prompt, size, quality) }, emptyMessage)

    override suspend fun generate(prompt: String, size: String, quality: String): ByteArray {
        val (instance, model) = entry() ?: throw SlidesImageUnavailable()
        val response = request(instance, model.model, prompt, size, quality)
        return response.mediaAttachments.firstOrNull { it.type == LLMMediaAttachment.MediaType.IMAGE }?.data?.takeIf { it.isNotEmpty() }
            ?: throw IllegalStateException(emptyMessage)
    }

    companion object {
        /** The English text for an answer with no picture (iOS "Senko Images answered without a picture."). */
        const val EMPTY = "Senko Images answered without a picture."

        suspend fun managedEntry(app: SenkoApp): Pair<ProviderInstance, ModelEntry>? = withContext(Dispatchers.IO) {
            val repository = app.providerRepositoryOrNull ?: return@withContext null
            val instance = repository.instance(SenkoApiClient.INSTANCE_ID)?.takeIf { it.isEnabled } ?: return@withContext null
            val entry = repository.config.value.modelEntries.firstOrNull { e ->
                e.providerInstanceId == SenkoApiClient.INSTANCE_ID && "image" in (e.model.outputModalities.normalizeModalities() ?: emptyList())
            } ?: return@withContext null
            instance to entry
        }

        /** One generateImage on the managed provider (SenkoApiClient.mediaRequest), n = 1. */
        suspend fun managedRequest(app: SenkoApp, instance: ProviderInstance, model: LLMModel, prompt: String, size: String, quality: String): LLMResponse =
            managedRequest(SenkoApiClient.get(app).configured, { ProviderFactory.create(instance, "", model, app) }, prompt, size, quality)

        /**
         * A build without Senko access ([configured] false; ProviderFactory.create would throw "Senko access is not
         * configured in this build.") has no picture to offer: [SlidesImageUnavailable], as iOS maps
         * SenkoAccountError.unavailable (Task 10 review #6). [provider] is built only when configured.
         */
        internal suspend fun managedRequest(configured: Boolean, provider: () -> LLMProvider, prompt: String, size: String, quality: String): LLMResponse {
            if (!configured) throw SlidesImageUnavailable()
            val openAI = provider() as? OpenAIProvider ?: throw SlidesImageUnavailable()
            return openAI.generateImage(prompt, 1, size, quality)
        }
    }
}

/** "Senko Picture" with .png, .jpg or .webp from the picture's bytes (the engine's import reads the name's extension). */
internal fun pictureName(bytes: ByteArray): String = when {
    bytes.size >= 3 && bytes[0] == 0xFF.toByte() && bytes[1] == 0xD8.toByte() && bytes[2] == 0xFF.toByte() -> "Senko Picture.jpg"
    bytes.size >= 12 && String(bytes, 8, 4, Charsets.US_ASCII) == "WEBP" -> "Senko Picture.webp"
    else -> "Senko Picture.png"
}
