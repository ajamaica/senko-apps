package com.usesenko.app.speech

import org.junit.Assert.*
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder

class SpeechCoreContractTest {
    @Test fun streamingThousandsSeparatorWaitsEvenInLongReplies() {
        val prefix = "a".repeat(60) + " 2,"
        val buffer = StringBuilder(prefix)
        assertTrue(SpeechSentenceSplitter.extractCompleteSentences(buffer).isEmpty())
        buffer.append("345.")
        assertTrue(SpeechSentenceSplitter.extractCompleteSentences(buffer).isEmpty())
        assertEquals(listOf(prefix + "345."), SpeechSentenceSplitter.extractCompleteSentences(buffer, false))
    }

    @Test fun aLargeReplyCanBeEnabledMidStreamWithoutLosingSentences() {
        val buffer = StringBuilder("Hello.".repeat(30_000))
        val sentences = SpeechSentenceSplitter.extractCompleteSentences(buffer)
        assertEquals(30_000, sentences.size)
        assertTrue(sentences.all { it == "Hello." })
        assertEquals("", buffer.toString())
    }

    @Test fun fencedCodeWaitsAndIsNeverEmittedAsSpeech() {
        val buffer = StringBuilder("Before ```kotlin\nsecret")
        assertTrue(SpeechSentenceSplitter.extractCompleteSentences(buffer).isEmpty())
        buffer.append("``` after.")
        assertEquals(listOf("Before", "after."), SpeechSentenceSplitter.extractCompleteSentences(buffer))
        assertEquals("", buffer.toString())
    }

    @Test fun finalFlushDiscardsAnUnfinishedFence() {
        val buffer = StringBuilder("Before ```kotlin\nsecret")
        assertEquals(listOf("Before"), SpeechSentenceSplitter.extractCompleteSentences(buffer, false))
        assertEquals("", buffer.toString())
    }

    @Test fun longUtterancesUseTheLastPauseWithinSixtyCharacters() {
        val buffer = StringBuilder("First, second," + "a".repeat(80))
        assertEquals(listOf("First, second,"), SpeechSentenceSplitter.extractCompleteSentences(buffer))
        assertEquals("a".repeat(80), buffer.toString())
    }

    @Test fun numberedLinkFormatsExcludeMarkdownTitles() {
        assertEquals("Go to example.test", VoiceTextSanitizer.sanitize("![](https://example.test \"Chart\")",
            VoiceTextSanitizer.LinkPhrases("Go to %1\$s", "link")))
    }

    @Test fun invalidSampleRatesReturnZeroEvenWithoutPayload() {
        for (rate in listOf(0, -1, -16000)) {
            assertEquals(0f, WavSegmentMerger.totalSeconds(emptyList(), rate), 0f)
            assertEquals(0f, WavSegmentMerger.totalSeconds(listOf(ByteArray(50)), rate), 0f)
        }
    }

    @Test fun streamedDecimalWaitsForTheNextChunk() {
        val buffer = StringBuilder("It costs 3.")
        assertTrue(SpeechSentenceSplitter.extractCompleteSentences(buffer).isEmpty())
        buffer.append("25. Next")
        assertEquals(listOf("It costs 3.25."), SpeechSentenceSplitter.extractCompleteSentences(buffer))
        assertEquals(" Next", buffer.toString())
    }

    @Test fun finishedNumericSentenceIsReleased() {
        val buffer = StringBuilder("Count 3.")
        assertEquals(listOf("Count 3."), SpeechSentenceSplitter.extractCompleteSentences(buffer, false))
        assertEquals("", buffer.toString())
    }

    @Test fun multipleScriptsAndEmptyLinesPreserveTheUnfinishedSuffix() {
        val buffer = StringBuilder("\n你好。\nHello!  rest")
        assertEquals(listOf("你好。", "Hello!"), SpeechSentenceSplitter.extractCompleteSentences(buffer))
        assertEquals("  rest", buffer.toString())
        assertTrue(SpeechSentenceSplitter.isIntraNumberSeparator("٣.٥", 1))
        assertFalse(SpeechSentenceSplitter.isIntraNumberSeparator("a.b", 1))
    }

    @Test fun emptyLinkLabelsUseLocalizedPhrases() {
        val phrases = VoiceTextSanitizer.LinkPhrases("Open %s", "a link")
        assertEquals("Open example.test and a link", VoiceTextSanitizer.sanitize("[](https://www.example.test/a) and [](https://)", phrases))
        assertEquals("Read this", VoiceTextSanitizer.sanitize("[Read this](https://example.test)"))
    }

    @Test fun markupAndSymbolsDoNotReachSpeech() {
        assertEquals("Title\n\nText café", VoiceTextSanitizer.sanitize("# Title\n```kotlin\nignored()\n```\n**Text** 😀 café"))
        assertEquals("foo_bar_baz soft", VoiceTextSanitizer.sanitize("foo_bar_baz _soft_"))
    }

    @Test fun paragraphSpacingSurvivesNormalization() {
        assertEquals("one\n\n\nnext", VoiceTextSanitizer.sanitize("  one  \n\n\n next  "))
        assertEquals("a\tb\r\nc", VoiceTextSanitizer.sanitize("a\tb\r\nc"))
    }

    @Test fun oneUsableSegmentKeepsBytesAndIdentity() {
        val raw = ByteArray(51) { it.toByte() }
        assertSame(raw, WavSegmentMerger.merge(listOf(ByteArray(44), raw, byteArrayOf())))
        assertNull(WavSegmentMerger.merge(listOf(ByteArray(44), ByteArray(43))))
    }

    @Test fun mergingPatchesSizesAndAppendsPayloadsWithoutChangingInputs() {
        val first = ByteArray(48) { it.toByte() }
        val second = ByteArray(50) { (100 + it).toByte() }
        val snapshot = first.copyOf()
        val joined = WavSegmentMerger.merge(listOf(first, second))!!
        assertEquals(54, joined.size)
        val sizes = ByteBuffer.wrap(joined).order(ByteOrder.LITTLE_ENDIAN)
        assertEquals(46, sizes.getInt(4))
        assertEquals(10, sizes.getInt(40))
        assertArrayEquals(first.copyOfRange(44, 48) + second.copyOfRange(44, 50), joined.copyOfRange(44, 54))
        assertArrayEquals(snapshot, first)
    }

    @Test fun durationUsesPayloadBytesAndRequestedPcmRate() {
        assertEquals(1f, WavSegmentMerger.totalSeconds(listOf(ByteArray(32044), ByteArray(43))), 0f)
        assertEquals(0.5f, WavSegmentMerger.totalSeconds(listOf(ByteArray(32044)), 32000), 0f)
    }
}
