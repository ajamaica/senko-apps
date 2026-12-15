package com.usesenko.app.ui.settings

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/** The provider page's manual bearer token editor, held across a rotation. Made-up text only. */
class ManualTokenEditorTest {
    @Test fun fix9_theEditorAndItsDraftBelongToOneProviderAndOutliveTheComposition() {
        val editors = ManualTokenEditors()
        val first = editors.of("provider-a")
        first.begin()
        first.draft = "made-up-token"
        // What the page finds again after a rotation: the same editor, still open, with its draft.
        assertSame(first, editors.of("provider-a"))
        assertTrue(editors.of("provider-a").editing)
        assertEquals("made-up-token", editors.of("provider-a").draft)
        // Another provider's page starts clean.
        val second = editors.of("provider-b")
        assertNotSame(first, second)
        assertFalse(second.editing)
        assertEquals("", second.draft)
    }

    @Test fun fix9_beginningOpensEmptyAndClosingDropsTheDraft() {
        val editor = ManualTokenEditors().of("provider-a")
        editor.draft = "left over"
        editor.begin()
        assertEquals("", editor.draft)
        editor.draft = "made-up-token"
        editor.close()
        assertFalse(editor.editing)
        assertEquals("", editor.draft)
    }

    @Test fun fix8_onlyProviderTypesWithACredentialManagerOfferAManualToken() {
        val offered = com.usesenko.app.data.model.ProviderType.entries.filter {
            com.usesenko.app.auth.OAuthManager.hasCredentialManager(it)
        }
        assertEquals(
            listOf("anthropic", "openAI", "xAI", "kimiCode"),
            offered.map { it.name },
        )
    }
}
