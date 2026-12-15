package com.usesenko.app.agent

import android.content.ContextWrapper
import com.usesenko.app.config.ConfigError
import com.usesenko.app.config.ConfigField
import com.usesenko.app.config.ConfigRegistry
import com.usesenko.app.config.ConfigValue
import com.usesenko.app.config.registerSoulBuiltins
import java.io.File
import java.nio.file.Files
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test

/**
 * Drives the real `soul.icon` writer (registered by the Soul builtins) against a SOUL.md in a
 * temporary files folder, so the decision under test is the app's own, not a restatement of it.
 */
class SoulIconConfigEdgeTest {
    private val japanFlag = String(Character.toChars(0x1F1EF)) + String(Character.toChars(0x1F1F5))
    private val keycapOne = "1️⃣"
    private val womanTechnologist = String(Character.toChars(0x1F469)) + "‍" + String(Character.toChars(0x1F4BB))
    private val thumbsUpMedium = String(Character.toChars(0x1F44D)) + String(Character.toChars(0x1F3FD))

    /** Absolute paths that exist on a device but sit outside the folders an icon may come from. */
    private val outsideAllowedRoots = listOf("/etc/passwd", "/data/data/com.usesenko.app/databases/chat.db")

    private lateinit var files: File
    private lateinit var icon: ConfigField
    private lateinit var context: ContextWrapper
    private lateinit var cachedBefore: SoulMetadata

    @Before
    fun registerTheWriter() {
        cachedBefore = SoulStore.cachedMetadata.value
        files = Files.createTempDirectory("soul-icon").toFile()
        context = object : ContextWrapper(null) {
            override fun getFilesDir(): File = files
            override fun getApplicationContext() = this
        }
        // The registry's constructor is private; the app builds one at start-up. Reflection keeps this test off the app's repositories.
        val registry = ConfigRegistry::class.java.getDeclaredConstructor().apply { isAccessible = true }.newInstance()
        registerSoulBuiltins(registry, context)
        icon = registry.resolveField("soul.icon") ?: error("soul.icon is not registered")
        seedIcon()
    }

    private fun seedIcon() = SoulStore.save(context, SoulFile(SoulMetadata.DEFAULT.copy(icon = "🐳"), "body"))

    @After
    fun removeFiles() {
        // Saving is the store's only public way to set its process-wide cached metadata; the file goes with the folder.
        SoulStore.save(context, SoulFile(cachedBefore, "body"))
        files.deleteRecursively()
    }

    private fun storedIcon() = (icon.read() as ConfigValue.Str).value

    private fun assertRefused(raw: String) {
        try {
            icon.write(ConfigValue.Str(raw))
            fail("<$raw> was stored as ${storedIcon()}")
        } catch (_: ConfigError.InvalidValue) {
        }
        assertEquals("<$raw> changed the stored icon", "🐳", storedIcon())
    }

    private fun assertStored(raw: String, expected: String) {
        icon.write(ConfigValue.Str(raw))
        assertEquals("<$raw>", expected, storedIcon())
    }

    @Test
    fun severalEmojiAreRefused() = listOf("⚡🤖", "✨🚀🐳", "🐱🦊").forEach(::assertRefused)

    @Test
    fun wordsAreRefused() = listOf("hello", "abc123", "Senko", "n/a", "null", "undefined").forEach(::assertRefused)

    @Test
    fun cjkTextAndPunctuationAreRefused() = listOf("中", "中文", "。", "！", "——").forEach(::assertRefused)

    @Test
    fun bareDigitsAndSymbolsAreRefused() = listOf("1", "0", "9", "#", "*").forEach(::assertRefused)

    @Test
    fun blankInputClearsTheIcon() = listOf("", "   ", "\t", "\n").forEach { raw ->
        seedIcon()
        assertStored(raw, "")
    }

    @Test
    fun singleEmojiIsStoredTrimmed() {
        assertStored("  ⚡  ", "⚡")
        listOf(japanFlag, keycapOne, womanTechnologist, thumbsUpMedium).forEach { assertStored(it, it) }
    }

    @Test
    fun pickerAndWriterDeliberatelyDiffer() {
        assertEquals("🤖", SoulIcon.normalizeEmojiInput("⚡🤖"))
        assertRefused("⚡🤖")
    }

    @Test
    fun junkImageSourcesNeverDecodeToBytes() {
        val malformed = listOf("data:image/png;base64,!!!not-base64!!!", "data:text/plain,hello", "senko://")
        val remote = listOf("http://example.com/x.png", "https://example.com/x.png")
        (malformed + outsideAllowedRoots + remote).forEach { raw ->
            val source = SoulIcon.classifySource(raw)
            assertTrue("<$raw> gave $source", source is SoulIcon.Source.Unsupported || source is SoulIcon.Source.LinuxPath)
        }
    }

    @Test
    fun pathsOutsideTheAllowedRootsAreRefused() {
        val climbingOrForeign = listOf("/var/senko/../../etc/passwd", "/var/miniswhatever/x.png")
        (outsideAllowedRoots + climbingOrForeign).forEach(::assertRefused)
    }

    @Test
    fun storableValuesSurviveSoulMd() {
        listOf("⚡", japanFlag, womanTechnologist, SoulIcon.DATA_URI_PREFIX + "iVBORw0KGgo=").forEach { value ->
            assertFalse(value.contains('\n'))
            val parsed = SoulMDParser.parse(SoulMDParser.serialize(SoulFile(SoulMetadata.DEFAULT.copy(icon = value), "body")))
            assertEquals(value, parsed.metadata.icon)
            assertEquals("Senko", parsed.metadata.name)
            assertEquals("auto", parsed.metadata.lang)
            assertEquals("body", parsed.body.trim())
        }
    }

    @Test
    fun refusedValuesAreUnsupportedSources() {
        listOf("⚡🤖", "hello", "1", "中文").forEach { raw ->
            assertTrue(raw, SoulIcon.classifySource(raw) is SoulIcon.Source.Unsupported)
        }
    }
}
