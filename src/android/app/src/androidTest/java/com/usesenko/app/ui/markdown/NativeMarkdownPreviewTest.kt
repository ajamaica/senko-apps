package com.usesenko.app.ui.markdown

import android.content.ClipboardManager
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.graphics.Bitmap
import android.media.AudioManager
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.sp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.After
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID

@RunWith(AndroidJUnit4::class)
class NativeMarkdownPreviewTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private val source = mutableStateOf("")
    private val visible = mutableStateOf(true)
    private val dark = mutableStateOf(false)
    private val font = mutableStateOf(14f)
    private val intents = mutableListOf<Intent>()
    private val files by lazy { File(ui.activity.cacheDir, "shared/md-preview-${UUID.randomUUID()}").apply { mkdirs() } }
    private fun show(markdown: String) {
        source.value = markdown
        val context = object : ContextWrapper(ui.activity) {
            override fun startActivity(intent: Intent) { intents += intent }
        }
        ui.setContent {
            CompositionLocalProvider(LocalContext provides context) {
                SenkoTheme(darkTheme = dark.value) {
                    if (visible.value) SelectionContainer {
                        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
                            MarkdownText(source.value, color = MaterialTheme.colorScheme.onSurfaceVariant,
                                style = TextStyle(fontSize = font.value.sp, lineHeight = (font.value * 1.4f).sp))
                        }
                    }
                }
            }
        }
        ui.waitForIdle()
    }
    private fun text(value: String) = ui.onNodeWithText(value)
    private fun tag(value: String) = ui.onNodeWithTag("preview.$value")
    private fun waitFor(condition: () -> Boolean) = ui.waitUntil(15_000, condition)
    private fun layout(node: SemanticsNodeInteraction): TextLayoutResult {
        val results = mutableListOf<TextLayoutResult>()
        node.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(results) }
        return results.single()
    }
    private fun audio(name: String = "tone.wav", seconds: Int = 4): File {
        val bytes = seconds * 16000 * 2
        val data = ByteBuffer.allocate(44 + bytes).order(ByteOrder.LITTLE_ENDIAN)
        data.put("RIFF".toByteArray()).putInt(36 + bytes).put("WAVEfmt ".toByteArray()).putInt(16)
            .putShort(1).putShort(1).putInt(16000).putInt(32000).putShort(2).putShort(16)
            .put("data".toByteArray()).putInt(bytes)
        return File(files, name).apply { writeBytes(data.array()) }
    }
    @After fun clean() {
        ui.runOnIdle { visible.value = false }
        ui.waitForIdle()
        files.deleteRecursively()
    }

    @Test fun proseKeepsFormattingAndRespondsToThemeAndTypeSize() {
        show("# Header\n\nPlain **bold** and *italic* with `code`.\n\n> Quote\n\n7. Seven\n8. Eight\n\n- [x] Done\n- [ ] Pending")
        text("Header").assertIsDisplayed()
        assertEquals(24.sp * 1.3f, layout(text("Header")).layoutInput.style.lineHeight)
        val prose = ui.onNodeWithText("Plain bold and italic", substring = true)
        val before = layout(prose)
        assertEquals(14.sp, before.layoutInput.style.fontSize)
        assertTrue(before.layoutInput.text.spanStyles.any { it.item.fontWeight == androidx.compose.ui.text.font.FontWeight.Bold })
        ui.runOnIdle { dark.value = true; font.value = 22f }; ui.waitForIdle()
        val after = layout(prose)
        assertEquals(22.sp, after.layoutInput.style.fontSize)
        assertNotEquals(before.layoutInput.style.color, after.layoutInput.style.color)
        text("Quote").performScrollTo().assertIsDisplayed()
        text("7.").performScrollTo().assertIsDisplayed()
        text("Eight").performScrollTo().assertIsDisplayed()
        text("Done").performScrollTo().assertIsDisplayed()
        text("Pending").performScrollTo().assertIsDisplayed()
    }

    @Test fun fencedCodeCopiesLiteralWhitespaceAndWideTablesScroll() {
        show("```swift\n  let value = 7\n  print(value)\n```\n\n| Left | Center | Right | Far |\n|---|:---:|---:|---|\n| one | two | three | four |")
        ui.onNodeWithContentDescription(ui.activity.getString(R.string.markdown_copy_code)).performClick()
        ui.runOnIdle {
            val clipboard = ui.activity.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
            assertEquals("  let value = 7\n  print(value)", clipboard.primaryClip!!.getItemAt(0).text.toString())
        }
        tag("table").performScrollTo().assertIsDisplayed()
        tag("table").performTouchInput { swipeLeft() }
        text("Far").assertIsDisplayed(); text("four").assertIsDisplayed()
    }

    @Test fun nativeLinksDispatchThroughTheExistingExternalRoute() {
        show("[Open guide](https://example.test/guide)")
        text("Open guide").performTouchInput { click(center) }
        waitFor { intents.isNotEmpty() }
        assertEquals(Intent.ACTION_VIEW, intents.single().action)
        assertEquals("https://example.test/guide", intents.single().dataString)
        assertTrue(intents.single().flags and Intent.FLAG_ACTIVITY_NEW_TASK != 0)
    }

    @Test fun mathInHeadingsAndTablesRendersWithoutPlaceholderText() {
        show("# Formula \\(x^2\\)\n\n| Math |\n|---|\n| \\(y^2\\) |\n\n- Formula \\(z^2\\)")
        val first = ui.activity.getString(R.string.markdown_math_a11y, "x^2")
        val second = ui.activity.getString(R.string.markdown_math_a11y, "y^2")
        waitFor { ui.onAllNodesWithContentDescription(first).fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithContentDescription(first).assertIsDisplayed()
        waitFor { ui.onAllNodesWithContentDescription(second).fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithContentDescription(second).performScrollTo().assertIsDisplayed()
        val third = ui.activity.getString(R.string.markdown_math_a11y, "z^2")
        waitFor { ui.onAllNodesWithContentDescription(third).fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithContentDescription(third).performScrollTo().assertIsDisplayed()
        ui.onAllNodes(hasText("MATH", substring = true)).assertCountEquals(0)
    }

    @Test fun imagesLoadAndVideoOpensAReadableNativeChooserUri() {
        val image = File(files, "square.png")
        Bitmap.createBitmap(32, 32, Bitmap.Config.ARGB_8888).apply {
            eraseColor(android.graphics.Color.RED)
            image.outputStream().use { compress(Bitmap.CompressFormat.PNG, 100, it) }; recycle()
        }
        val video = File(files, "red-blue.mp4")
        InstrumentationRegistry.getInstrumentation().context.assets.open("native-media/red-blue.mp4").use { input ->
            video.outputStream().use { input.copyTo(it) }
        }
        show("![Square](${image.path})\n\n![Video frame](${video.path})")
        waitFor {
            runCatching {
                val pixels = ui.onNodeWithContentDescription("Square").captureToImage().toPixelMap()
                val center = pixels[pixels.width / 2, pixels.height / 2]
                center.red > .9f && center.green < .2f && center.blue < .2f
            }.getOrDefault(false)
        }
        waitFor { ui.onAllNodesWithContentDescription("Video frame").fetchSemanticsNodes().isNotEmpty() }
        tag("video").performScrollTo().performClick()
        assertEquals(Intent.ACTION_CHOOSER, intents.single().action)
        @Suppress("DEPRECATION") val view = intents.single().getParcelableExtra<Intent>(Intent.EXTRA_INTENT)!!
        assertEquals("video/*", view.type); assertEquals("content", view.data!!.scheme)
        assertTrue(view.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION != 0)
        ui.activity.contentResolver.openInputStream(view.data!!)!!.use { assertTrue(it.read() >= 0) }
    }

    @Test fun audioPlaysPausesReplacesSourceAndStopsWhenRemoved() {
        val manager = ui.activity.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        show("![Audio fixture](${audio().path})")
        waitFor { ui.onAllNodesWithText("0:00 / 0:04").fetchSemanticsNodes().isNotEmpty() }
        tag("audio").performClick()
        waitFor { manager.isMusicActive }
        ui.onNodeWithContentDescription(ui.activity.getString(R.string.media_pause)).assertExists()
        tag("audio").performClick(); waitFor { !manager.isMusicActive }
        ui.runOnIdle { source.value = "![Second](${audio("second.wav", 2).path})" }
        waitFor { ui.onAllNodesWithText("0:00 / 0:02").fetchSemanticsNodes().isNotEmpty() }
        tag("audio").performClick(); waitFor { manager.isMusicActive }
        ui.runOnIdle { visible.value = false }; ui.waitForIdle()
        waitFor { !manager.isMusicActive }
    }

    @Test fun failedAudioFallsBackToExternalPlayerAndMissingMediaIsDisabled() {
        val broken = File(files, "broken.wav").apply { writeText("not audio") }
        show("![Broken](${broken.path})")
        waitFor { ui.onAllNodes(hasTestTag("preview.audio") and isEnabled()).fetchSemanticsNodes().isNotEmpty() }
        tag("audio").performClick()
        assertEquals(Intent.ACTION_CHOOSER, intents.single().action)
        ui.runOnIdle { source.value = "![Missing](${File(files, "missing.wav").path})" }; ui.waitForIdle()
        tag("audio").assertIsNotEnabled()
    }
}
