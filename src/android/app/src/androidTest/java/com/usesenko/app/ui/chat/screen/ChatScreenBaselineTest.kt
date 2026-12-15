package com.usesenko.app.ui.chat.screen

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isRoot
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.lifecycle.ViewModelProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.ChatScreen
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.chat.ToolBlockStatus
import com.usesenko.app.ui.chat.updateSlashMenuState
import com.usesenko.app.ui.theme.SenkoTheme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * The whole chat screen before and after the slice C1 rewrite (ChatScreen, its composer, top bar,
 * scroll buttons, floating tool bar, menus and dialogs must look and read exactly as before).
 *
 * Each state mounts the real [ChatScreen] on its own in-memory session (nothing is sent or
 * persisted), lets it settle, then records two things for every window it shows (the screen, and a
 * popup, sheet or dialog when one is open): a PNG of the window, and a dump of its semantics tree
 * (tags, texts, descriptions, roles, states, click actions and bounds). States cover light and dark,
 * idle, streaming and error, long input, RTL, a large font scale, the menus and two dialogs.
 *
 * Baselines live in the test APK's assets, `src/androidTest/assets/chat-screen-baselines/<configuration>/`
 * (model, density, API level). Recording (`-e chatScreenBaseline record`, on the code being matched)
 * writes them to the app's external files `chat-screen-baselines/<configuration>/` for `adb pull`.
 * A comparison needs every pixel and every semantics line to match; it writes `after-*` / `diff-*`
 * files there on a mismatch. A missing baseline FAILS the test (it never skips).
 */
@RunWith(AndroidJUnit4::class)
class ChatScreenBaselineTest {

    @get:Rule
    val compose = createAndroidComposeRule<ComponentActivity>()

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val recording get() = InstrumentationRegistry.getArguments().getString("chatScreenBaseline") == "record"
    private val only get() = InstrumentationRegistry.getArguments().getString("chatScreenOnly")

    private val configuration: String get() {
        val model = android.os.Build.MODEL.replace(Regex("[^A-Za-z0-9_.-]"), "_")
        val dpi = instrumentation.targetContext.resources.displayMetrics.densityDpi
        return "$model-${dpi}dpi-api${android.os.Build.VERSION.SDK_INT}"
    }

    private fun outputDir(): File =
        File(instrumentation.targetContext.getExternalFilesDir(null), "$BASELINES/$configuration").apply { mkdirs() }

    private fun asset(name: String): ByteArray? = runCatching {
        instrumentation.context.assets.open("$BASELINES/$configuration/$name").use { it.readBytes() }
    }.getOrNull()

    /** One mounted screen: theme, direction, font scale and the screen's own arguments. */
    private data class Look(
        val dark: Boolean = false,
        val rtl: Boolean = false,
        val fontScale: Float? = null,
        val twoPane: Boolean = false,
        val sidebarCollapsed: Boolean = false,
    )

    private var mounted by mutableStateOf<Pair<String, Look>?>(null)
    private val sessions = mutableListOf<String>()
    private lateinit var chats: ChatRepository
    private lateinit var providers: ProviderRepository

    private fun string(id: Int): String = instrumentation.targetContext.getString(id)

    @Test
    fun chatScreenLooksAndReadsAsBefore() {
        val app = compose.activity.application as SenkoApp
        compose.waitUntil(30_000) { app.chatRepositoryOrNull != null && app.providerRepositoryOrNull != null }
        chats = requireNotNull(app.chatRepositoryOrNull)
        providers = requireNotNull(app.providerRepositoryOrNull)
        compose.setContent {
            val m = mounted
            if (m != null) {
                val (session, look) = m
                key(session) {
                    SenkoTheme(darkTheme = look.dark) {
                        val density = LocalDensity.current
                        CompositionLocalProvider(
                            LocalLayoutDirection provides if (look.rtl) LayoutDirection.Rtl else LayoutDirection.Ltr,
                            LocalDensity provides (look.fontScale?.let { Density(density.density, it) } ?: density),
                        ) {
                            Box(Modifier.fillMaxSize()) {
                                ChatScreen(
                                    sessionId = session,
                                    chatRepository = chats,
                                    providerRepository = providers,
                                    onBack = {},
                                    isTwoPane = look.twoPane,
                                    onToggleSidebar = if (look.twoPane) ({}) else null,
                                    sidebarCollapsed = look.sidebarCollapsed,
                                )
                            }
                        }
                    }
                }
            }
        }
        val problems = mutableListOf<String>()
        try {
            for ((name, run) in states()) {
                if (only != null && name != only) continue
                run.invoke().let { problems += it }
            }
        } finally {
            compose.runOnUiThread { mounted = null }
            compose.waitForIdle()
            compose.runOnUiThread { sessions.forEach(ChatViewModelStore::release) }
        }
        assertTrue(problems.joinToString("\n"), problems.isEmpty())
    }

    // ── states ──────────────────────────────────────────────────────────

    private fun states(): List<Pair<String, () -> List<String>>> = listOf(
        "empty" to { shot("empty", Look()) {} },
        "empty-dark" to { shot("empty-dark", Look(dark = true)) {} },
        "conversation" to { shot("conversation", Look()) { it._messages.value = conversation() } },
        "conversation-dark" to { shot("conversation-dark", Look(dark = true)) { it._messages.value = conversation() } },
        "typed" to { shot("typed", Look()) { it._messages.value = conversation(); it.setInputText("Hello there") } },
        "streaming-stop" to {
            shot("streaming-stop", Look()) { it._messages.value = conversation(); it._isStreaming.value = true }
        },
        "streaming-enqueue" to {
            shot("streaming-enqueue", Look(dark = true)) {
                it._messages.value = conversation(); it._isStreaming.value = true; it.setInputText("one more thing")
            }
        },
        "error" to { shot("error", Look()) { it._messages.value = conversation(error = "Rate limit reached. Try again later.") } },
        "resume" to { shot("resume", Look()) { it._messages.value = conversation(); it._canResume.value = true } },
        "long-input" to {
            shot("long-input", Look()) {
                it._messages.value = conversation()
                it.setInputText((1..9).joinToString("\n") { n -> "Line $n of a long message that wraps around the composer width" })
            }
        },
        "rtl" to { shot("rtl", Look(rtl = true)) { it._messages.value = conversation(); it.setInputText("مرحبا") } },
        "large-font" to {
            shot("large-font", Look(fontScale = 1.6f)) { it._messages.value = conversation(); it.setInputText("Bigger text") }
        },
        "edit-mode" to {
            shot("edit-mode", Look()) {
                it._messages.value = conversation(); it._editingMessageId.value = "u1"; it.setInputText("Edited question")
            }
        },
        "two-pane" to { shot("two-pane", Look(twoPane = true, sidebarCollapsed = true)) { it._messages.value = conversation() } },
        "scrolled-up" to {
            shot("scrolled-up", Look(), after = { vm ->
                runBlocking { withContext(Dispatchers.Main) { vm.listState.scrollToItem(vm.listState.layoutInfo.totalItemsCount - 1) } }
            }) { it._messages.value = longConversation(); it._visibleMessageCap.value = 12 }
        },
        "slash-menu" to {
            shot("slash-menu", Look()) { it.setInputText("/"); it.updateSlashMenuState("/") }
        },
        "menu" to {
            shot("menu", Look(), after = {
                click(hasContentDescription(string(R.string.webpreview_more)))
                click(hasText(string(R.string.chat_menu_chat_details)))
                click(hasText(string(R.string.settings_advanced)))
            }) { it._messages.value = conversation() }
        },
        "attach-sheet" to {
            shot("attach-sheet", Look(), after = { click(hasTestTag("chat.composer.attach")) }) {}
        },
        "clear-dialog" to {
            shot("clear-dialog", Look(), after = {
                click(hasContentDescription(string(R.string.webpreview_more)))
                click(hasText(string(R.string.chat_menu_clear_chat)))
            }) { it._messages.value = conversation() }
        },
        "new-chat-dialog" to {
            shot("new-chat-dialog", Look(), after = {
                click(hasContentDescription(string(R.string.webpreview_more)))
                click(hasText(string(R.string.chat_menu_new_chat)))
            }) { it._messages.value = conversation(); it._isStreaming.value = true }
        },
    )

    private fun conversation(error: String? = null): List<ChatMessage> = listOf(
        ChatMessage(id = "u1", role = "user", content = "Can you check the build and summarise what failed?"),
        ChatMessage(
            id = "a1", role = "assistant",
            content = "The build failed in **two** modules:\n\n1. `core` — a missing import.\n2. `app` — a lint error.\n\nBoth are fixed now.",
            toolBlocks = listOf(
                AssistantBlock(id = "th1", kind = "thinking", content = "Looking at the log first."),
                AssistantBlock(
                    id = "t1", kind = "tool_use", content = "BUILD FAILED in 12s", toolStatus = ToolBlockStatus.SUCCESS,
                    toolTitle = "Run the build", toolName = "shell_execute", toolArgs = "{\"command\":\"./gradlew build\"}", durationMs = 12_000,
                ),
                AssistantBlock(
                    id = "x1", kind = "text",
                    content = "The build failed in **two** modules:\n\n1. `core` — a missing import.\n2. `app` — a lint error.\n\nBoth are fixed now.",
                ),
            ),
            error = error,
        ),
    )

    private fun longConversation(): List<ChatMessage> = (1..10).flatMap { n ->
        listOf(
            ChatMessage(id = "u$n", role = "user", content = "Question number $n, with a few more words so it wraps."),
            ChatMessage(
                id = "a$n", role = "assistant", content = "Answer $n.\n\nA second paragraph for answer $n.",
                toolBlocks = listOf(AssistantBlock(id = "x$n", kind = "text", content = "Answer $n.\n\nA second paragraph for answer $n.")),
            ),
        )
    }

    // ── mechanics ───────────────────────────────────────────────────────

    private fun click(matcher: androidx.compose.ui.test.SemanticsMatcher) {
        compose.waitUntil(10_000) { compose.onAllNodes(matcher, useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty() }
        compose.onAllNodes(matcher, useUnmergedTree = true)[0].performClick()
        compose.waitForIdle()
    }

    /**
     * Mounts the screen on a fresh session, applies [setup] to its ViewModel, runs [after] once it is
     * on screen, then records or compares every window.
     */
    private fun shot(name: String, look: Look, after: (ChatViewModel) -> Unit = {}, setup: (ChatViewModel) -> Unit): List<String> {
        val session = "c1-baseline-$name"
        sessions += session
        var vm: ChatViewModel? = null
        compose.runOnUiThread {
            vm = ViewModelProvider(
                ChatViewModelStore.ownerFor(session),
                ChatViewModel.factory(session, chats, providers, compose.activity.applicationContext, memoryRepository = null, skillRepository = null),
            )[ChatViewModel::class.java]
        }
        val viewModel = requireNotNull(vm)
        compose.waitUntil(20_000) { viewModel.sessionLoaded.value }
        compose.runOnUiThread { setup(viewModel) }
        compose.runOnUiThread { mounted = session to look }
        compose.waitForIdle()
        Thread.sleep(1_500)
        compose.waitForIdle()
        after(viewModel)
        compose.waitForIdle()
        Thread.sleep(1_000)
        val problems = mutableListOf<String>()
        val windows = settledWindows()
        windows.forEachIndexed { i, (image, tree) ->
            val file = if (i == 0) name else "$name-window$i"
            check("$file.png", image)?.let(problems::add)
            check("$file.txt", tree)?.let(problems::add)
        }
        val expectedWindows = if (recording) null else (1..4).count { asset("$name-window$it.txt") != null } + 1
        if (expectedWindows != null && expectedWindows != windows.size) problems += "$name: ${windows.size} windows now, $expectedWindows before"
        compose.runOnUiThread {
            viewModel._isStreaming.value = false
            mounted = null
        }
        compose.waitForIdle()
        return problems
    }

    /** Every window's image and semantics, once two passes 300 ms apart agree. */
    private fun settledWindows(): List<Pair<Bitmap, String>> {
        var previous: List<Pair<Bitmap, String>>? = null
        repeat(40) {
            compose.waitForIdle()
            val roots = compose.onAllNodes(isRoot(), useUnmergedTree = true)
            val count = roots.fetchSemanticsNodes().size
            val now = (0 until count).map { i ->
                val node = roots[i].fetchSemanticsNode()
                roots[i].captureToImage().asAndroidBitmap() to dump(node)
            }
            val prev = previous
            if (prev != null && prev.size == now.size && prev.indices.all { prev[it].first.sameAs(now[it].first) && prev[it].second == now[it].second }) return now
            previous = now
            Thread.sleep(300)
        }
        throw AssertionError("the screen never settled")
    }

    private fun dump(root: SemanticsNode): String {
        val sb = StringBuilder()
        fun line(node: SemanticsNode, depth: Int) {
            val c = node.config
            val parts = mutableListOf<String>()
            c.getOrNull(SemanticsProperties.TestTag)?.let { parts += "tag=$it" }
            c.getOrNull(SemanticsProperties.Role)?.let { parts += "role=$it" }
            c.getOrNull(SemanticsProperties.Text)?.let { t -> parts += "text=" + t.joinToString("|") { it.text } }
            c.getOrNull(SemanticsProperties.EditableText)?.let { parts += "edit=${it.text}" }
            c.getOrNull(SemanticsProperties.ContentDescription)?.let { parts += "desc=" + it.joinToString("|") }
            c.getOrNull(SemanticsProperties.StateDescription)?.let { parts += "state=$it" }
            c.getOrNull(SemanticsProperties.Selected)?.let { parts += "selected=$it" }
            c.getOrNull(SemanticsProperties.ToggleableState)?.let { parts += "toggle=$it" }
            if (c.contains(SemanticsProperties.Disabled)) parts += "disabled"
            if (c.contains(SemanticsActions.OnClick)) parts += "click"
            if (c.contains(SemanticsActions.OnLongClick)) parts += "longClick"
            if (c.contains(SemanticsActions.SetText)) parts += "setText"
            val b: Rect = node.boundsInRoot
            if (parts.isNotEmpty()) {
                sb.append("  ".repeat(depth)).append(parts.joinToString(" "))
                    .append(" @").append(b.left.toInt()).append(',').append(b.top.toInt()).append(' ')
                    .append(b.width.toInt()).append('x').append(b.height.toInt()).append('\n')
            }
            node.children.forEach { line(it, if (parts.isEmpty()) depth else depth + 1) }
        }
        line(root, 0)
        return sb.toString()
    }

    private fun check(file: String, image: Bitmap): String? {
        if (recording) {
            File(outputDir(), file).outputStream().use { image.compress(Bitmap.CompressFormat.PNG, 100, it) }
            return null
        }
        val bytes = asset(file) ?: return "$file: no baseline in $BASELINES/$configuration"
        val before = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
        if (before.width != image.width || before.height != image.height) {
            File(outputDir(), "after-$file").outputStream().use { image.compress(Bitmap.CompressFormat.PNG, 100, it) }
            return "$file: ${image.width}×${image.height} now, ${before.width}×${before.height} before"
        }
        var differing = 0
        val diff = Bitmap.createBitmap(image.width, image.height, Bitmap.Config.ARGB_8888)
        for (y in 0 until image.height) for (x in 0 until image.width) {
            if (before.getPixel(x, y) != image.getPixel(x, y)) {
                differing++
                diff.setPixel(x, y, android.graphics.Color.RED)
            }
        }
        if (differing == 0) return null
        File(outputDir(), "after-$file").outputStream().use { image.compress(Bitmap.CompressFormat.PNG, 100, it) }
        File(outputDir(), "diff-$file").outputStream().use { diff.compress(Bitmap.CompressFormat.PNG, 100, it) }
        return "$file: $differing of ${image.width * image.height} pixels differ"
    }

    private fun check(file: String, tree: String): String? {
        if (recording) {
            File(outputDir(), file).writeText(tree)
            return null
        }
        val before = asset(file)?.toString(Charsets.UTF_8) ?: return "$file: no baseline in $BASELINES/$configuration"
        if (before == tree) return null
        File(outputDir(), "after-$file").writeText(tree)
        val a = before.lines()
        val b = tree.lines()
        val first = (0 until maxOf(a.size, b.size)).first { a.getOrNull(it) != b.getOrNull(it) }
        return "$file: semantics differ at line ${first + 1}: was «${a.getOrNull(first)}» now «${b.getOrNull(first)}»"
    }

    private companion object {
        const val BASELINES = "chat-screen-baselines"
    }
}
