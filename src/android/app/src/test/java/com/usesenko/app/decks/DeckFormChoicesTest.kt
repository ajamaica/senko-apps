package com.usesenko.app.decks

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** A form's choices from the catalog's galleries (DeckFormChoices) and what a picked one is sent as (DeckParameters). */
class DeckFormChoicesTest {
    private val galleries = JSONObject()
        .put("slides", JSONArray().put(JSONObject().put("name", 0).put("label", "1. Intro")).put(JSONObject().put("name", 1).put("label", "2. Plan")))
        .put("guides", JSONArray())
        .put("designIdeas", JSONArray(listOf("titleLeft", "pictureFull")))
        .put("themes", JSONArray().put(JSONObject().put("name", "Office")))
        .put("layouts", JSONArray().put(JSONObject().put("id", 12).put("name", "Title Slide")))

    private fun field(key: String, gallery: String? = null, options: List<String>? = null, optional: Boolean = false) =
        JSONObject().put("key", key).put("label", key).put("type", "choice").also {
            if (gallery != null) it.put("gallery", gallery)
            if (options != null) it.put("options", JSONArray(options))
            if (optional) it.put("optional", true)
        }

    @Test fun aNumericNameStaysANumber() {
        val choices = DeckFormChoices.of(field("slide", "slides"), galleries)
        assertEquals(listOf("1. Intro", "2. Plan"), choices.map { it.label })
        assertEquals(listOf<Any>(0L, 1L), choices.map { it.value })
        assertEquals(listOf("0", "1"), choices.map { it.id })
        val control = JSONObject().put("id", "insert.zoom").put("fields", JSONArray().put(field("slide", "slides")))
        assertEquals("""{"slide":1}""", DeckParameters.build(control, mapOf("slide" to choices[1].value)).toString())
    }

    @Test fun aGalleryOfPlainStringsOffersThem() {
        val choices = DeckFormChoices.of(field("theme", "designIdeas"), galleries)
        assertEquals(listOf<Any>("titleLeft", "pictureFull"), choices.map { it.value })
        val named = DeckFormChoices.of(field("theme", "themes"), galleries)
        assertEquals(listOf<Any>("Office"), named.map { it.value })
        assertEquals(listOf<Any>(12L), DeckFormChoices.of(field("layout", "layouts"), galleries).map { it.value })
    }

    @Test fun aFieldWithOptionsAndAGalleryOffersWhatTheGalleryHasNow() {
        val both = field("idea", "designIdeas", options = listOf("titleLeft", "pictureFull", "split"))
        assertEquals(listOf<Any>("titleLeft", "pictureFull"), DeckFormChoices.of(both, galleries).map { it.value })
        val control = JSONObject().put("id", "design.applyIdea").put("fields", JSONArray().put(both))
        assertEquals("""{"idea":"pictureFull"}""", DeckParameters.build(control, mapOf("idea" to "pictureFull")).toString())
    }

    @Test fun anEmptyOrMissingGalleryOffersNothing() {
        assertTrue(DeckFormChoices.of(field("guide", "guides"), galleries).isEmpty())
        assertTrue(DeckFormChoices.of(field("guide", "nothing"), galleries).isEmpty())
        assertTrue(DeckFormChoices.of(field("guide", "guides"), null).isEmpty())
        assertEquals(listOf<Any>("a", "b"), DeckFormChoices.of(field("kind", options = listOf("a", "b")), null).map { it.value })
    }

    @Test fun anOptionalChoiceLeftUnsetIsNotSent() {
        val control = JSONObject().put("id", "shape.action").put("fields", JSONArray().put(field("slide", "slides", optional = true)).put(field("kind", options = listOf("a"))))
        val sent = DeckParameters.build(control, mapOf("kind" to "a"))
        assertFalse(sent.has("slide"))
        assertEquals("a", sent.getString("kind"))
        assertEquals(3L, DeckFormChoices.whole(3.0))
        assertEquals(2.5, DeckFormChoices.whole(2.5))
    }
}
