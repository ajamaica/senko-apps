package com.usesenko.app.images

import com.usesenko.app.R
import com.usesenko.app.images.ui.ImagesChrome
import com.usesenko.app.images.ui.ImagesHeaderItem
import com.usesenko.app.images.ui.ImagesImageSizeDraft
import org.junit.Assert.*
import org.junit.Test

/** The Photos header rules; twins of iOS `ImagesChromeTests` with the same values. */
class ImagesHeaderRulesTest {
    @Test fun headerItemsIncludeAsk() {
        val all = listOf(ImagesHeaderItem.UNDO, ImagesHeaderItem.REDO, ImagesHeaderItem.ASK, ImagesHeaderItem.SHARE, ImagesHeaderItem.MORE)
        val noRedo = listOf(ImagesHeaderItem.UNDO, ImagesHeaderItem.ASK, ImagesHeaderItem.SHARE, ImagesHeaderItem.MORE)
        // Done's checkmark, the gap and the capsule (five 48dp slots, 4dp inset each end) in the editor's 12dp margins.
        assertEquals(2 * 12 + 48 + 8 + 5 * 48 + 2 * 4, ImagesChrome.REDO_MIN_WIDTH_DP)
        assertEquals(all, ImagesChrome.headerItems(ImagesChrome.REDO_MIN_WIDTH_DP))
        for (width in listOf(360, 393, 411, 600, 1280)) assertEquals("$width", all, ImagesChrome.headerItems(width))
        assertEquals(noRedo, ImagesChrome.headerItems(ImagesChrome.REDO_MIN_WIDTH_DP - 1))
        assertEquals(noRedo, ImagesChrome.headerItems(280))
        // Share stays in the bar at every width; Ask always follows Undo (and Redo).
        for (width in 200..1400) {
            val items = ImagesChrome.headerItems(width)
            assertTrue("$width", ImagesHeaderItem.SHARE in items)
            assertEquals("$width", items.indexOf(ImagesHeaderItem.SHARE) - 1, items.indexOf(ImagesHeaderItem.ASK))
        }
        assertEquals(5 * 48 + 8, ImagesChrome.trailingWidth(all))
        assertEquals(4 * 48 + 8, ImagesChrome.trailingWidth(noRedo))
    }

    @Test fun doneShowsItsLabelWhereItFits() {
        // Margins + labelled Done (label + its chrome, at least the button's 58dp) + gap + the capsule ≤ width.
        assertEquals(58f, ImagesChrome.doneWidth(4f), 0f)
        assertEquals(36f + 48f, ImagesChrome.doneWidth(36f), 0f)
        val english = 36f
        val fits = (2 * 12 + 36 + 48 + 8 + 5 * 48 + 2 * 4)
        assertTrue(ImagesChrome.doneShowsLabel(fits, english))
        assertFalse(ImagesChrome.doneShowsLabel(fits - 1, english))
        // A longer word needs more room; the checkmark alone always fits from the five-item width.
        assertFalse(ImagesChrome.doneShowsLabel(360, 56f))
        assertTrue(ImagesChrome.doneShowsLabel(411, 56f))
        assertFalse(ImagesChrome.doneShowsLabel(ImagesChrome.REDO_MIN_WIDTH_DP, english))
        // Narrower than the five items, the four-item bar is what Done has to fit beside.
        assertTrue(ImagesChrome.doneShowsLabel(ImagesChrome.REDO_MIN_WIDTH_DP - 1, 4f))
    }

    @Test fun saveStateCopy() {
        assertEquals(R.string.editor_saved, ImagesChrome.saveState(busy = false, saved = true, failed = false))
        assertEquals(R.string.editor_editing, ImagesChrome.saveState(busy = true, saved = true, failed = false))
        assertEquals(R.string.editor_editing, ImagesChrome.saveState(busy = false, saved = false, failed = false))
        assertEquals(R.string.editor_not_saved, ImagesChrome.saveState(busy = false, saved = true, failed = true))
        assertEquals(R.string.editor_not_saved, ImagesChrome.saveState(busy = true, saved = false, failed = true))
    }

    @Test fun renameTitleValidation() {
        assertEquals("Sunset", ImagesChrome.validTitle("  Sunset \n"))
        assertNull(ImagesChrome.validTitle(""))
        assertNull(ImagesChrome.validTitle("   \n\t"))
    }

    @Test fun imageSizeDraftValidationAndAspectLock() {
        var draft = ImagesImageSizeDraft.of(4032, 3024)
        assertEquals("4032", draft.width); assertEquals("3024", draft.height)
        assertTrue(draft.locked)
        draft = draft.setWidth("2016")
        assertEquals("1512", draft.height)
        assertEquals(2016 to 1512, draft.size)
        draft = draft.setHeight("756")
        assertEquals("1008", draft.width)
        draft = draft.withLocked(false).setWidth("500")
        assertEquals("756", draft.height)
        for (bad in listOf("0", "abc", "16385", "")) {
            val typed = draft.setWidth(bad)
            assertNull(bad, typed.size)
            assertEquals(bad, R.string.images_size_range, typed.message)
        }
        draft = draft.setWidth("16384").setHeight("1")
        assertNotNull(draft.size); assertNull(draft.message)
    }
}
