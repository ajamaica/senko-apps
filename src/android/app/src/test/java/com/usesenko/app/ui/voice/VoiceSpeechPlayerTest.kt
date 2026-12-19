package com.usesenko.app.ui.voice

import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class VoiceSpeechPlayerTest {
    @Test fun shortTextStaysSingleChunk() {
        assertEquals(listOf("Hola, ¿cómo estás?"), VoiceSpeechChunks.chunks("Hola, ¿cómo estás?"))
        assertEquals(emptyList<String>(), VoiceSpeechChunks.chunks("  \n "))
    }

    @Test fun longTextSplitsAtBoundariesUnderBackendLimit() {
        val sentence = "This is a clear sentence with natural pacing. "
        val long = sentence.repeat(150)
        val chunks = VoiceSpeechChunks.chunks(long)
        assertTrue(chunks.size > 1)
        assertTrue(chunks.first().length <= VoiceSpeechChunks.FIRST_MAX_CHARS)
        chunks.drop(1).forEach { assertTrue(it.length <= VoiceSpeechChunks.NEXT_MAX_CHARS) }
        assertTrue(chunks.all { it.length <= 5000 })
    }

    @Test fun playsSynthesizedClipsInOrderAndReturnsNullWhenComplete() = runBlocking {
        val firstSentence = "a".repeat(150) + "."
        val secondSentence = "b".repeat(150) + "."
        val synthesized = mutableListOf<String>()
        val played = mutableListOf<String>()
        val player = VoiceSpeechPlayer(playClip = { bytes -> played.add(String(bytes)) })

        val fallback = player.speak("$firstSentence $secondSentence") { chunk ->
            synthesized.add(chunk)
            "audio:$chunk".toByteArray()
        }

        assertNull(fallback)
        assertEquals(listOf(firstSentence, secondSentence), synthesized)
        assertEquals(listOf("audio:$firstSentence", "audio:$secondSentence"), played)
    }

    @Test fun synthesisFailureReturnsRemainingUnsaidTextForFallback() = runBlocking {
        val firstSentence = "a".repeat(150) + "."
        val secondSentence = "b".repeat(150) + "."
        val played = mutableListOf<String>()
        val player = VoiceSpeechPlayer(playClip = { bytes -> played.add(String(bytes)) })

        var calls = 0
        val fallback = player.speak("$firstSentence $secondSentence") { chunk ->
            calls++
            if (calls == 2) throw IOException("quota")
            "clip:$chunk".toByteArray()
        }

        assertEquals(listOf("clip:$firstSentence"), played)
        assertEquals(secondSentence, fallback)
    }

    @Test fun emptyAudioFallsBackToDeviceTTS() = runBlocking {
        var played = 0
        val player = VoiceSpeechPlayer(playClip = { played++ })

        val fallback = player.speak("Hello") { ByteArray(0) }

        assertEquals("Hello", fallback)
        assertEquals(0, played)
    }

    @Test fun stopDuringSynthesisReturnsNullWithoutFallbackOrCancellingCaller() = runBlocking {
        val entered = CompletableDeferred<Unit>()
        val gate = CompletableDeferred<ByteArray>()
        var played = 0
        val player = VoiceSpeechPlayer(playClip = { played++ })

        val spoken = async {
            player.speak("Hello") {
                entered.complete(Unit)
                gate.await()
            }
        }
        entered.await()
        player.stop()
        gate.complete("late".toByteArray())

        assertNull(spoken.await())
        assertEquals(0, played)
    }
}
