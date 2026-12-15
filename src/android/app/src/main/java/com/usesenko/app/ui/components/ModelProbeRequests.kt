package com.usesenko.app.ui.components

import android.content.Context
import com.usesenko.app.R
import com.usesenko.app.data.model.*
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.provider.ProviderFactory
import com.usesenko.app.provider.openai.OpenAIProvider
import com.usesenko.app.provider.voice.*
import kotlinx.coroutines.*

internal fun applicableKinds(entry: ModelEntry) = probePlan(entry.model.inputModalities.orEmpty(), entry.model.outputModalities.orEmpty())

internal object ProbeRequestText {
    const val greeting = "Hi! I'm setting you up in Senko. Say hello back in one short, friendly sentence."
    const val picture = "A friendly cute mascot logo for an app called Senko, minimalist, centered, soft colors"
    const val speech = "Hi! This is Senko testing text to speech."
    const val transcription = "Hello from Senko, testing speech to text."
}

/** Compatibility entry point used by the UI and provider debug endpoint. */
internal suspend fun performTest(kind: QuickTestKind, entry: ModelEntry, providerRepository: ProviderRepository, context: Context,
                                 clip: suspend () -> ByteArray? = { ModelProbeAudio.synthesize(context, ProbeRequestText.transcription) }): QuickTestState = withContext(Dispatchers.IO) {
    fun failure(resource: Int) = QuickTestState.Failure(context.getString(resource))
    val instance = providerRepository.instance(entry.providerInstanceId) ?: return@withContext failure(R.string.quicktest_provider_not_found)
    val key = providerRepository.usableApiKey(instance) ?: return@withContext failure(R.string.quicktest_no_api_key)
    var fallback = R.string.quicktest_create_provider_failed
    try {
        when (kind) {
            QuickTestKind.TEXT, QuickTestKind.IMAGE_GEN -> {
                val provider = ProviderFactory.create(instance, key, entry.model, context)
                if (kind == QuickTestKind.TEXT) {
                    fallback = R.string.quicktest_request_failed
                    val reply = provider.sendMessage(listOf(LLMMessage(role = LLMMessage.Role.USER, content = ProbeRequestText.greeting)),
                        systemPrompt = null, maxTokens = 128, temperature = null)
                    QuickTestState.TextReply(reply.text.trim().ifEmpty { context.getString(R.string.quicktest_empty_reply) })
                } else {
                    fallback = R.string.quicktest_image_failed
                    val images = provider as? OpenAIProvider ?: return@withContext failure(R.string.quicktest_image_unsupported)
                    val reply = images.generateImage(prompt = ProbeRequestText.picture, n = 1, size = "1024x1024", quality = null)
                    val image = reply.mediaAttachments.firstOrNull { it.type == LLMMediaAttachment.MediaType.IMAGE }
                    image?.let { QuickTestState.ImageReply(it.data) } ?: failure(R.string.quicktest_no_image)
                }
            }
            QuickTestKind.SPEECH_OUT, QuickTestKind.TRANSCRIPTION -> {
                val voice = VoiceProviderFactory.make(instance, key) ?: return@withContext failure(R.string.quicktest_voice_unsupported)
                if (kind == QuickTestKind.SPEECH_OUT) {
                    fallback = R.string.quicktest_speech_failed
                    if (!voice.supportsVoiceOutput) return@withContext failure(R.string.quicktest_voice_unsupported)
                    val data = voice.synthesize(VoiceOutputRequest(input = ProbeRequestText.speech, model = entry.model.id, voice = entry.model.id))
                    if (data.isEmpty()) failure(R.string.quicktest_no_audio) else QuickTestState.AudioReply(data)
                } else {
                    fallback = R.string.quicktest_transcription_failed
                    if (!voice.supportsVoiceInput) return@withContext failure(R.string.quicktest_voice_unsupported)
                    val audio = clip()
                        ?: return@withContext failure(R.string.quicktest_clip_failed)
                    currentCoroutineContext().ensureActive()
                    val reply = voice.transcribe(VoiceInputRequest(audioData = audio, model = entry.baseModel.id, language = "en", resolvedModel = entry.model))
                    val heard = reply.text.trim().ifEmpty { context.getString(R.string.quicktest_empty_transcription) }
                    QuickTestState.TextReply(context.getString(R.string.quicktest_transcript_result, ProbeRequestText.transcription, heard))
                }
            }
        }
    } catch (cancelled: CancellationException) { throw cancelled }
      catch (error: Exception) { QuickTestState.Failure(error.message ?: context.getString(fallback)) }
}
