package com.usesenko.app.data

import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.hasImageInput
import com.usesenko.app.data.model.normalizeModalityName
import org.junit.Assert.assertEquals
import org.junit.Test

/** A model reads images itself when any of its input modalities, however spelled, is "image". */
class NativeVisionModalityTest {
    private fun model(inputs: List<String>?) = LLMModel("test-model", "Test Model", "test", inputModalities = inputs)

    @Test fun imageInputTable() {
        val rows = listOf(
            listOf("text", "image_input") to true,
            listOf("text", "image") to true,
            listOf("text") to false,
            listOf("text", "audio") to false,
            listOf("Image_Input") to true,
            listOf("IMAGE") to true,
            emptyList<String>() to false,
        )
        for ((inputs, expected) in rows) assertEquals(inputs.toString(), expected, model(inputs).hasImageInput)
    }

    @Test fun unspecifiedModalitiesMeanNoImages() {
        assertEquals(false, LLMModel("x", "x", "p").hasImageInput)
    }

    @Test fun modalityNamesAreNormalised() {
        val rows = mapOf("image_input" to "image", "image" to "image", "text_output" to "text", "AUDIO_INPUT" to "audio")
        for ((raw, expected) in rows) assertEquals(raw, expected, raw.normalizeModalityName())
    }
}
