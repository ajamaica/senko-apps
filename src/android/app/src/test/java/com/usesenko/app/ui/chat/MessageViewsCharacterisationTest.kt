package com.usesenko.app.ui.chat

import com.usesenko.app.R
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.browser.CheckoutHold
import com.usesenko.app.ui.chat.MessageViewsAdapter as A
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.Locale

/**
 * Slice C2 characterisation: what the chat's message views (user bubble, assistant rows, tool
 * pill, tool sheet, thinking block, notices) decide for which state. Recorded GREEN on the
 * pre-rewrite code (through the scratch OLD adapter: the old functions plus the decision
 * expressions lifted verbatim from the old composables) and kept green on the new pure types.
 * Pixel identity and the composables' own wiring are covered by the instrumented
 * ChatMessageViewsBaselineTest / ChatMessageViewsBehaviourTest.
 */
class MessageViewsCharacterisationTest {

    private lateinit var savedLocale: Locale

    @Before fun pinLocale() {
        savedLocale = Locale.getDefault()
        Locale.setDefault(Locale.US)
    }

    @After fun restoreLocale() = Locale.setDefault(savedLocale)

    private fun tool(
        id: String = "t1",
        name: String = "shell_execute",
        args: String = "",
        content: String = "",
        status: ToolBlockStatus? = ToolBlockStatus.SUCCESS,
        title: String = "",
        durationMs: Long = 0,
        startMs: Long = 0,
        url: String? = null,
        image: String? = null,
    ) = AssistantBlock(
        id = id, kind = "tool_use", content = content, toolStatus = status, toolTitle = title, toolName = name,
        toolArgs = args, durationMs = durationMs, startTimeMs = startMs, browserURL = url, imageFilePath = image,
    )

    private val allStatuses = listOf(null) + ToolBlockStatus.entries

    // ── status ──

    @Test fun `pill tint, glyph and spoken state per status`() {
        val tints = allStatuses.associateWith(A::pillTint)
        assertEquals(
            mapOf(
                null to "accent", ToolBlockStatus.STREAMING to "accent", ToolBlockStatus.PENDING to "accent",
                ToolBlockStatus.RUNNING to "accent", ToolBlockStatus.SUCCESS to "check", ToolBlockStatus.FAILED to "error",
                ToolBlockStatus.CANCELLED to "cancel", ToolBlockStatus.TIMEOUT to "error",
            ),
            tints,
        )
        assertEquals(
            listOf(ToolBlockStatus.FAILED, ToolBlockStatus.TIMEOUT),
            allStatuses.filter(A::pillErrorGlyph),
        )
        assertEquals(
            listOf(ToolBlockStatus.STREAMING, ToolBlockStatus.PENDING, ToolBlockStatus.RUNNING),
            allStatuses.filter(A::pillLive),
        )
        assertEquals(
            mapOf(
                null to null,
                ToolBlockStatus.STREAMING to R.string.backup_history_running,
                ToolBlockStatus.PENDING to R.string.backup_history_running,
                ToolBlockStatus.RUNNING to R.string.backup_history_running,
                ToolBlockStatus.SUCCESS to R.string.overlay_completion_completed,
                ToolBlockStatus.FAILED to R.string.overlay_completion_failed,
                ToolBlockStatus.CANCELLED to R.string.overlay_completion_cancelled,
                ToolBlockStatus.TIMEOUT to R.string.overlay_completion_failed,
            ),
            allStatuses.associateWith(A::pillStateLabel),
        )
    }

    @Test fun `sheet status glyph, tint and label per status`() {
        val got = allStatuses.associateWith { "${A.sheetGlyph(it)}|${A.sheetTint(it)}|${A.sheetLabel(it)}" }
        val done = "Filled.CheckCircle|check|${R.string.overlay_completion_completed}"
        assertEquals(
            mapOf(
                null to done, ToolBlockStatus.STREAMING to done, ToolBlockStatus.PENDING to done,
                ToolBlockStatus.RUNNING to done, ToolBlockStatus.SUCCESS to done,
                ToolBlockStatus.FAILED to "Filled.Error|error|${R.string.overlay_completion_failed}",
                ToolBlockStatus.CANCELLED to "Filled.Cancel|cancel|${R.string.overlay_completion_cancelled}",
                ToolBlockStatus.TIMEOUT to "Filled.Schedule|error|${R.string.overlay_completion_failed}",
            ),
            got,
        )
    }

    // ── pill ──

    @Test fun `pill title falls back to the tool name`() {
        assertEquals("Run tests", A.pillTitle(tool(title = "Run tests")))
        assertEquals("shell_execute", A.pillTitle(tool(title = "")))
        assertEquals(" ", A.pillTitle(tool(title = " ")))
    }

    @Test fun `pill duration shows only once stopped, one decimal under ten seconds`() {
        assertNull(A.pillDuration(tool(durationMs = 0)))
        assertNull(A.pillDuration(tool(durationMs = -5)))
        assertEquals("0.0s", A.pillDuration(tool(durationMs = 1)))
        assertEquals("0.4s", A.pillDuration(tool(durationMs = 400)))
        assertEquals("0.1s", A.pillDuration(tool(durationMs = 149)))
        assertEquals("0.2s", A.pillDuration(tool(durationMs = 150)))
        assertEquals("10.0s", A.pillDuration(tool(durationMs = 9_999)))
        assertEquals("10s", A.pillDuration(tool(durationMs = 10_000)))
        assertEquals("12s", A.pillDuration(tool(durationMs = 12_499)))
        assertEquals("13s", A.pillDuration(tool(durationMs = 12_500)))
        assertEquals("3600s", A.pillDuration(tool(durationMs = 3_600_000)))
        for (s in listOf(ToolBlockStatus.RUNNING, ToolBlockStatus.STREAMING, ToolBlockStatus.PENDING)) {
            assertNull(A.pillDuration(tool(durationMs = 400, status = s)))
        }
        assertEquals("0.4s", A.pillDuration(tool(durationMs = 400, status = null)))
        assertEquals("0.4s", A.pillDuration(tool(durationMs = 400, status = ToolBlockStatus.FAILED)))
    }

    @Test fun `pill duration uses the default locale's decimal separator`() {
        Locale.setDefault(Locale.GERMANY)
        assertEquals("0,4s", A.pillDuration(tool(durationMs = 400)))
        Locale.setDefault(Locale.forLanguageTag("ar-EG"))
        // Arabic locales format with Arabic-Indic digits (pinned, not a goal).
        assertEquals(String.format(Locale.forLanguageTag("ar-EG"), "%.1fs", 0.4), A.pillDuration(tool(durationMs = 400)))
    }

    @Test fun `stop button only on a live call with a stop callback`() {
        for (s in allStatuses) {
            val live = s == ToolBlockStatus.RUNNING || s == ToolBlockStatus.STREAMING || s == ToolBlockStatus.PENDING
            assertEquals("$s", live, A.pillShowsStop(tool(status = s), hasStop = true))
            assertFalse("$s", A.pillShowsStop(tool(status = s), hasStop = false))
        }
    }

    @Test fun `pill long press menu entries and order`() {
        val rerun = "${R.string.tool_longpress_rerun_from_here}|Filled.Refresh|false"
        val copy = "${R.string.tool_longpress_copy_details}|Filled.ContentCopy|false"
        assertEquals(listOf(rerun, copy), A.pillMenu(hasRerun = true, hasCopy = true))
        assertEquals(listOf(copy), A.pillMenu(hasRerun = false, hasCopy = true))
        assertEquals(listOf(rerun), A.pillMenu(hasRerun = true, hasCopy = false))
        assertEquals(emptyList<String>(), A.pillMenu(hasRerun = false, hasCopy = false))
        assertTrue(A.pillLongPress(true, false))
        assertTrue(A.pillLongPress(false, true))
        assertFalse(A.pillLongPress(false, false))
    }

    @Test fun `menu width is 220dp capped by the screen`() {
        assertEquals(220, A.menuWidth(411))
        assertEquals(220, A.menuWidth(220))
        assertEquals(200, A.menuWidth(200))
        assertEquals(0, A.menuWidth(0))
    }

    // ── clipboard ──

    @Test fun `copy details text`() {
        val b = tool(id = "toolu_1", name = "file_read", args = """{"path":"/a/b.txt","limit":3}""", content = "hello\nworld")
        val expected = "## Tool Call\nname: file_read\nid: toolu_1\ninput:\n" +
            org.json.JSONObject(b.toolArgs).toString(2) + "\n\n## Tool Result\n(11 chars, success)\nhello\nworld"
        assertEquals(expected, A.clipboard(b))
        assertEquals(expected, A.clipboardDirect(b))
    }

    @Test fun `copy details input and status variants`() {
        fun input(args: String) = A.clipboard(tool(args = args)).substringAfter("input:\n").substringBefore("\n\n## Tool Result")
        assertEquals("(none)", input(""))
        assertEquals("(none)", input("   \n "))
        assertEquals("""{"command": "ls""", input("""{"command": "ls"""))
        assertEquals("plain text", input("plain text"))
        assertEquals(org.json.JSONArray("[1,2]").toString(2), input("  [1,2]"))
        assertEquals("[1,", input("[1,"))
        assertEquals(org.json.JSONObject("{}").toString(2), input("{}"))
        val words = allStatuses.associateWith { A.clipboard(tool(status = it, content = "")).substringAfter("## Tool Result\n") }
        assertEquals(
            mapOf(
                null to "(0 chars, unknown)\n", ToolBlockStatus.STREAMING to "(0 chars, running)\n",
                ToolBlockStatus.PENDING to "(0 chars, running)\n", ToolBlockStatus.RUNNING to "(0 chars, running)\n",
                ToolBlockStatus.SUCCESS to "(0 chars, success)\n", ToolBlockStatus.FAILED to "(0 chars, error)\n",
                ToolBlockStatus.CANCELLED to "(0 chars, cancelled)\n", ToolBlockStatus.TIMEOUT to "(0 chars, timeout)\n",
            ),
            words,
        )
        assertTrue(A.clipboard(tool(content = "é😀")).endsWith("(3 chars, success)\né😀"))
    }

    // ── shell command / partial JSON ──

    @Test fun `shell command resolution order`() {
        assertEquals("ls -la", A.shellCommand(tool(args = """{"command":"ls -la"}""")))
        assertEquals("ls -l", A.shellCommand(tool(args = """{"command":"ls -l""")))
        assertEquals("echo \"hi\"\nx", A.shellCommand(tool(args = """{"command": "echo \"hi\"\nx""")))
        assertEquals("make", A.shellCommand(tool(args = "{", content = "$ make\nok")))
        assertEquals("Shell command", A.shellCommand(tool(args = "{", content = "$ \nok")))
        assertEquals("Shell command", A.shellCommand(tool(args = "{", content = "\$x")))
        assertEquals("Shell command", A.shellCommand(tool(args = """{"command":""}""")))
        assertEquals("Shell command", A.shellCommand(tool(args = "")))
        assertEquals("pwd", A.shellCommand(tool(args = """{"command":"","x":1}""", content = "$ pwd")))
    }

    @Test fun `partial json string`() {
        assertNull(A.partial("k", ""))
        assertNull(A.partial("k", """{"other":"v"}"""))
        assertEquals("v", A.partial("k", """{"k":"v"}"""))
        assertEquals("v", A.partial("k", """{"k": "v", "z": 1}"""))
        assertEquals("first", A.partial("k", """{"k": "first", "k":"second"}"""))
        assertEquals("par", A.partial("k", """{"k":"par"""))
        assertEquals("a\"b", A.partial("k", """{"k":"a\"b"}"""))
        assertEquals("a\nb\tc/d\\e", A.partial("k", """{"k":"a\nb\tc\/d\\e"}"""))
        assertEquals("a\\\\\nb", A.partial("k", """{"k":"a\\\\nb"}"""))
        assertEquals("ends\\", A.partial("k", """{"k":"ends\"""))
        assertEquals("", A.partial("k", """{"k":""}"""))
        assertEquals("x", A.partial("k", """{"k" : "y", "k":"x"}"""))
    }

    // ── sheet action ──

    @Test fun `sheet action button per tool`() {
        assertEquals("Filled.Terminal|${R.string.chat_tool_open_in_terminal}", A.actionKind("shell_execute"))
        assertEquals("Outlined.Public|${R.string.chat_tool_open_in_session_browser}", A.actionKind("browser_use"))
        for (n in listOf("file_read", "memory_get", "web_search", "", "custom")) {
            assertEquals(n, "Filled.ContentCopy|${R.string.common_copy}", A.actionKind(n))
        }
    }

    @Test fun `sheet action tap outcome`() {
        assertEquals("terminal:ls", A.tap(tool(args = """{"command":"ls"}"""), emptyList()))
        assertEquals("none", A.tap(tool(args = "", content = "output"), emptyList()))
        assertEquals("none", A.tap(tool(args = """{"command":"  "}"""), emptyList()))
        assertEquals("terminal:  x", A.tap(tool(args = """{"command":"  x"}"""), emptyList()))
        val page = tool(name = "browser_use", url = "https://a.example", content = "res")
        assertEquals("browser:https://a.example", A.tap(page, listOf(page)))
        val noPage = tool(name = "browser_use", content = "result")
        assertEquals("copy:result", A.tap(noPage, listOf(noPage)))
        val empty = tool(name = "browser_use")
        assertEquals("none", A.tap(empty, listOf(empty)))
        assertEquals("copy:out", A.tap(tool(name = "file_read", content = "out", url = "https://ignored"), emptyList()))
        assertEquals("none", A.tap(tool(name = "file_read"), emptyList()))
    }

    @Test fun `browser urls look back differently for the button and the capsule`() {
        val shellWithUrl = tool(id = "a", name = "shell_execute", args = """{"url":"https://from-shell"}""")
        val olderBrowser = tool(id = "b", name = "browser_use", url = "https://older")
        val current = tool(id = "c", name = "browser_use", args = """{"action":"get_text"}""")
        val blocks = listOf(olderBrowser, shellWithUrl, current)
        // The globe button only looks at earlier browser calls…
        assertEquals("https://older", A.actionUrl(current, blocks))
        // …while the URL capsule takes the nearest earlier call of ANY tool (existing difference, pinned).
        assertEquals("https://from-shell", A.pageUrl(current, blocks))
        assertEquals("get_text", A.browserAction(current))
    }

    @Test fun `browser url resolution order`() {
        val own = tool(id = "c", name = "browser_use", url = "https://own", args = """{"url":"https://arg"}""")
        assertEquals("https://own", A.actionUrl(own, listOf(own)))
        assertEquals("https://own", A.pageUrl(own, listOf(own)))
        val emptyOwn = tool(id = "c", name = "browser_use", url = "", args = """{"url":"https://arg"}""")
        assertEquals("https://arg", A.actionUrl(emptyOwn, listOf(emptyOwn)))
        assertEquals("https://arg", A.pageUrl(emptyOwn, listOf(emptyOwn)))
        val prevArgs = tool(id = "p", name = "browser_use", args = """{"url":"https://prev-arg"}""")
        val prevBad = tool(id = "q", name = "browser_use", args = "{bad")
        val cur = tool(id = "c", name = "browser_use")
        assertEquals("https://prev-arg", A.actionUrl(cur, listOf(prevArgs, prevBad, cur)))
        assertEquals("https://prev-arg", A.pageUrl(cur, listOf(prevArgs, prevBad, cur)))
        // First in the list or absent: no look-back.
        assertEquals("", A.actionUrl(cur, listOf(cur, prevArgs)))
        assertEquals("", A.pageUrl(cur, listOf(prevArgs)))
        assertEquals("", A.actionUrl(tool(name = "file_read", url = "https://x"), emptyList()))
        // Only blocks BEFORE the current one (by id, first match) count.
        val dup = tool(id = "c", name = "browser_use", url = "https://dup")
        assertEquals("https://prev-arg", A.actionUrl(cur, listOf(prevArgs, cur, dup)))
    }

    @Test fun `screenshot candidates`() {
        val a = tool(id = "a", name = "browser_use", image = "/a.png")
        val b = tool(id = "b", name = "read_image", image = "/b.png")
        val c = tool(id = "c", name = "browser_use", image = "/c.png")
        val d = tool(id = "d", name = "browser_use")
        val cur = tool(id = "e", name = "browser_use", image = "/e.png")
        assertEquals(listOf("/e.png", "/c.png", "/a.png"), A.screenshotPaths(cur, listOf(a, b, c, d, cur)))
        val noOwn = tool(id = "e", name = "browser_use")
        assertEquals(listOf("/c.png", "/a.png"), A.screenshotPaths(noOwn, listOf(a, b, c, d, noOwn)))
        assertEquals(listOf("/e.png"), A.screenshotPaths(cur, listOf(cur, a)))
        assertEquals(emptyList<String>(), A.screenshotPaths(noOwn, listOf(a)))
    }

    @Test fun `a failed or held-off browser call shows no earlier picture`() {
        val a = tool(id = "a", name = "browser_use", image = "/a.png")
        fun paths(status: ToolBlockStatus, content: String) =
            tool(id = "b", name = "browser_use", status = status, content = content).let { A.screenshotPaths(it, listOf(a, it)) }
        assertEquals(emptyList<String>(), paths(ToolBlockStatus.FAILED, "Error: no such element"))
        assertEquals(emptyList<String>(), paths(ToolBlockStatus.TIMEOUT, ""))
        assertEquals(emptyList<String>(), paths(ToolBlockStatus.FAILED, CheckoutHold.NOT_RUN))
        assertEquals(emptyList<String>(), paths(ToolBlockStatus.SUCCESS, CheckoutHold.LEFT_OUT))
        assertEquals(listOf("/a.png"), paths(ToolBlockStatus.SUCCESS, "page text"))
    }

    // ── sheet bodies ──

    @Test fun `file edit card`() {
        val args = """{"path":"/src/app/Main.kt","old_string":"a\nb","new_string":"c"}"""
        assertEquals(
            "/src/app/Main.kt|Main.kt|a\nb|c|4 B|(2 replacements)|true",
            A.fileEdit(tool(name = "file_edit", args = args, content = "Edited file (2 replacements) (x)"), live = false),
        )
        assertEquals(
            "/src/app/Main.kt|Main.kt|a\nb|c|STREAMING|null|false",
            A.fileEdit(tool(name = "file_edit", args = args, content = "Edited (2 replacements)"), live = true),
        )
        assertEquals("|(file)|||0 B|null|false", A.fileEdit(tool(name = "file_edit", args = "", content = ""), live = false))
        assertEquals("|(file)|||0 B|(ok)|true", A.fileEdit(tool(name = "file_edit", args = "", content = "done (ok)"), live = false))
        assertEquals("|(file)|||0 B|null|false", A.fileEdit(tool(name = "file_edit", content = "done ()"), live = false))
        assertEquals("plain|plain|x||1 B|null|true", A.fileEdit(tool(name = "file_edit", args = """{"path":"plain","old_string":"x"}"""), live = false))
        assertEquals("/dir/|(file)||é|2 B|null|true", A.fileEdit(tool(name = "file_edit", args = """{"path":"/dir/","new_string":"é"}"""), live = false))
        val big = "x".repeat(1024 * 3 + 500)
        assertTrue(A.fileEdit(tool(name = "file_edit", args = """{"path":"p","new_string":"$big"}"""), live = false).contains("|3 KB|"))
        assertTrue(A.fileEdit(tool(name = "file_edit", args = """{"path":"p","new_string":"${"y".repeat(1023)}"}"""), live = false).contains("|1023 B|"))
        // Partial (streaming) input still fills the card.
        assertEquals(
            "/p/q.txt|q.txt|old|ne|STREAMING|null|false",
            A.fileEdit(tool(name = "file_edit", args = """{"path":"/p/q.txt","old_string":"old","new_string":"ne"""), live = true),
        )
    }

    @Test fun `diff lines`() {
        val b = tool(name = "file_edit", args = """{"old_string":"a\n\nb\n","new_string":"c"}""")
        assertEquals(listOf("- a", "- ", "- b", "- ", "+ c"), A.diffLines(b))
        assertEquals(emptyList<String>(), A.diffLines(tool(name = "file_edit", args = "{}")))
        assertEquals(listOf("- x", "- ", "+ y", "+ "), A.diffLines(tool(name = "file_edit", args = """{"old_string":"x\r\n","new_string":"y\r"}""")))
    }

    @Test fun `editor cards for files and memory`() {
        assertEquals(
            "b.txt|Filled.Description|line1|null",
            A.editor(tool(name = "file_read", args = """{"path":"/a/b.txt"}""", content = "line1")),
        )
        assertEquals("file|Filled.Description||null", A.editor(tool(name = "file_read", args = "{}")))
        assertEquals(
            "n.md|AutoMirrored.Filled.NoteAdd|# hi|Wrote 4 bytes",
            A.editor(tool(name = "file_write", args = """{"path":"n.md","content":"# hi"}""", content = "Wrote 4 bytes")),
        )
        assertEquals(
            "n.md|AutoMirrored.Filled.NoteAdd|same|null",
            A.editor(tool(name = "file_write", args = """{"path":"n.md","content":"same"}""", content = "same")),
        )
        assertEquals(
            "n.md|AutoMirrored.Filled.NoteAdd|result only|null",
            A.editor(tool(name = "file_write", args = """{"path":"n.md"}""", content = "result only")),
        )
        assertEquals(
            "n.md|AutoMirrored.Filled.NoteAdd|parti|null",
            A.editor(tool(name = "file_write", args = """{"path":"n.md","content":"parti""")),
        )
        assertEquals(
            "memory_write|Filled.Psychology|remember this|null",
            A.editor(tool(name = "memory_write", args = """{"content":"remember this","keywords":"k"}""", content = "ok")),
        )
        assertEquals(
            "memory_write|Filled.Psychology|ok|null",
            A.editor(tool(name = "memory_write", args = "{}", content = "ok")),
        )
        assertEquals(
            "memory_get|Filled.Psychology|KW:cats, dogs\n\nfound 2|null",
            A.editor(tool(name = "memory_get", args = """{"keywords":"cats, dogs"}""", content = "found 2")),
        )
        assertEquals(
            "memory_get|Filled.Psychology|found|null",
            A.editor(tool(name = "memory_get", args = """{"keywords":""}""", content = "found")),
        )
    }

    @Test fun `sheet body kind per tool`() {
        assertEquals(
            listOf("Shell", "FileEdit", "Editor", "Editor", "Browser", "Editor", "Editor", "Image", "Generic", "Generic"),
            listOf(
                "shell_execute", "file_edit", "file_read", "file_write", "browser_use", "memory_write", "memory_get",
                "read_image", "web_search", "mcp_tool",
            ).map(A::sheetBodyKind),
        )
    }

    @Test fun `editor size label`() {
        assertNull(A.editorSize(""))
        assertEquals("1 B", A.editorSize(" "))
        assertEquals("1023 B", A.editorSize("a".repeat(1023)))
        assertEquals("1.0 KB", A.editorSize("a".repeat(1024)))
        assertEquals("1.5 KB", A.editorSize("a".repeat(1536)))
        assertEquals("2.0 KB", A.editorSize("a".repeat(2047)))
        assertEquals("4 B", A.editorSize("😀"))
        Locale.setDefault(Locale.GERMANY)
        assertEquals("1,5 KB", A.editorSize("a".repeat(1536)))
    }

    @Test fun `sheet pager`() {
        assertEquals(0, A.startIndex(-3, 4))
        assertEquals(2, A.startIndex(2, 4))
        assertEquals(3, A.startIndex(9, 4))
        assertEquals(0, A.startIndex(5, 0))
        assertEquals(0, A.startIndex(0, 1))
        assertFalse(A.showsNav(1, live = false))
        assertTrue(A.showsNav(1, live = true))
        assertTrue(A.showsNav(2, live = false))
        assertFalse(A.showsNav(0, live = false))
        assertEquals(false to true, A.navEnabled(0, 3))
        assertEquals(true to true, A.navEnabled(1, 3))
        assertEquals(true to false, A.navEnabled(2, 3))
        assertEquals(false to false, A.navEnabled(0, 1))
        assertEquals("1 / 3", A.position(0, 3))
        assertEquals("3 / 3", A.position(2, 3))
    }

    @Test fun `sheet bottom bar trailing column`() {
        assertEquals(true to true, A.bottomTrailing(tool(durationMs = 5, startMs = 1), live = false))
        assertEquals(false to true, A.bottomTrailing(tool(durationMs = 5, startMs = 1), live = true))
        assertEquals(false to false, A.bottomTrailing(tool(durationMs = 0, startMs = 0), live = false))
        assertEquals(true to false, A.bottomTrailing(tool(durationMs = 1, startMs = -1), live = false))
    }

    // ── lazy reveal ──

    @Test fun `tool output chunks`() {
        assertEquals(emptyList<String>(), A.chunks(""))
        assertEquals(listOf("one"), A.chunks("one"))
        assertEquals(listOf("a\n"), A.chunks("a\n"))
        val lines = (1..85).map { "l$it" }
        val chunks = A.chunks(lines.joinToString("\n"))
        assertEquals(3, chunks.size)
        assertEquals(lines.take(40).joinToString("\n"), chunks[0])
        assertEquals(lines.drop(80).joinToString("\n"), chunks[2])
        assertEquals(2, A.chunks((1..80).joinToString("\n")).size)
        assertEquals(3, A.chunks((1..80).joinToString("\n") + "\n").size)
    }

    @Test fun `tool output first window`() {
        assertEquals(0, A.initialReveal(""))
        assertEquals(1, A.initialReveal("short"))
        assertEquals(5, A.initialReveal((1..1000).joinToString("\n")))
        assertEquals(3, A.initialReveal((1..120).joinToString("\n")))
        // Long lines: the window stops at the chunk that reaches 10 KB.
        val wide = (1..400).joinToString("\n") { "x".repeat(100) }
        assertEquals(3, A.initialReveal(wide))
        assertEquals(1, A.initialReveal("y".repeat(20_000)))
        val exact = (1..40).joinToString("\n") { if (it == 1) "z".repeat(10_240 - 39) else "" }
        assertEquals(1, A.initialReveal(exact + "\nmore"))
    }

    @Test fun `tool output footer and growth`() {
        val text = (1..1000).joinToString("\n")
        assertEquals(25, A.chunks(text).size)
        assertEquals(Triple(true, 200, 800), A.footer(text, 5))
        assertEquals(Triple(true, 120, 120), A.footer(text, 22))
        assertEquals(Triple(false, 0, 0), A.footer(text, 25))
        assertEquals(10, A.grow(text, 5))
        assertEquals(25, A.grow(text, 23))
        assertEquals(25, A.grow(text, 25))
        assertEquals((1..200).joinToString("\n"), A.shown(text, 5))
        assertEquals((1..40).joinToString("\n"), A.shown(text, 0))
        assertEquals(text, A.shown(text, 99))
        assertEquals("", A.shown("", 0))
        assertTrue(A.nearEnd(400, 1000))
        assertFalse(A.nearEnd(399, 1000))
        assertTrue(A.nearEnd(0, 600))
        assertFalse(A.nearEnd(0, 0))
        assertFalse(A.nearEnd(Int.MAX_VALUE, Int.MAX_VALUE))
    }

    // ── thinking ──

    @Test fun `thinking header count`() {
        assertEquals("0", A.thinkingLabel(0))
        assertEquals("999", A.thinkingLabel(999))
        assertEquals("1K", A.thinkingLabel(1000))
        assertEquals("1K", A.thinkingLabel(1999))
        assertEquals("120K", A.thinkingLabel(120_500))
        assertFalse(A.thinkingOverCap(100_000))
        assertTrue(A.thinkingOverCap(100_001))
    }

    @Test fun `thinking tail window`() {
        val short = "a".repeat(8000)
        assertEquals(short to false, A.thinkingWindow(short))
        val long = "b".repeat(9000)
        assertEquals("b".repeat(8000) to true, A.thinkingWindow(long))
        // A newline within 200 chars after the cut starts the tail on the next line.
        val snap = "c".repeat(1000) + "x".repeat(50) + "\n" + "d".repeat(7949)
        assertEquals("d".repeat(7949) to true, A.thinkingWindow(snap))
        // A newline exactly at the cut also snaps; one just before it does not.
        val atCut = "e".repeat(1000) + "\n" + "f".repeat(7999)
        assertEquals("f".repeat(7999) to true, A.thinkingWindow(atCut))
        val beforeCut = "e".repeat(999) + "\n" + "f".repeat(8000)
        assertEquals("f".repeat(8000) to true, A.thinkingWindow(beforeCut))
        // Too far after the cut: no snap.
        val far = "g".repeat(1000) + "h".repeat(200) + "\n" + "i".repeat(7000)
        assertEquals(far.substring(far.length - 8000) to true, A.thinkingWindow(far))
        assertEquals(8 to 9, A.thinkingHint(long))
        assertEquals(7 to 9, A.thinkingHint("j".repeat(1100) + "\n" + "k".repeat(7899)))
        assertEquals(8 to 8, A.thinkingHint(short))
    }

    @Test fun `thinking expansion and collapse rules`() {
        for (auto in listOf(true, false)) for (last in listOf(true, false)) for (s in listOf(true, false)) {
            assertEquals("$auto $last $s", auto && last && s, A.thinkingInitial(auto, last, s))
        }
        assertTrue(A.thinkingCollapses(streaming = false, touched = false))
        assertFalse(A.thinkingCollapses(streaming = false, touched = true))
        assertFalse(A.thinkingCollapses(streaming = true, touched = false))
        for (s in allStatuses) {
            assertEquals("$s", s != ToolBlockStatus.SUCCESS, A.thinkingSpinner(true, s))
            assertFalse(A.thinkingSpinner(false, s))
        }
    }

    @Test fun `thinking follow pauses on a drag and resumes at the bottom`() {
        assertTrue(A.thinkingAway(prev = false, v = 0, max = 100, dragging = true))
        assertFalse(A.thinkingAway(prev = false, v = 96, max = 100, dragging = true))
        assertFalse(A.thinkingAway(prev = true, v = 96, max = 100, dragging = false))
        assertTrue(A.thinkingAway(prev = true, v = 50, max = 100, dragging = false))
        assertFalse(A.thinkingAway(prev = false, v = 50, max = 100, dragging = false))
        assertFalse(A.thinkingAway(prev = true, v = 120, max = 100, dragging = true))
        assertTrue(A.thinkingAway(prev = false, v = 95, max = 100, dragging = true))
    }

    // ── assistant message ──

    private fun block(id: String, kind: String, content: String = "x") = AssistantBlock(id = id, kind = kind, content = content)

    @Test fun `assistant message rows in stream order`() {
        val m = ChatMessage(
            id = "m", role = "assistant", content = "joined", isStreaming = true,
            toolBlocks = listOf(
                block("th1", "thinking"), block("tx1", "text"), block("tu1", "tool_use"),
                block("in1", "info"), block("th2", "thinking"), block("tx2", "text"), block("tx3", "text", ""),
            ),
            error = "boom",
        )
        assertEquals(
            listOf(
                "thinking:th1:false:false", "text:tx1:false", "tool:tu1", "info:in1",
                "thinking:th2:false:true", "text:tx2:false", "error:boom",
            ),
            A.assistantRows(m),
        )
        assertEquals(listOf("tu1"), A.assistantToolCalls(m))
        // The LAST text block (even empty) is the streaming one; th2 streams only when it is the last block.
        val tail = m.copy(toolBlocks = listOf(block("tx1", "text"), block("th2", "thinking")), error = null)
        assertEquals(listOf("text:tx1:true", "thinking:th2:true:true"), A.assistantRows(tail))
        assertEquals(listOf("text:tx1:false", "thinking:th2:false:true"), A.assistantRows(tail.copy(isStreaming = false)))
    }

    @Test fun `assistant message thinking level gate, typing and legacy body`() {
        val thinking = ChatMessage(id = "m", role = "assistant", content = "", toolBlocks = listOf(block("th", "thinking")))
        assertEquals(listOf("thinking:th:false:true"), A.assistantRows(thinking))
        assertEquals(emptyList<String>(), A.assistantRows(thinking.copy(thinkingLevel = ThinkingLevel.OFF)))
        assertEquals(listOf("thinking:th:false:true"), A.assistantRows(thinking.copy(thinkingLevel = ThinkingLevel.HIGH)))
        val waiting = ChatMessage(id = "m", role = "assistant", content = "", isStreaming = true, toolBlocks = listOf(block("i", "info")))
        assertEquals(listOf("info:i", "typing"), A.assistantRows(waiting))
        assertEquals(listOf("typing"), A.assistantRows(waiting.copy(toolBlocks = emptyList())))
        assertEquals(listOf("legacy:true"), A.assistantRows(waiting.copy(toolBlocks = emptyList(), content = "old")))
        assertEquals(listOf("tool:t", "legacy:false"), A.assistantRows(waiting.copy(isStreaming = false, toolBlocks = listOf(block("t", "tool_use")), content = "old")))
        assertEquals(listOf("text:t:false"), A.assistantRows(waiting.copy(isStreaming = false, toolBlocks = listOf(block("t", "text")), content = "old")))
        assertEquals(emptyList<String>(), A.assistantRows(waiting.copy(isStreaming = false, toolBlocks = listOf(block("t", "text", "")), content = "old")))
        assertEquals(listOf("tool:u"), A.assistantRows(waiting.copy(isStreaming = false, toolBlocks = listOf(block("u", "weird")))))
    }

    // ── user bubble ──

    @Test fun `user bubble rules`() {
        assertEquals(14, A.userTopPadding(true))
        assertEquals(10, A.userTopPadding(false))
        assertTrue(A.userShowsAttachments(1, 0))
        assertTrue(A.userShowsAttachments(0, 1))
        assertFalse(A.userShowsAttachments(0, 0))
        assertTrue(A.userShowsText("hi"))
        assertFalse(A.userShowsText(" \n\t"))
        assertFalse(A.userShowsText(""))
        assertTrue(A.userShowsWithdraw(true, true))
        assertFalse(A.userShowsWithdraw(true, false))
        assertFalse(A.userShowsWithdraw(false, true))
    }

    @Test fun `user bubble menu entries and order`() {
        val copy = "${R.string.chat_longpress_copy}|Filled.ContentCopy|false"
        val retry = "${R.string.chat_longpress_retry}|Filled.Refresh|false"
        val edit = "${R.string.chat_longpress_edit}|Filled.Edit|false"
        val delete = "${R.string.chat_longpress_delete_from_here}|Filled.Delete|true"
        assertEquals(listOf(copy, retry, edit, delete), A.userMenu(true, true, true))
        assertEquals(listOf(copy), A.userMenu(false, false, false))
        assertEquals(listOf(copy, edit), A.userMenu(false, true, false))
        assertEquals(listOf(copy, retry, delete), A.userMenu(true, false, true))
    }

    @Test fun `user attachments pair names with uris`() {
        assertEquals(
            "images=[i1:a.png, i2:b.jpg] files=[c.pdf@f1, d.zip@null]",
            A.attachments(listOf("i1", "i2"), listOf("a.png", "b.jpg", "c.pdf", "d.zip"), listOf("f1")),
        )
        assertEquals("images=[i1:null] files=[]", A.attachments(listOf("i1"), emptyList(), emptyList()))
        assertEquals("images=[] files=[x.txt@f1]", A.attachments(emptyList(), listOf("x.txt"), listOf("f1", "f2")))
        assertEquals("images=[i1:a, i2:null] files=[]", A.attachments(listOf("i1", "i2"), listOf("a"), listOf("f1")))
    }

    @Test fun `file tile glyph by extension`() {
        val got = listOf(
            "a.PDF", "b.doc", "c.docx", "d.pages", "e.txt", "f.log", "g.csv", "h.md", "i.markdown",
            "j.mp4", "k.MOV", "l.avi", "m.mkv", "n.mp3", "o.wav", "p.m4a", "q.aac", "r.zip", "s.tar", "t.gz", "u.7z",
            "v.webm", "noext", "", "trailing.", ".pdf", "archive.tar.gz", "x.pdf ",
        ).associateWith(A::fileGlyph)
        val pdf = "Filled.PictureAsPdf"; val art = "AutoMirrored.Filled.Article"; val vid = "Filled.VideoFile"
        val aud = "Filled.AudioFile"; val zip = "Filled.FolderZip"; val other = "AutoMirrored.Filled.InsertDriveFile"
        assertEquals(
            mapOf(
                "a.PDF" to pdf, "b.doc" to art, "c.docx" to art, "d.pages" to art, "e.txt" to art, "f.log" to art,
                "g.csv" to art, "h.md" to art, "i.markdown" to art, "j.mp4" to vid, "k.MOV" to vid, "l.avi" to vid,
                "m.mkv" to vid, "n.mp3" to aud, "o.wav" to aud, "p.m4a" to aud, "q.aac" to aud, "r.zip" to zip,
                "s.tar" to zip, "t.gz" to zip, "u.7z" to zip, "v.webm" to other, "noext" to other, "" to other,
                "trailing." to other, ".pdf" to pdf, "archive.tar.gz" to zip, "x.pdf " to other,
            ),
            got,
        )
    }

    // ── notices ──

    @Test fun `info divider glyph, detail and layout`() {
        assertEquals("Filled.CloseFullscreen", A.infoGlyph("compact"))
        assertEquals("Filled.Psychology", A.infoGlyph("memory"))
        assertEquals("Filled.Lightbulb", A.infoGlyph("thinking"))
        assertEquals("Filled.Info", A.infoGlyph("slash"))
        assertEquals("Filled.Info", A.infoGlyph(""))
        assertTrue(A.infoHasDetail("summary"))
        assertTrue(A.infoHasDetail(" "))
        assertFalse(A.infoHasDetail(""))
        assertEquals(listOf(800, 429, 450, 571), A.infoLayout(1000, 100, 21))
        assertEquals(listOf(80, 0, 21, 100), A.infoLayout(100, 90, 21))
        assertEquals(listOf(800, 428, 449, 572), A.infoLayout(1000, 101, 21))
        assertEquals(listOf(0, 0, 21, 0), A.infoLayout(0, 0, 21))
    }

    @Test fun `resume banner text`() {
        assertEquals(R.string.chat_resume_crash_warning, A.resumeText(true))
        assertEquals(R.string.resume_banner_title, A.resumeText(false))
    }

    @Test fun `swipe to send hint`() {
        assertNull(A.swipe(0f, 0.8f, false))
        assertNull(A.swipe(-0.1f, 0.8f, false))
        fun check(p: Float, arm: Float, enqueue: Boolean, root: Float, capsule: Float, scale: Float, label: Int) {
            val got = A.swipe(p, arm, enqueue)!!
            assertEquals("root $p/$arm", root, got[0] as Float, 1e-6f)
            assertEquals("capsule $p/$arm", capsule, got[1] as Float, 1e-6f)
            assertEquals("scale $p/$arm", scale, got[2] as Float, 1e-6f)
            assertEquals(label, got[3])
        }
        val send = R.string.composer_swipe_release_to_send
        check(0.5f, 0.8f, false, 0.7f, 0.25f, 0.99f, send)
        check(1f, 0.8f, true, 1f, 1f, 1.08f, R.string.composer_swipe_release_to_queue)
        check(0.1f, 0.8f, false, 0.14f, 0f, 0.918f, send)
        check(0.3f, 0.2f, false, 0.42f, 1f, 0.954f, send)
        check(0.5f, 0f, false, 0.7f, 1f, 0.99f, send)
        check(0.05f, 0.2f, false, 0.07f, 0.25f, 0.909f, send)
        check(2f, 0.8f, false, 1f, 1f, 1.26f, send)
    }
}
