package com.usesenko.app.decks.office

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Final review I2: Relink offers the deck's linked media only, carrying the media item's id (not the shape's). iOS twin: SlidesPlaybackTests. */
class SlidesPlaybackTest {
    /** A slide with a video shape (id 3) showing media item 7, which is linked; item 8 is embedded. */
    private val state = JSONObject(
        """
        {"slide": {"shapes": [{"id": 3, "kind": "video", "name": "Video 3", "media": {"id": 7, "video": true}}]},
         "document": {"media": [{"id": 7, "name": "clip.mp4", "type": "video/mp4", "linked": true},
                                {"id": 8, "name": "embedded.mp4", "type": "video/mp4", "linked": false}]}}
        """.trimIndent(),
    )

    @Test fun relinkListsOnlyLinkedMediaByItsMediaId() {
        assertEquals(listOf(SlidesPlayback.Relink(7, "clip.mp4")), SlidesPlayback.relinkable(state))
    }

    @Test fun nothingLinkedOffersNoRelink() {
        assertTrue(SlidesPlayback.relinkable(JSONObject()).isEmpty())
        val embedded = JSONObject(state.toString())
        embedded.getJSONObject("document").getJSONArray("media").getJSONObject(0).put("linked", false)
        assertTrue(SlidesPlayback.relinkable(embedded).isEmpty())
    }

    @Test fun playbackIsAvailableForSlideMediaOrGifs() {
        assertTrue(SlidesPlayback.available(state))
        assertFalse(SlidesPlayback.available(JSONObject()))
        assertTrue(SlidesPlayback.available(JSONObject("""{"gifs": [{"id": 4}]}""")))
    }
}
