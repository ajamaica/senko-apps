package com.usesenko.app.ui.preview

import android.net.Uri
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.deeplink.DeepLinkAction
import com.usesenko.app.deeplink.DeepLinkHandler
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class PreviewLinkInstrumentedTest {
    @Test fun linkRoundTripsThroughTheDeepLinkParser() {
        val link = WebPreviewShortcut.previewLink("abc", "/workspace/a b.html", "A & B")
        assertEquals("senko", link.scheme)
        assertEquals("session", link.authority)
        assertEquals(DeepLinkAction.OpenHtmlPreview("abc", "/workspace/a b.html", "A & B"), DeepLinkHandler.parse(Uri.parse(link.toString())))
    }

    @Test fun graphemesThatJvmRulesCannotSeeStayWhole() {
        val flag = "🇲🇽"
        assertEquals(PreviewShortcutRules.Monogram(flag, true), PreviewShortcutRules.monogram(flag + " mx"))
        val family = "👨‍👩‍👧"
        assertEquals(family, PreviewShortcutRules.monogram(family).glyph)
        assertEquals("a".repeat(19), PreviewShortcutRules.truncated("a".repeat(19) + family, 20))
    }
}
