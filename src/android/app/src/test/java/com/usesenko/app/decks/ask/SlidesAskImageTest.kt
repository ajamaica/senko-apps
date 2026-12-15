package com.usesenko.app.decks.ask

import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.LLMResponse
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.fail
import org.junit.Test

/**
 * senko_image's picture source (spec §3.1, §6): the managed generator says when there is no Senko image model or no
 * picture in the answer, and picture names follow the bytes. What the picture does on the deck (one step, Stop, stale
 * retries) is SlidesEditorHostTest's; the old card loop's picture tests went with SlidesAskModel (phase 3 Task 8).
 */
class SlidesAskImageTest {
    private fun imageEntry() = ProviderInstance("senko-managed", "Senko", ProviderType.openAI, ProviderCredential.apiKey) to
        ModelEntry("senko-managed", LLMModel("senko-image", "Senko Images", "openai", outputModalities = listOf("image")))

    @Test fun noSenkoAccountIsUnavailable() = runTest {
        val noEntry = ManagedSlidesImageGenerator(entry = { null }, request = { _, _, _, _, _ -> error("never asked") })
        try {
            noEntry.generate("x", "1024x1024", "auto")
            fail("no managed image model: unavailable")
        } catch (_: SlidesImageUnavailable) {
        }
    }

    @Test fun anEmptyAnswerIsAFailedPicture() = runTest {
        val images = ManagedSlidesImageGenerator(entry = { imageEntry() }, request = { _, _, _, _, _ -> LLMResponse("", null, null) })
        try {
            images.generate("x", "1024x1024", "auto")
            fail("an answer with no picture: failed")
        } catch (e: IllegalStateException) {
            assertEquals(ManagedSlidesImageGenerator.EMPTY, e.message)
        }
    }

    /** The text for an empty answer comes from the app's resources (DeckModel passes it). */
    @Test fun anEmptyAnswerSaysTheGivenText() = runTest {
        val images = ManagedSlidesImageGenerator(entry = { imageEntry() }, request = { _, _, _, _, _ -> LLMResponse("", null, null) }, emptyMessage = "Kein Bild.")
        try {
            images.generate("x", "1024x1024", "auto")
            fail("an answer with no picture: failed")
        } catch (e: IllegalStateException) {
            assertEquals("Kein Bild.", e.message)
        }
    }

    /** Review #6: a build without Senko access offers no picture, and no provider is built. */
    @Test fun aBuildWithoutSenkoAccessIsUnavailable() = runTest {
        try {
            ManagedSlidesImageGenerator.managedRequest(false, { error("never built") }, "x", "1024x1024", "auto")
            fail("not configured: unavailable")
        } catch (_: SlidesImageUnavailable) {
        }
        val images = ManagedSlidesImageGenerator(entry = { imageEntry() },
            request = { _, _, prompt, size, quality -> ManagedSlidesImageGenerator.managedRequest(false, { error("never built") }, prompt, size, quality) })
        try {
            images.generate("A mountain", "1024x1024", "auto")
            fail("not configured: unavailable")
        } catch (_: SlidesImageUnavailable) {
        }
    }

    @Test fun pictureNamesFollowTheBytes() {
        assertEquals("Senko Picture.png", pictureName(ScriptedSlidesImageGenerator.PNG))
        assertEquals("Senko Picture.jpg", pictureName(byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0xFF.toByte(), 0)))
        assertEquals("Senko Picture.webp", pictureName("RIFF\u0000\u0000\u0000\u0000WEBPVP8 ".toByteArray(Charsets.US_ASCII)))
    }
}
