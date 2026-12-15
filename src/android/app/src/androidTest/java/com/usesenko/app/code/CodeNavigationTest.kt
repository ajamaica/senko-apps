package com.usesenko.app.code

import android.os.SystemClock
import android.view.KeyEvent
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeCommand
import com.usesenko.app.code.core.CodeCommandID
import com.usesenko.app.code.core.CodeKeyboardBarLayout
import com.usesenko.app.code.core.CodeLocation
import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.code.core.CodePeekTab
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeShortcutTable
import com.usesenko.app.code.ui.CodeCommands
import com.usesenko.app.code.ui.CodeKeys
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.code.ui.navigate
import com.usesenko.app.code.ui.travel
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.waitFor
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Phase 5 Android-C Task 7c on the real engine (emulator-5614): go to definition from F12, the keyboard bar's key and the
 * palette's command, back and forward, the locations panel, references, the read-only peek of a file outside the project,
 * and every command saying it needs a server when none runs. The server side is scripted ([IntelFake]); buffers, tabs and
 * the history are the workspace's own. iOS twin: SenkoTests/Code/CodeNavigationTests.swift.
 */
@RunWith(AndroidJUnit4::class)
class CodeNavigationTest {
    private val h = IntelHarness("Nav")

    @After fun tearDown() = h.tearDown()

    private val seed = mapOf("app.py" to NAV_SEED, "other.py" to "old = 1\nprint(old)\n")

    private fun range(line: Int, a: Int, b: Int) = """{"start":{"line":$line,"character":$a},"end":{"line":$line,"character":$b}}"""

    private fun commands(model: CodeWorkspaceModel): CodeCommands = onMain {
        model.phoneTab = CodePhoneTab.CODE
        CodeCommands(model, CodeShortcutTable.shared(h.fx.context), CodeKeyboardBarLayout.shared(h.fx.context))
    }

    private fun key(commands: CodeCommands, code: Int, meta: Int = 0): Boolean = onMain {
        val now = SystemClock.uptimeMillis()
        CodeKeys.handle(KeyEvent(now, now, KeyEvent.ACTION_DOWN, code, 0, meta), commands)
    }

    private fun head(model: CodeWorkspaceModel) = onMain { model.editor.selections.first() }

    private fun definitionAt(line: Int) = { kind: String, _: kotlinx.serialization.json.JsonObject ->
        if (kind == "definition") """{"locations":[{"path":"app.py","range":${range(line, 4, 15)},"preview":"def print_value(value):"}],"truncated":false,"dropped":0}""" else "null"
    }

    @Test fun testF12OpensDefinitionAndBackReturns() {
        val model = h.workspace(seed)
        h.fake.answer = definitionAt(4)
        h.caret(model, 9, 6)
        val commands = commands(model)
        assertTrue("F12 is Code's", key(commands, KeyEvent.KEYCODE_F12))
        assertNotNull("the definition's range is selected", waitFor(5_000) { onMain { model.editor.selections.first().takeIf { it == CodeSel(CodePos(4, 4), CodePos(4, 15)) } } })
        assertEquals("the request was at the caret, for a definition", "definition", h.fake.kinds().last())
        assertTrue(onMain { model.navigation.canGoBack })
        assertTrue(onMain { commands.canRun(CodeCommandID.NAVIGATE_BACK) })
        onMain { commands.run(CodeCommandID.NAVIGATE_BACK) }
        assertNotNull("Back returns to where it left", waitFor(5_000) { onMain { model.editor.selections.first().takeIf { it.head == CodePos(9, 6) } } })
        assertTrue("Forward is there", onMain { model.navigation.canGoForward })
        runBlocking(Dispatchers.Main) { model.travel(back = false) }
        assertEquals(CodePos(4, 15), head(model).head)
        assertTrue("nothing planned, started or stopped", h.fake.lifecycleCalls.isEmpty())
    }

    @Test fun testKeyboardBarDefinitionButton() {
        val model = h.workspace(seed)
        h.fake.answer = definitionAt(4)
        h.caret(model, 9, 6)
        val commands = commands(model)
        val shown = CodeKeyboardBarLayout.shown(CodeKeyboardBarLayout.shared(h.fx.context))
        val key = shown.firstOrNull { it.id == "definition" }
        assertNotNull("the bar shows Go to definition", key)
        assertTrue(onMain { commands.canRun(key!!.command) })
        onMain { commands.run(key!!.command) }
        assertNotNull(waitFor(5_000) { onMain { model.editor.selections.first().takeIf { it.head == CodePos(4, 15) } } })
    }

    @Test fun testManyDefinitionsShowPanel() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ ->
            if (kind == "definition") """{"locations":[{"path":"app.py","range":${range(4, 4, 15)}},{"path":"other.py","range":${range(0, 0, 3)},"preview":"old = 1"}],"truncated":false,"dropped":1}"""
            else "null"
        }
        h.caret(model, 9, 6)
        val commands = commands(model)
        onMain { commands.run(CodeCommandID.GO_TO_DEFINITION) }
        assertNotNull(waitFor(5_000) { onMain { model.locations } })
        val shown = onMain { model.locations!! }
        assertEquals(listOf("app.py", "other.py"), shown.groups.map { it.name })
        assertEquals(1, shown.answer.dropped)
        assertEquals("nothing moved yet", CodePos(9, 6), head(model).head)
    }

    @Test fun testReferencesPanelJumps() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, request ->
            if (kind == "references") {
                assertTrue("includeDeclaration", request.toString().contains("\"includeDeclaration\":true"))
                """{"locations":[{"path":"app.py","range":${range(0, 0, 3)},"preview":"old = 1"},{"path":"app.py","range":${range(1, 6, 9)},"preview":"print(old)"},{"path":"other.py","range":${range(0, 0, 3)},"preview":"old = 1"}],"truncated":false,"dropped":0}"""
            } else "null"
        }
        h.caret(model, 0, 1)
        val commands = commands(model)
        assertTrue("Shift+F12", key(commands, KeyEvent.KEYCODE_F12, KeyEvent.META_SHIFT_ON))
        assertNotNull(waitFor(5_000) { onMain { model.locations } })
        val shown = onMain { model.locations!! }
        assertEquals(listOf(2, 1), shown.groups.map { it.rows.size })
        val row = shown.groups[1].rows.single().second
        onMain { model.locations = null }
        runBlocking(Dispatchers.Main) { model.navigate(row, shown.client) }
        assertEquals("other.py", onMain { model.active!!.path })
        assertEquals(CodeSel(CodePos(0, 0), CodePos(0, 3)), head(model))
        assertEquals("a back step to app.py", "app.py", onMain { model.navigation.back.last().path })
    }

    @Test fun testExternalDefinitionOpensReadOnly() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ ->
            if (kind == "definition") """{"locations":[{"external":"tok-7","name":"os_stub.py","range":${range(1, 4, 10)}}],"truncated":false,"dropped":0}""" else "null"
        }
        h.fake.peek = { request ->
            assertEquals("the token only", "tok-7", (request["token"] as kotlinx.serialization.json.JsonPrimitive).content)
            """{"name":"os_stub.py","untrustedText":"# outside\ndef getcwd():\n    return \"/\"  # ‮txet‬\n"}"""
        }
        h.caret(model, 9, 6)
        val before = h.text(model)
        val revision = onMain { model.active!!.revision }
        val commands = commands(model)
        onMain { commands.run(CodeCommandID.GO_TO_DEFINITION) }
        val ready = waitFor(5_000) { onMain { (model.peek?.state as? CodePeekTab.State.Ready) } }
        assertNotNull("the peek shows the file", ready)
        assertTrue(onMain { model.peekShown })
        assertEquals(CodeSel(CodePos(1, 4), CodePos(1, 10)), ready!!.selection)
        assertTrue("the bidi override is drawn as an escape", ready.lines[2].contains("\\u{202E}"))
        assertFalse(ready.lines.any { it.contains('‮') })
        assertTrue("its jump is a back step (read)", onMain { model.navigation.canGoBack })
        // Typing, commands and the bar's keys change nothing while the peek shows.
        onMain {
            model.perform(CodeCommand.Insert("x"))
            commands.run(CodeCommandID.TOGGLE_COMMENT)
            commands.run(CodeCommandID.TAB)
        }
        assertFalse("edits are off", onMain { commands.canRun(CodeCommandID.TOGGLE_COMMENT) })
        assertEquals(before, h.text(model))
        assertEquals(revision, onMain { model.active!!.revision })
        // Senko never sees it: the context note names the project tab only.
        val note = runBlocking(Dispatchers.Main) { model.senko?.contextNote().orEmpty() }
        assertFalse(note.contains("os_stub") || note.contains("getcwd") || note.contains("tok-7"))
        // Back from the peek returns to the project tab.
        runBlocking(Dispatchers.Main) { model.travel(back = true) }
        assertFalse(onMain { model.peekShown })
        assertEquals(CodePos(9, 6), head(model).head)
        assertTrue("only the peek's own read", h.fake.lifecycleCalls.all { it == CodeNative.LSP_PEEK })
    }

    @Test fun testAFailedPeekAddsNoBackStep() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ ->
            if (kind == "definition") """{"locations":[{"external":"tok-8","name":"huge.py","range":${range(0, 0, 1)}}]}""" else "null"
        }
        h.fake.peek = { throw CodeNative.BridgeException(CodeNative.INVALID, "limit", "x", 0) }
        h.caret(model, 9, 6)
        val commands = commands(model)
        onMain { commands.run(CodeCommandID.GO_TO_DEFINITION) }
        val failed = waitFor(5_000) { onMain { model.peek?.state as? CodePeekTab.State.Failed } }
        assertEquals("limit", failed?.code)
        assertEquals(R.string.code_peek_too_large, com.usesenko.app.code.ui.peekProblem("limit"))
        assertFalse(onMain { model.navigation.canGoBack })
    }

    @Test fun testBackToADeletedFileDropsItsStep() {
        val model = h.workspace(seed, open = "other.py")
        h.fake.answer = definitionAt(4)
        h.caret(model, 1, 6)
        val commands = commands(model)
        onMain { commands.run(CodeCommandID.GO_TO_DEFINITION) }
        assertNotNull(waitFor(5_000) { onMain { model.active?.path?.takeIf { it == "app.py" } } })
        // other.py goes (its tab too).
        val other = onMain { model.tabs.first { it.path == "other.py" }.id }
        runBlocking(Dispatchers.Main) { model.closeTab(other) }
        File(h.fx.root(h.recent), "other.py").delete()
        runBlocking(Dispatchers.Main) { model.travel(back = true) }
        assertFalse("the step whose file is gone left the history", onMain { model.navigation.canGoBack })
        assertNotNull("the open said why", onMain { model.error })
        assertFalse("nothing went on Forward", onMain { model.navigation.canGoForward })
        assertEquals("app.py", onMain { model.active!!.path })
    }

    @Test fun testResultForAMovedBufferIsDropped() {
        val model = h.workspace(seed)
        h.fake.answer = definitionAt(4)
        h.fake.delayMs = { kind -> if (kind == "definition") 800 else 0 }
        h.caret(model, 9, 6)
        val commands = commands(model)
        onMain { commands.run(CodeCommandID.GO_TO_DEFINITION) }
        Thread.sleep(100)
        h.type(model, "z")
        Thread.sleep(1_500)
        assertEquals("nothing moved", CodePos(9, 7), head(model).head)
        assertNull("no notice: dropped quietly", onMain { model.intelligenceNotice })
        assertFalse(onMain { model.navigation.canGoBack })
    }

    @Test fun testWithNoServerEachCommandSaysItIsUnavailable() {
        val model = h.workspace(seed, running = false)
        val commands = commands(model)
        for (id in listOf(CodeCommandID.GO_TO_DEFINITION, CodeCommandID.FIND_REFERENCES, CodeCommandID.RENAME, CodeCommandID.CODE_ACTIONS,
            CodeCommandID.FORMAT_DOCUMENT, CodeCommandID.ORGANIZE_IMPORTS)) {
            onMain { model.intelligenceNotice = null }
            assertTrue("$id is offered", onMain { commands.canRun(id) })
            onMain { commands.run(id) }
            val notice = onMain { model.intelligenceNotice }
            assertNotNull("$id says why", notice)
            assertEquals(id, notice!!.command)
            assertTrue("$id offers the server sheet", notice.offersServer)
            assertEquals(R.string.code_nav_needs_server, notice.message.parts.single().res)
        }
        assertFalse("nothing asked", h.fake.calls.contains(CodeNative.LSP_REQUEST))
        assertNull(onMain { model.renaming })
        assertNull(onMain { model.codeActions })
    }

    @Test fun testNothingFoundIsSaidQuietly() {
        val model = h.workspace(seed)
        h.fake.answer = { kind, _ -> if (kind == "definition") """{"locations":[]}""" else "null" }
        h.caret(model, 9, 6)
        val commands = commands(model)
        onMain { commands.run(CodeCommandID.GO_TO_DEFINITION) }
        val notice = waitFor(5_000) { onMain { model.intelligenceNotice } }
        assertEquals(R.string.code_nav_no_definition, notice!!.message.parts.single().res)
        assertFalse(notice.offersServer)
        // A server that runs but doesn't offer it.
        h.fake.refuse = { kind -> if (kind == "references") CodeNative.BridgeException(CodeNative.INVALID, "noServer", "x", 0) else null }
        onMain { commands.run(CodeCommandID.FIND_REFERENCES) }
        val unsupported = waitFor(5_000) { onMain { model.intelligenceNotice?.takeIf { it.command == CodeCommandID.FIND_REFERENCES } } }
        assertEquals(R.string.code_nav_not_supported, unsupported!!.message.parts.single().res)
    }

    companion object {
        /** iOS's `-codeServerSeed nav` app.py: a three-letter name first, calls for references, a line a formatter changes. */
        const val NAV_SEED = "old = 1\nprint(old)\n\n\ndef print_value(value):\n    print(value)\n\n\ndef printer():\n    print_value(old)\nx=1\n"
    }
}
