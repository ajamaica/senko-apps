package com.usesenko.app.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.BeforeClass
import org.junit.Test
import java.io.File

/**
 * Counts with the bundled cl100k_base vocabulary match iOS
 * (SharedFormatsCharacterizationTests) and OpenAI tiktoken.
 */
class BPETokenizerVocabularyTest {
    companion object {
        @BeforeClass @JvmStatic fun loadVocabulary() {
            // Gradle runs unit tests from the module directory; the asset is copied from iOS.
            val file = generateSequence(File("").absoluteFile) { it.parentFile }
                .map { File(it, "src/ios/Shared/cl100k_base.tiktoken") }
                .first { it.isFile }
            assertTrue(file.inputStream().use { BPETokenizer.loadVocabulary(it) })
        }
    }

    @Test fun matchesIosCharacterizationCounts() {
        val cases = listOf(
            "" to 0,
            "hello world" to 2,
            "The quick brown fox jumps over the lazy dog." to 10,
            "你好，世界" to 6,
            "func main() {\n    print(\"hi\")\n}\n" to 10,
            "senko://settings/logs?tab=config-audit" to 10,
            "I'm   spaced\t\tout\n\n\nok" to 8,
            "12345678901" to 4,
            "🦊🦊" to 6,
        )
        for ((text, expected) in cases) assertEquals(text, expected, BPETokenizer.countTokens(text))
    }

    @Test fun matchesTiktokenOnPatternEdges() {
        val cases = listOf(
            "We'LL see" to 4,
            " 　x" to 3,
            "x  \n  y" to 4,
            "١٢٣٤" to 8,
            "a".repeat(5000) to 625,
        )
        for ((text, expected) in cases) assertEquals(text.take(20), expected, BPETokenizer.countTokens(text))
    }

    @Test fun longRunsStayFast() {
        val text = "a".repeat(200_000) + " " + "x9".repeat(50_000) + "\n".repeat(1000) + "😀".repeat(20_000)
        val started = System.nanoTime()
        assertEquals(165_032, BPETokenizer.countTokens(text))
        assertTrue((System.nanoTime() - started) / 1_000_000 < 5_000)
    }
}
