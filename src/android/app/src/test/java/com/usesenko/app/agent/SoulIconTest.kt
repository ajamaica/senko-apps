package com.usesenko.app.agent

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SoulIconTest {
    private val keycapOne = "1️⃣"
    private val japanFlag = String(Character.toChars(0x1F1EF)) + String(Character.toChars(0x1F1F5))
    private val womanTechnologist = String(Character.toChars(0x1F469)) + "‍" + String(Character.toChars(0x1F4BB))
    private val thumbsUpMedium = String(Character.toChars(0x1F44D)) + String(Character.toChars(0x1F3FD))

    private fun frontMatter(vararg fields: Pair<String, String>, body: String = "body text") =
        (listOf("---") + fields.map { (key, value) -> "$key: \"$value\"" } + listOf("---", "", body)).joinToString("\n")

    @Test
    fun plainCharactersAreNotEmoji() {
        val plain = ('0'..'9').map(Char::toString) + listOf("#", "*", "a", "Z", "中", "。", "!", " ")
        plain.forEach { assertFalse("<$it>", SoulIcon.isEmojiGlyph(it)) }
    }

    @Test
    fun composedSequencesAreEmoji() {
        listOf(keycapOne, japanFlag, womanTechnologist, thumbsUpMedium).forEach { assertTrue("<$it>", SoulIcon.isEmojiGlyph(it)) }
    }

    @Test
    fun composedSequencesAreOneCluster() {
        listOf(japanFlag, womanTechnologist, keycapOne).forEach { assertEquals("<$it>", 1, SoulIcon.graphemeClusters(it).size) }
    }

    @Test
    fun inputKeepsTheLastEmoji() {
        mapOf(
            "⚡" to "⚡", "✨" to "✨", "⚡🤖" to "🤖", "✨🤖🐳" to "🐳",
            "abc123" to "", "hello" to "", "中文" to "", "" to "", "abc⚡123" to "⚡",
        ).forEach { (input, expected) -> assertEquals("<$input>", expected, SoulIcon.normalizeEmojiInput(input)) }
    }

    @Test
    fun suggestionsAreSixteenSingleEmoji() {
        assertEquals(16, SoulIcon.SUGGESTED_EMOJI.size)
        SoulIcon.SUGGESTED_EMOJI.forEach { emoji ->
            assertEquals(emoji, 1, SoulIcon.graphemeClusters(emoji).size)
            assertTrue(emoji, SoulIcon.isEmojiGlyph(emoji))
            assertEquals(emoji, SoulIcon.normalizeEmojiInput(emoji))
        }
    }

    @Test
    fun opaqueImagesAreNotARejection() {
        val names = SoulIcon.Rejection.values().map { it.name }
        assertFalse(names.contains("OPAQUE"))
        assertTrue(names.containsAll(listOf("UNREADABLE", "TOO_LARGE")))
    }

    @Test
    fun imageConstantsMatchTheOtherPlatform() {
        assertEquals(0.22f, SoulIcon.CORNER_RADIUS_FRACTION, 0.0001f)
        assertEquals(64 * 1024, SoulIcon.MAX_DATA_URI_CHARS)
    }

    @Test
    fun onlyPngDataUrisCount() {
        assertTrue(SoulIcon.isDataUri("data:image/png;base64,iVBORw0KGgo="))
        listOf("⚡", "", "data:image/jpeg;base64,xxx").forEach { assertFalse("<$it>", SoulIcon.isDataUri(it)) }
    }

    @Test
    fun defaultSoulWritesNoIconLine() {
        val text = SoulMDParser.serialize(SoulFile(SoulMetadata.DEFAULT, "body"))
        assertFalse(text.contains("icon:"))
        listOf("name:", "style:", "lang:").forEach { assertTrue(it, text.contains(it)) }
    }

    @Test
    fun emojiIconIsQuotedAndReadBack() {
        val text = SoulMDParser.serialize(SoulFile(SoulMetadata.DEFAULT.copy(icon = "⚡"), "body"))
        assertTrue(text, text.contains("icon: \"⚡\""))
        assertEquals("⚡", SoulMDParser.parse(text).metadata.icon)
    }

    @Test
    fun dataUriIconSurvivesItsColon() {
        val icon = SoulIcon.DATA_URI_PREFIX + "iVBORw0KGgoAAAANSUhEUgAAAAEAAAAB"
        val parsed = SoulMDParser.parse(SoulMDParser.serialize(SoulFile(SoulMetadata.DEFAULT.copy(icon = icon), "body"))).metadata.icon
        assertEquals(icon, parsed)
        assertTrue(SoulIcon.isDataUri(parsed))
    }

    @Test
    fun clearedIconDisappearsFromTheFile() {
        val withIcon = SoulMDParser.serialize(SoulFile(SoulMetadata.DEFAULT.copy(icon = "🚀"), "body"))
        assertTrue(withIcon.contains("icon:"))
        val parsed = SoulMDParser.parse(withIcon)
        val cleared = SoulMDParser.serialize(parsed.copy(metadata = parsed.metadata.copy(icon = "")))
        assertFalse(cleared.contains("icon:"))
        assertEquals("", SoulMDParser.parse(cleared).metadata.icon)
    }

    @Test
    fun fileWithoutIconKeyHasNoIcon() {
        val parsed = SoulMDParser.parse(frontMatter("name" to "Senko", "style" to "", "lang" to "auto"))
        assertEquals("", parsed.metadata.icon)
        assertEquals("Senko", parsed.metadata.name)
    }

    @Test
    fun unknownKeysAreTolerated() {
        val parsed = SoulMDParser.parse(frontMatter("name" to "Senko", "icon" to "⚡", "somethingNew" to "value", "lang" to "auto"))
        assertEquals("⚡", parsed.metadata.icon)
        assertEquals("Senko", parsed.metadata.name)
    }
}
