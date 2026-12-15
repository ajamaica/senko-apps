package com.usesenko.app.ui.util

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.style.TextDecoration
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class UrlLinkifierInstrumentedTest {
    private fun AnnotatedString.links() = getLinkAnnotations(0, length).map { it.item as LinkAnnotation.Url }

    @Test fun emptyTextStaysEmpty() {
        assertEquals("", linkifyUrls("", {}).text)
    }

    @Test fun textKeepsItsOrderAroundMixedLinks() {
        val source = "see https://a.example/x and http://b.example, then done"
        val result = linkifyUrls(source, {})
        assertEquals(source, result.text)
        assertEquals(listOf("https://a.example/x", "http://b.example"), result.links().map { it.url })
    }

    @Test fun bareHostStaysPlainAndInsideTheNextRun() {
        val source = "example.com then https://a.example"
        val result = linkifyUrls(source, {})
        assertEquals(source, result.text)
        assertEquals(listOf("https://a.example"), result.links().map { it.url })
        assertEquals(source.indexOf("https"), result.getLinkAnnotations(0, source.length).single().start)
    }

    @Test fun uppercaseSchemeLinks() {
        assertEquals(listOf("HTTPS://A.EXAMPLE"), linkifyUrls("go HTTPS://A.EXAMPLE", {}).links().map { it.url })
    }

    @Test fun trailingTextSurvives() {
        assertEquals("https://a.example/x rest", linkifyUrls("https://a.example/x rest", {}).text)
    }

    @Test fun listenerReceivesTheExactMatch() {
        val opened = mutableListOf<String>()
        val link = linkifyUrls("go https://a.example/x?y=1 now", opened::add).links().single()
        link.linkInteractionListener!!.onClick(link)
        assertEquals(listOf("https://a.example/x?y=1"), opened)
    }

    @Test fun linksAreUnderlinedInTheGivenColour() {
        val style = linkifyUrls("https://a.example", {}, Color.Red).links().single().styles!!.style!!
        assertEquals(Color.Red, style.color)
        assertTrue(style.textDecoration == TextDecoration.Underline)
    }
}
