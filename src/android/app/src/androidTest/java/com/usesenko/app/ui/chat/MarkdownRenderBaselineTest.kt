package com.usesenko.app.ui.chat

import com.usesenko.app.ui.components.LocalSenkoPassingNotes
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.activity.ComponentActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * The chat markdown renderer's pixels before and after the slice B rewrite (the renderer must look
 * exactly as before). Each page renders a fixed corpus through the real composables
 * ([MarkdownBlock] rows as the chat list builds them, [StreamingMarkdownText], [MarkdownDocument]),
 * light theme, 379 dp wide, with a SenkoTextKit selection on one page so the highlight is covered too.
 *
 * Baselines live in the test APK's assets, `src/androidTest/assets/markdown-baselines/<configuration>/`
 * (model, density, API level). Recording (`-Pandroid.testInstrumentationRunnerArguments.markdownBaseline=record`,
 * on the code being matched) writes the PNGs to the app's external files `markdown-baselines/<configuration>/`
 * for `adb pull`. A comparison requires every pixel to match exactly and writes `after-*` / `diff-*` PNGs
 * there on a mismatch. Without baselines for this configuration the test is skipped.
 */
@RunWith(AndroidJUnit4::class)
class MarkdownRenderBaselineTest {

    @get:Rule
    val compose = createAndroidComposeRule<ComponentActivity>()

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val recording get() = InstrumentationRegistry.getArguments().getString("markdownBaseline") == "record"

    private val configuration: String get() {
        val model = android.os.Build.MODEL.replace(Regex("[^A-Za-z0-9_.-]"), "_")
        val dpi = instrumentation.targetContext.resources.displayMetrics.densityDpi
        return "$model-${dpi}dpi-api${android.os.Build.VERSION.SDK_INT}"
    }

    private fun outputDir(): File =
        File(instrumentation.targetContext.getExternalFilesDir(null), "$BASELINES/$configuration").apply { mkdirs() }

    private fun baseline(name: String): Bitmap? = runCatching {
        instrumentation.context.assets.open("$BASELINES/$configuration/$name.png").use(BitmapFactory::decodeStream)
    }.getOrNull()

    private var page by mutableIntStateOf(-1)
    private val controller = SelectionController()

    @Test
    fun markdownLooksAsBefore() {
        if (!recording) {
            val missing = PAGES.map { it.first }.filter { baseline(it) == null }
            assumeTrue("no markdown baselines for $configuration (missing $missing)", missing.isEmpty())
        }
        compose.setContent {
            SenkoTheme(darkTheme = false) {
                CompositionLocalProvider(LocalSenkoSelectionController provides controller, LocalSenkoPassingNotes provides rememberSenkoPassingNoteState()) {
                    Box(Modifier.background(ChatColors.background).padding(8.dp).requiredWidth(379.dp).testTag(TAG)) {
                        key(page) { if (page >= 0) PAGES[page].second() }
                    }
                }
            }
        }
        val problems = mutableListOf<String>()
        PAGES.forEachIndexed { index, (name, _) ->
            show(index)
            if (name == "selection") select()
            check(name)?.let(problems::add)
        }
        assertTrue(problems.joinToString("\n"), problems.isEmpty())
    }

    /** Shows page [index] twice: the first pass warms KaTeX's cache, the second is the one captured. */
    private fun show(index: Int) {
        controller.clearSelection()
        page = index
        compose.waitForIdle()
        Thread.sleep(3_000)
        page = -1
        compose.waitForIdle()
        page = index
        compose.waitForIdle()
    }

    /** A selection from the first text's fourth character to the last text's sixth. */
    private fun select() {
        compose.waitForIdle()
        val ids = compose.runOnIdle { controller.currentShards().values.sortedBy { it.positionInWindow().y }.map { it.id } }
        if (ids.size < 2) return
        compose.runOnIdle { controller.selection.value = TextSelection(TextPosition(ids.first(), 3), TextPosition(ids.last(), 5)) }
        compose.waitForIdle()
    }

    private fun settled(): Bitmap {
        var previous: Bitmap? = null
        repeat(60) {
            compose.waitForIdle()
            val now = compose.onNodeWithTag(TAG).captureToImage().asAndroidBitmap()
            if (previous?.sameAs(now) == true) return now
            previous = now
            Thread.sleep(250)
        }
        throw AssertionError("the page never settled")
    }

    private fun check(name: String): String? {
        val shot = settled()
        if (recording) {
            File(outputDir(), "$name.png").outputStream().use { shot.compress(Bitmap.CompressFormat.PNG, 100, it) }
            return null
        }
        val before = baseline(name) ?: return "$name: no baseline"
        if (before.width != shot.width || before.height != shot.height) {
            File(outputDir(), "after-$name.png").outputStream().use { shot.compress(Bitmap.CompressFormat.PNG, 100, it) }
            return "$name: ${shot.width}×${shot.height} now, ${before.width}×${before.height} before"
        }
        var differing = 0
        val diff = Bitmap.createBitmap(shot.width, shot.height, Bitmap.Config.ARGB_8888)
        for (y in 0 until shot.height) for (x in 0 until shot.width) {
            if (before.getPixel(x, y) != shot.getPixel(x, y)) {
                differing++
                diff.setPixel(x, y, android.graphics.Color.RED)
            }
        }
        if (differing == 0) return null
        File(outputDir(), "after-$name.png").outputStream().use { shot.compress(Bitmap.CompressFormat.PNG, 100, it) }
        File(outputDir(), "diff-$name.png").outputStream().use { diff.compress(Bitmap.CompressFormat.PNG, 100, it) }
        return "$name: $differing of ${shot.width * shot.height} pixels differ"
    }

    private companion object {
        const val TAG = "md.baseline.page"
        const val BASELINES = "markdown-baselines"

        fun md(s: String) = s.trimIndent().replace('§', '$')

        /** Rows as the chat list renders a finished reply: one [MarkdownBlock] per fragment. */
        @androidx.compose.runtime.Composable
        fun Rows(doc: String) {
            Column {
                splitMarkdownIntoBlockTexts(doc).forEachIndexed { i, fragment ->
                    MarkdownBlock(fragment, isStreaming = false, shardId = TextShardId("m", "mdblock:m:$i"))
                }
            }
        }

        val reply = md(
            """
            Here's a summary of the **results**, with `inline code` and a [link](https://example.com):

            ## Findings

            1. The first finding uses `foo()`.
            2. The second has *italics* and ~~strike~~.

            - bullet one
            - bullet **two**

            > Note: values are approximate.

            ```bash
            ./gradlew test --info
            ```

            | Metric | Value | Notes |
            |---|---|---|
            | p50 | 12ms | fine |
            | p99 | 90ms | 张三 项目经理 |

            ---

            - [x] shipped
            - [ ] pending
            """,
        )

        val prose = md(
            """
            # Heading one
            ### Heading three
            Plain **bold** __bold__ *italic* _italic_ ***both*** and ~~strike~~ with `code span` that may wrap across the line when it is long enough to do so.
            Escapes \*stay\* literal, links [go here](https://x.y) and images ![alt](https://example.com/none.png) stay inline.
            中文段落，包含**粗体**和`代码`。مرحبا بالعالم. Emoji 👍🏽 and 🇵🇹.
            """,
        )

        val wideTable = md(
            """
            | # | A very long header that will not fit | Another long header | Third |
            |---|---|---|---|
            | 1 | some long cell content that goes on and on | 1,200 | `x` |
            | 2 | short | v1.2, beta | **bold** |
            """,
        )

        val math = md(
            """
            Inline §x^2§ and §\alpha + \beta§ and \(\gamma\), but §5 is money.

            §§E = mc^2§§

            Wide \(\frac{a}{b}\) gets its own line.
            """,
        )

        val selection = md(
            """
            First paragraph to select from, with enough words to wrap onto a second line here.

            - a list item in between
            - another item

            Last paragraph where the selection ends.
            """,
        )

        val PAGES: List<Pair<String, @androidx.compose.runtime.Composable () -> Unit>> = listOf(
            "reply" to { Rows(reply) },
            "prose" to { Rows(prose) },
            "wide-table" to { Rows(wideTable) },
            "math" to { Rows(math) },
            "selection" to { Rows(selection) },
            "streaming-text-finished" to { StreamingMarkdownText(reply, isStreaming = false) },
            "streaming-text-live" to { StreamingMarkdownText(prose, isStreaming = true) },
            "live-degraded" to { MarkdownBlock("long line ".repeat(900), isStreaming = true) },
            "document" to { Box(Modifier.height(600.dp)) { MarkdownDocument(reply) } },
        )
    }
}
