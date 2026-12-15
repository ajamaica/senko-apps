package com.usesenko.app.ui.chat

import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.usesenko.app.ui.chat.text.MarkdownRenderPolicy
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class StreamingThrottleTest {
    private class Stream(streaming: Boolean = true) {
        var content by mutableStateOf("a")
        var streaming by mutableStateOf(streaming)
        val published = ArrayList<String>()
    }

    private fun composingPaced(stream: Stream, test: ComposeRuntimeHarness.() -> Unit) = composing({
        val paced = rememberPacedContent(stream.content, stream.streaming).value
        SideEffect { if (stream.published.lastOrNull() != paced) stream.published += paced }
    }, test)

    @Test
    fun `tokens faster than the throttle publish once per interval`() {
        val stream = Stream()
        val interval = MarkdownRenderPolicy.streamingThrottleMs(100)
        val tokens = 200
        val spacing = interval / 20
        composingPaced(stream) {
            repeat(tokens) {
                stream.content += "b"
                recompose()
                advance(spacing)
            }
            val elapsed = tokens * spacing
            val allowed = elapsed / interval + 2
            assertTrue("published ${stream.published.size} of $tokens tokens, allowed $allowed", stream.published.size <= allowed)
            assertTrue("kept publishing: ${stream.published.size}", stream.published.size >= allowed / 2)
        }
    }

    @Test
    fun `the newest text is published when the interval passes`() {
        val stream = Stream()
        composingPaced(stream) {
            stream.content = "ab"
            recompose()
            stream.content = "abc"
            recompose()
            stream.content = "abcd"
            recompose()
            advance(MarkdownRenderPolicy.streamingThrottleMs(4) * 2)
            recompose()
            assertEquals("abcd", stream.published.last())
            assertTrue("abc" !in stream.published)
        }
    }

    @Test
    fun `ending the stream publishes the final text without waiting`() {
        val stream = Stream()
        composingPaced(stream) {
            stream.content = "ab"
            recompose()
            stream.content = "final"
            stream.streaming = false
            recompose()
            recompose()
            assertEquals("final", stream.published.last())
        }
    }

    @Test
    fun `a finished text follows its content at once`() {
        val stream = Stream(streaming = false)
        composingPaced(stream) {
            stream.content = "edited"
            recompose()
            recompose()
            stream.content = "edited again"
            recompose()
            recompose()
            assertEquals(listOf("a", "edited", "edited again"), stream.published)
        }
    }
}
