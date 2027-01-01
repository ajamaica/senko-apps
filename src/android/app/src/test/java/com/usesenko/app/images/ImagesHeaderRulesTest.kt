package com.usesenko.app.images

import com.usesenko.app.R
import com.usesenko.app.images.ui.ImagesChrome
import com.usesenko.app.images.ui.ImagesImageSizeDraft
import org.junit.Assert.*
import org.junit.Test

/** What the Photos bar and its dialogs say; twins of iOS `ImagesChromeTests` with the same values. */
class ImagesHeaderRulesTest {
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
