package com.usesenko.app.provider.voice

import com.usesenko.app.data.model.LLMModel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class OpenRouterVoiceRoutingTest {

    private val openRouter = OpenRouterVoiceProvider("test-instance", "https://openrouter.ai/api", "sk-test")

    private fun model(id: String) = LLMModel(id = id, displayName = id, provider = "OpenRouter")

    @Test
    fun `only dedicated transcription models skip chat based recognition`() {
        val expected = mapOf(
            "openai/whisper-1" to false,
            "openai/gpt-4o-transcribe" to false,
            "openai/gpt-4o-mini-transcribe" to false,
            "deepgram/nova-3" to false,
            "amazon/nova-2-lite-v1" to true,
            "google/gemini-3.6-flash" to true,
            "openai/gpt-audio-mini" to true,
            "somevendor/brand-new-speech-chat" to true,
        )
        expected.forEach { (id, chat) -> assertEquals(id, chat, openRouter.usesChatBasedASR(model(id))) }
    }

    @Test
    fun `the base provider does not assume chat recognition`() {
        assertFalse(VoiceProvider("i", "https://x", null).usesChatBasedASR(model("somevendor/brand-new-speech-chat")))
    }

    private fun ByteArray.ascii(from: Int, length: Int) = String(copyOfRange(from, from + length), Charsets.US_ASCII)

    private fun ByteArray.littleEndianInt(at: Int): Int =
        (0 until 4).fold(0) { acc, i -> acc or ((this[at + i].toInt() and 0xFF) shl (8 * i)) }

    @Test
    fun `pcm is wrapped in a mono 16-bit wav header`() {
        val wav = VoiceProvider.wrapPcm16InWav(ByteArray(480), 24000)
        assertEquals("RIFF", wav.ascii(0, 4))
        assertEquals("WAVE", wav.ascii(8, 4))
        assertEquals(44 + 480, wav.size)
        assertEquals(24000, wav.littleEndianInt(24))
        assertEquals(48000, wav.littleEndianInt(28))
        assertEquals(480, wav.littleEndianInt(40))
    }
}
