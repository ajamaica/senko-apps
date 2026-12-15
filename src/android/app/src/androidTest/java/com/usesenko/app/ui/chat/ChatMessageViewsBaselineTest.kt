package com.usesenko.app.ui.chat

import com.usesenko.app.ui.components.SenkoBanner
import androidx.compose.foundation.layout.fillMaxWidth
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
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.diagnostics.LaunchCycleBeacon
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * The chat's message views (slice C2: user bubble, assistant rows, tool pill, thinking block, notices,
 * swipe hint and the docked tool sheet) must look exactly as before the rewrite. Every page renders
 * the real composables in fixed states (idle / streaming / error, long text) and is captured in
 * light and dark, plus right-to-left and large-text variants of a subset, 379 dp wide.
 *
 * The frame clock is paused (autoAdvance = false) and each page advances it by the same fixed amount
 * before capture, so spinners, the running-tool shimmer and the streaming dots are caught at the same
 * phase on every run. Pages avoid asynchronous image loads (no image attachments, no screenshot files).
 *
 * Baselines: test APK assets `src/androidTest/assets/chat-message-baselines/<model>-<dpi>dpi-api<N>/`.
 * Record with the instrumentation argument `messageBaseline=record` (on the code being matched); PNGs
 * land in the app's external files `chat-message-baselines/<configuration>/` for `adb pull`. A comparison
 * requires every pixel to match and writes `after-*` / `diff-*` PNGs there on a mismatch. Missing
 * baselines FAIL the test (it never skips): record them for the device first.
 */
@RunWith(AndroidJUnit4::class)
class ChatMessageViewsBaselineTest {

    @get:Rule
    val compose = createAndroidComposeRule<ComponentActivity>()

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val recording get() = InstrumentationRegistry.getArguments().getString("messageBaseline") == "record"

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

    private var shot by mutableIntStateOf(-1)
    private var variant by mutableStateOf(VARIANTS[0])

    @Test
    fun messageViewsLookAsBefore() {
        val shots = VARIANTS.flatMap { v -> PAGES.filter { v.pages == null || it.first in v.pages }.map { v to it } }
        if (!recording) {
            val missing = shots.map { (v, p) -> "${v.name}-${p.first}" }.filter { baseline(it) == null }
            assertTrue("no message-view baselines for $configuration (missing $missing); record them first", missing.isEmpty())
        }
        compose.mainClock.autoAdvance = false
        compose.setContent {
            val v = variant
            SenkoTheme(darkTheme = v.dark, fontScale = v.textScale) {
                val density = LocalDensity.current
                CompositionLocalProvider(
                    LocalLayoutDirection provides if (v.rtl) LayoutDirection.Rtl else LayoutDirection.Ltr,
                    LocalSenkoPassingNotes provides rememberSenkoPassingNoteState(),
                    LocalDensity provides Density(density.density, density.fontScale * v.textScale),
                ) {
                    Box(Modifier.background(ChatColors.background).padding(8.dp).requiredWidth(379.dp).testTag(TAG)) {
                        key(shot, v) { if (shot >= 0) PAGES[shot].second() }
                    }
                }
            }
        }
        val problems = mutableListOf<String>()
        try {
            for ((v, page) in shots) {
                setLastCycleCrashed(page.first == "resume-crash")
                variant = v
                shot = PAGES.indexOf(page)
                compose.mainClock.advanceTimeBy(ADVANCE_MS)
                compose.waitForIdle()
                check("${v.name}-${page.first}")?.let(problems::add)
                shot = -1
                compose.mainClock.advanceTimeBy(100)
                compose.waitForIdle()
            }
        } finally {
            setLastCycleCrashed(false)
        }
        assertTrue(problems.joinToString("\n"), problems.isEmpty())
    }

    /** Two captures without advancing the clock must agree, else the page is not deterministic. */
    private fun capture(): Bitmap {
        val first = compose.onNodeWithTag(TAG).captureToImage().asAndroidBitmap()
        Thread.sleep(150)
        compose.waitForIdle()
        val second = compose.onNodeWithTag(TAG).captureToImage().asAndroidBitmap()
        if (!first.sameAs(second)) throw AssertionError("page changed between two captures at a paused clock")
        return second
    }

    private fun check(name: String): String? {
        val now = capture()
        if (recording) {
            File(outputDir(), "$name.png").outputStream().use { now.compress(Bitmap.CompressFormat.PNG, 100, it) }
            return null
        }
        val before = baseline(name) ?: return "$name: no baseline"
        if (before.width != now.width || before.height != now.height) {
            File(outputDir(), "after-$name.png").outputStream().use { now.compress(Bitmap.CompressFormat.PNG, 100, it) }
            return "$name: ${now.width}×${now.height} now, ${before.width}×${before.height} before"
        }
        val a = IntArray(now.width * now.height).also { before.getPixels(it, 0, now.width, 0, 0, now.width, now.height) }
        val b = IntArray(now.width * now.height).also { now.getPixels(it, 0, now.width, 0, 0, now.width, now.height) }
        val differing = a.indices.count { a[it] != b[it] }
        if (differing == 0) return null
        val diff = IntArray(a.size) { if (a[it] != b[it]) android.graphics.Color.RED else 0 }
        File(outputDir(), "after-$name.png").outputStream().use { now.compress(Bitmap.CompressFormat.PNG, 100, it) }
        File(outputDir(), "diff-$name.png").outputStream().use {
            Bitmap.createBitmap(diff, now.width, now.height, Bitmap.Config.ARGB_8888).compress(Bitmap.CompressFormat.PNG, 100, it)
        }
        return "$name: $differing of ${a.size} pixels differ"
    }

    private data class Variant(
        val name: String,
        val dark: Boolean = false,
        val rtl: Boolean = false,
        val textScale: Float = 1f,
        val pages: Set<String>? = null,
    )

    private companion object {
        const val TAG = "chat.messages.baseline"
        const val BASELINES = "chat-message-baselines"
        const val ADVANCE_MS = 1_200L

        val VARIANTS = listOf(
            Variant("light"),
            Variant("dark", dark = true),
            Variant("rtl", rtl = true, pages = setOf("user", "assistant", "pills", "sheet-edit")),
            Variant("large", textScale = 1.3f, pages = setOf("user", "pills", "thinking", "sheet-read")),
        )

        private const val T0 = 1_760_000_000_000L

        fun tool(
            id: String,
            name: String,
            status: ToolBlockStatus?,
            title: String = "",
            args: String = "",
            content: String = "",
            durationMs: Long = 0,
            url: String? = null,
        ) = AssistantBlock(
            id = id, kind = "tool_use", content = content, toolStatus = status, toolTitle = title, toolName = name,
            toolArgs = args, durationMs = durationMs, startTimeMs = if (durationMs > 0) T0 else 0, browserURL = url,
        )

        val longText = "This is a longer message that wraps across several lines so the bubble reaches its width cap. " +
            "It mentions a path like /data/user/0/app/files and asks for a careful review of the results, please."

        @Composable
        fun Sheet(blocks: List<AssistantBlock>, index: Int = 0) {
            Box(Modifier.height(640.dp)) {
                ToolDetailSheet(toolBlocks = blocks, initialIndex = index, onDismiss = {}, isDocked = true)
            }
        }

        val PAGES: List<Pair<String, @Composable () -> Unit>> = listOf(
            "user" to {
                Column {
                    UserMessageBubble(ChatMessage("u1", "user", "Hello there! Can you check the build?"))
                    UserMessageBubble(ChatMessage("u2", "user", longText), precededByUser = true)
                    UserMessageBubble(ChatMessage("u3", "user", "Queued follow-up", isQueued = true), onWithdraw = {})
                    UserMessageBubble(
                        ChatMessage(
                            "u4", "user", "See attached",
                            attachmentNames = listOf("report.pdf", "notes.md", "clip.mp4", "song.mp3", "bundle.zip", "data.bin"),
                        ),
                    )
                }
            },
            "assistant" to {
                Column {
                    AssistantHeader()
                    FailedTurn("Rate limit exceeded. Please try again in a moment.", onRetry = {})
                    FailedTurn("$longText $longText")
                    FallbackInfoBlock(AssistantBlock("i1", "info", content = "Conversation compacted", toolName = "compact", toolArgs = "Summary"))
                    FallbackInfoBlock(AssistantBlock("i2", "info", content = "Memory updated", toolName = "memory"))
                    FallbackInfoBlock(AssistantBlock("i3", "info", content = "Switched to a fallback model after an error with a very long label", toolName = "slash"))
                    ResumeBanner(onResume = {})
                }
            },
            "resume-crash" to { Column { ResumeBanner(onResume = {}) } },
            "pills" to {
                Column {
                    ToolCallPill(tool("p1", "shell_execute", ToolBlockStatus.RUNNING, "Run the test suite"), onStop = {})
                    ToolCallPill(tool("p2", "file_read", ToolBlockStatus.PENDING))
                    ToolCallPill(tool("p3", "file_edit", ToolBlockStatus.SUCCESS, "Edit Main.kt", durationMs = 400))
                    ToolCallPill(tool("p4", "browser_use", ToolBlockStatus.SUCCESS, "Open docs", durationMs = 12_000))
                    ToolCallPill(tool("p5", "web_search", ToolBlockStatus.TIMEOUT, "Search the web", durationMs = 30_000))
                    ToolCallPill(tool("p6", "memory_get", ToolBlockStatus.FAILED, durationMs = 1_500))
                    ToolCallPill(tool("p7", "read_image", ToolBlockStatus.CANCELLED, "Look at the screenshot"))
                    ToolCallPill(tool("p8", "custom_tool", null, "No status yet"))
                    ToolCallPill(tool("p9", "shell_execute", ToolBlockStatus.SUCCESS, "A very long title ".repeat(6), durationMs = 2_500))
                }
            },
            "thinking" to {
                Column {
                    ThinkingBlock(AssistantBlock("th1", "thinking", content = "Let me reason about this step by step. ".repeat(14)), isStreaming = true)
                    ThinkingBlock(AssistantBlock("th2", "thinking", content = "x".repeat(1_500)), isStreaming = false, isLast = false)
                    ThinkingBlock(AssistantBlock("th3", "thinking", content = "y".repeat(100_001)), isStreaming = false)
                    ThinkingBlock(
                        AssistantBlock("th4", "thinking", content = (1..450).joinToString("\n") { "line $it of a long trace" }),
                        isStreaming = true,
                    )
                }
            },
            "swipe" to {
                Column {
                    Box(Modifier.height(90.dp)) { SwipeToSendHint(0.6f, 0.8f, Offset(300f, 230f), 40f, 40f) }
                    Box(Modifier.height(90.dp)) { SwipeToSendHint(1f, 0.8f, Offset(300f, 230f), 40f, 40f, isEnqueue = true) }
                    Box(Modifier.height(90.dp)) { SwipeToSendHint(0.3f, 0.8f, Offset(300f, 230f), 40f, 40f) }
                }
            },
            "sheet-shell" to {
                Sheet(listOf(tool("s1", "shell_execute", ToolBlockStatus.SUCCESS, "List files", """{"command":"ls -la /tmp"}""",
                    "total 8\ndrwxr-xr-x  2 user  staff  64 Jan  1 00:00 .\n-rw-r--r--  1 user  staff  12 Jan  1 00:00 a.txt", 1_500)))
            },
            "sheet-edit" to {
                Sheet(listOf(tool("s2", "file_edit", ToolBlockStatus.SUCCESS, "Edit Main.kt",
                    """{"path":"/src/app/Main.kt","old_string":"val a = 1\nval b = 2","new_string":"val a = 10\nval b = 20\nval c = 30"}""",
                    "Edited /src/app/Main.kt (1 replacement, 40 bytes)", 900)))
            },
            "sheet-edit-live" to {
                Sheet(listOf(tool("s3", "file_edit", ToolBlockStatus.STREAMING, "Edit Main.kt",
                    """{"path":"/src/app/Main.kt","old_string":"fun main() {}","new_string":"fun main() {\n    println""")))
            },
            "sheet-read" to {
                Sheet(listOf(tool("s4", "file_read", ToolBlockStatus.SUCCESS, "Read README", """{"path":"/repo/README.md"}""",
                    (1..30).joinToString("\n") { "README line $it" }, 300)))
            },
            "sheet-write-live" to {
                Sheet(listOf(tool("s5", "file_write", ToolBlockStatus.RUNNING, "Write notes", """{"path":"/notes/todo.md","content":"# Todo\n- one\n- tw""")))
            },
            "sheet-browser-live" to {
                Sheet(listOf(tool("s6", "browser_use", ToolBlockStatus.RUNNING, "Open docs", """{"action":"navigate","url":"https://example.com/docs"}""")))
            },
            "sheet-memory" to {
                Sheet(listOf(tool("s7", "memory_get", ToolBlockStatus.SUCCESS, "Recall", """{"keywords":"travel, budget"}""",
                    "1. Prefers window seats\n2. Budget: 1,200 EUR", 200)))
            },
            "sheet-image" to {
                Sheet(listOf(tool("s8", "read_image", ToolBlockStatus.SUCCESS, "Look at image", """{"path":"/x.png"}""", "Image 1024×768, PNG", 50)))
            },
            "sheet-long" to {
                Sheet(listOf(tool("s9", "web_search", ToolBlockStatus.SUCCESS, "Search", """{"query":"kotlin"}""",
                    (1..600).joinToString("\n") { "result line $it https://example.com/$it" }, 2_000)))
            },
            "sheet-empty-running" to { Sheet(listOf(tool("s10", "custom_tool", ToolBlockStatus.RUNNING, "Working"))) },
            "sheet-pager" to {
                Sheet(
                    listOf(
                        tool("a", "web_search", ToolBlockStatus.SUCCESS, "First", content = "one", durationMs = 100),
                        tool("b", "custom_tool", ToolBlockStatus.FAILED, "Second", durationMs = 70_000),
                        tool("c", "shell_execute", ToolBlockStatus.CANCELLED, "Third"),
                    ),
                    index = 1,
                )
            },
        )
    }
}

/** LaunchCycleBeacon's flag has a private setter (it is set once per launch); tests flip it reflectively. */
internal fun setLastCycleCrashed(crashed: Boolean) {
    LaunchCycleBeacon::class.java.getDeclaredField("lastCycleWasCrash").apply { isAccessible = true }.setBoolean(null, crashed)
}

/** The chat's failed-turn row, as ChatMessageList and AssistantMessage draw it. */
@Composable
private fun FailedTurn(error: String, onRetry: (() -> Unit)? = null) {
    Box(Modifier.fillMaxWidth().copiesOnLongPress(error)) {
        SenkoBanner(error, { FailedTurnIcon() }, FAILED_TURN_TAG, wrapLines = 3) { onRetry?.let { RetryTurnAction(it) } }
    }
}
