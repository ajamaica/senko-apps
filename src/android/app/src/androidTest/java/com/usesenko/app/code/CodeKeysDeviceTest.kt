package com.usesenko.app.code

import android.app.Application
import android.os.SystemClock
import android.view.KeyEvent
import android.view.View
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.test.assertWidthIsAtLeast
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.isFocused
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToKey
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ActivityScenario
import androidx.test.core.app.ApplicationProvider
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.code.core.CodeCommandID
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodeKeyboardBarLayout
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.core.CodeProjectLocation
import com.usesenko.app.code.core.CodeProjectState
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeShortcutTable
import com.usesenko.app.code.core.CodeStore
import com.usesenko.app.code.core.CodeTabState
import com.usesenko.app.code.ui.CodeActivity
import com.usesenko.app.code.ui.CodeCommands
import com.usesenko.app.code.ui.CodeInputConnection
import com.usesenko.app.code.ui.CodeKeyboardBar
import com.usesenko.app.code.ui.CodeKeys
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.office.editor.OfficeHardwareKeyboardOverride
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test

/**
 * The keyboard bar and hardware shortcuts on the real engine (Phase 2 Task 9): Ctrl+/ through the window's key path,
 * Ctrl+Shift+P and the palette, bar keys through SE_COMMAND (pairs, caret moves, undo), a bar key during a composition,
 * icons, labels and 48 dp targets. iOS twin: SenkoTests/Code/CodeShortcutsTests.swift and
 * SenkoUITests/CodeUITests.swift (testCommandPaletteRunsToggleComment).
 */
class CodeKeysDeviceTest {
    @get:Rule val compose = createComposeRule()

    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val coordinator = CodeCoordinator.shared(app)
    private val base = File(app.filesDir, "code-keys-test-${UUID.randomUUID()}")
    private val ownCoordinators = mutableListOf<CodeCoordinator>()
    private val models = mutableListOf<CodeWorkspaceModel>()

    @After
    fun tearDown() = runBlocking(Dispatchers.Main) {
        OfficeHardwareKeyboardOverride.attached = null
        models.forEach { it.close() }
        ownCoordinators.forEach { it.closeAll(); it.shutdown() }
        base.deleteRecursively()
        Unit
    }

    // Fixtures

    /** A library project holding [files] with [open] open in its one tab, for the workspace activity; deleted afterwards. */
    private fun seeded(files: Map<String, String>, open: String, block: (CodeProjectId, File) -> Unit) {
        val recent = runBlocking {
            coordinator.create("t9-${UUID.randomUUID().toString().take(8)}").also { recent ->
                coordinator.open(recent.id)
                for (path in files.keys) coordinator.createEntry(path, dir = false, project = recent.id)
                coordinator.close(recent.id)
                val caret = listOf(CodeSel.caret(CodePos(0, 0)))
                coordinator.saveState(CodeProjectState(tabs = listOf(CodeTabState(open, caret, 0)), activeTab = 0), recent.id)
            }
        }
        val folder = File(CodeStore.application(app).library, (recent.location as CodeProjectLocation.Library).name)
        for ((path, text) in files) File(folder, path).writeText(text)
        try {
            block(recent.id, folder)
        } finally {
            runBlocking {
                val deadline = System.currentTimeMillis() + 10_000
                while (true) {
                    if (runCatching { coordinator.deleteProject(recent.id) }.isSuccess) break
                    if (System.currentTimeMillis() > deadline) fail("the project stayed held")
                    delay(100)
                }
            }
        }
    }

    /** A workspace on a store of its own with [open] open, its commands, and an IME connection to its editor. */
    private suspend fun workspace(files: Map<String, String>, open: String): Triple<CodeWorkspaceModel, CodeCommands, CodeInputConnection> {
        val store = CodeStore(library = File(base, "Library"), appData = File(base, "AppData"), trash = File(base, "Trash"))
        val own = CodeCoordinator(store).also { ownCoordinators += it }
        val recent = own.create("demo")
        for ((rel, text) in files) File(File(store.library, "demo"), rel).apply { parentFile?.mkdirs(); writeText(text) }
        val model = CodeWorkspaceModel(recent.id, own, CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate))
        models += model
        model.load()
        model.open(open)
        // The Code tab is up (load shows Files when the project had no tabs).
        model.phoneTab = CodePhoneTab.CODE
        val ime = CodeInputConnection(View(app), model.editor, model::perform)
        model.editor.input = ime
        val commands = CodeCommands(model, CodeShortcutTable.shared(app), CodeKeyboardBarLayout.shared(app))
        return Triple(model, commands, ime)
    }

    private fun engineText(model: CodeWorkspaceModel): String {
        val session = model.session!!
        val tab = model.active!!
        return session.wholeText(tab.buffer)
    }

    private fun waitFor(tag: String, timeout: Long = 10_000) =
        compose.waitUntil(timeout) { compose.onAllNodesWithTag(tag).fetchSemanticsNodes().isNotEmpty() }

    private fun tap(tag: String) {
        waitFor(tag)
        compose.onNodeWithTag(tag).performClick()
    }

    /** A keyboard-bar key, scrolled into the bar's visible part first (the bar scrolls sideways on a phone). */
    private fun key(id: String) {
        waitFor("code.keys.$id")
        compose.onNodeWithTag("code.keys.$id").performScrollTo().performClick()
    }

    /** Presses [keyCode] with [meta] as a hardware keyboard does, through the window. */
    private fun press(keyCode: Int, meta: Int) {
        val down = SystemClock.uptimeMillis()
        instrumentation.sendKeySync(KeyEvent(down, down, KeyEvent.ACTION_DOWN, keyCode, 0, meta))
        instrumentation.sendKeySync(KeyEvent(down, SystemClock.uptimeMillis(), KeyEvent.ACTION_UP, keyCode, 0, meta))
        compose.waitForIdle()
    }

    private fun focusEditor() {
        // A project opens on the Senko tab: the Code tab shows the editor (a workspace laid out alone has it already).
        compose.waitUntil(10_000) {
            compose.onAllNodesWithTag("code.editor.text").fetchSemanticsNodes().isNotEmpty() ||
                compose.onAllNodesWithTag("code.tab.code").fetchSemanticsNodes().isNotEmpty()
        }
        if (compose.onAllNodesWithTag("code.editor.text").fetchSemanticsNodes().isEmpty()) tap("code.tab.code")
        waitFor("code.editor.text")
        compose.onNodeWithTag("code.editor.text").performClick()
        compose.waitUntil(5_000) { compose.onAllNodes(hasTestTag("code.editor.text") and isFocused()).fetchSemanticsNodes().isNotEmpty() }
    }

    private fun editorText(): String = compose.onNodeWithTag("code.editor.text").fetchSemanticsNode()
        .config.getOrNull(SemanticsProperties.Text)?.joinToString("\n") { it.text }.orEmpty()

    private fun close(scenario: ActivityScenario<CodeActivity>) {
        tap("code.workspace.close")
        compose.waitUntil(10_000) { scenario.state == Lifecycle.State.DESTROYED }
    }

    // Tests

    @Test
    fun ctrlSlashTogglesComment() = seeded(mapOf("a.kt" to "val x = 1\n"), open = "a.kt") { id, folder ->
        OfficeHardwareKeyboardOverride.attached = true
        ActivityScenario.launch<CodeActivity>(CodeActivity.intent(app, id)).use { scenario ->
            focusEditor()
            assertTrue(compose.onAllNodesWithTag("code.keys").fetchSemanticsNodes().isEmpty())
            // The tap left the caret on the empty last line: a plain Up moves it to the code.
            press(KeyEvent.KEYCODE_DPAD_UP, 0)
            press(KeyEvent.KEYCODE_SLASH, KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON)
            compose.waitUntil(5_000) { editorText().startsWith("// val x = 1") }
            // Ctrl+S saves now (the autosave flush), without waiting out the delay.
            press(KeyEvent.KEYCODE_S, KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON)
            compose.waitUntil(5_000) { File(folder, "a.kt").readText() == "// val x = 1\n" }
            // Ctrl+Z is the engine's undo.
            press(KeyEvent.KEYCODE_Z, KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON)
            compose.waitUntil(5_000) { editorText().startsWith("val x = 1") }
            close(scenario)
        }
    }

    @Test
    fun ctrlShiftPRunsToggleCommentFromThePalette() = seeded(mapOf("a.kt" to "val x = 1\n"), open = "a.kt") { id, _ ->
        OfficeHardwareKeyboardOverride.attached = true
        ActivityScenario.launch<CodeActivity>(CodeActivity.intent(app, id)).use { scenario ->
            focusEditor()
            press(KeyEvent.KEYCODE_DPAD_UP, 0)
            press(KeyEvent.KEYCODE_P, KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON or KeyEvent.META_SHIFT_ON or KeyEvent.META_SHIFT_LEFT_ON)
            waitFor("code.palette.field")
            compose.onNodeWithTag("code.palette.rows").performScrollToKey(CodeCommandID.GO_TO_DEFINITION.raw)
            compose.onNodeWithTag("code.palette.row.${CodeCommandID.GO_TO_DEFINITION.raw}").assertIsNotEnabled()
            compose.onNodeWithTag("code.palette.field").performTextInput("comment")
            compose.waitUntil(5_000) { compose.onAllNodesWithTag("code.palette.row.${CodeCommandID.QUICK_OPEN.raw}").fetchSemanticsNodes().isEmpty() }
            tap("code.palette.row.${CodeCommandID.TOGGLE_COMMENT.raw}")
            compose.waitUntil(5_000) { compose.onAllNodesWithTag("code.palette.field").fetchSemanticsNodes().isEmpty() }
            compose.waitUntil(5_000) { editorText().startsWith("// val x = 1") }
            close(scenario)
        }
    }

    @Test
    fun barInsertsPairsAndMovesTheCaret() = seeded(mapOf("a.kt" to "f"), open = "a.kt") { id, _ ->
        OfficeHardwareKeyboardOverride.attached = false
        ActivityScenario.launch<CodeActivity>(CodeActivity.intent(app, id)).use { scenario ->
            focusEditor()
            waitFor("code.keys.parenOpen")
            assertTrue(compose.onAllNodesWithTag("code.keys.definition").fetchSemanticsNodes().isEmpty())
            // The tap left the caret after the f: Left puts it before the identifier, where a typed ( would not close.
            key("left")
            key("parenOpen")
            compose.waitUntil(5_000) { editorText() == "()f" }
            // A closer is one character; before the one already there it steps over it, so the caret was inside.
            key("parenClose")
            compose.onNodeWithTag("code.editor.text").assertTextContains("()f")
            key("left")
            key("left")
            key("bracketOpen")
            compose.waitUntil(5_000) { editorText() == "[]()f" }
            // Undo and redo are the engine's: the pair was one step.
            key("undo")
            compose.waitUntil(5_000) { editorText() == "()f" }
            key("redo")
            compose.waitUntil(5_000) { editorText() == "[]()f" }
            // Hide keyboard puts the bar away with the keyboard; the shortcuts still work (the workspace has the keys).
            tap("code.keys.hideKeyboard")
            compose.waitUntil(5_000) { compose.onAllNodesWithTag("code.keys").fetchSemanticsNodes().isEmpty() }
            press(KeyEvent.KEYCODE_P, KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON)
            waitFor("code.quickOpen.field")
            tap("code.quickOpen.close")
            compose.waitUntil(5_000) { compose.onAllNodesWithTag("code.quickOpen.field").fetchSemanticsNodes().isEmpty() }
            // A hardware keyboard hides the bar.
            focusEditor()
            waitFor("code.keys")
            OfficeHardwareKeyboardOverride.attached = true
            compose.waitUntil(5_000) { compose.onAllNodesWithTag("code.keys").fetchSemanticsNodes().isEmpty() }
            close(scenario)
        }
    }

    @Test
    fun workspaceShortcutsWorkWithNoTabOpen() {
        OfficeHardwareKeyboardOverride.attached = true
        val recent = runBlocking { coordinator.create("t9-${UUID.randomUUID().toString().take(8)}") }
        try {
            ActivityScenario.launch<CodeActivity>(CodeActivity.intent(app, recent.id)).use { scenario ->
                // No tab, the Files tab, no field focused: Ctrl+Shift+P still opens the palette.
                tap("code.tab.files")
                waitFor("code.files.newFile")
                compose.waitForIdle()
                press(KeyEvent.KEYCODE_P, KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON or KeyEvent.META_SHIFT_ON or KeyEvent.META_SHIFT_LEFT_ON)
                waitFor("code.palette.field")
                compose.onNodeWithTag("code.palette.rows").performScrollToKey(CodeCommandID.TOGGLE_COMMENT.raw)
                compose.onNodeWithTag("code.palette.row.${CodeCommandID.TOGGLE_COMMENT.raw}").assertIsNotEnabled()
                tap("code.palette.close")
                compose.waitUntil(5_000) { compose.onAllNodesWithTag("code.palette.field").fetchSemanticsNodes().isEmpty() }
                press(KeyEvent.KEYCODE_P, KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON)
                waitFor("code.quickOpen.field")
                tap("code.quickOpen.close")
                close(scenario)
            }
        } finally {
            runBlocking {
                val deadline = System.currentTimeMillis() + 10_000
                while (runCatching { coordinator.deleteProject(recent.id) }.isFailure) {
                    if (System.currentTimeMillis() > deadline) fail("the project stayed held")
                    delay(100)
                }
            }
        }
    }

    @Test
    fun editsNeedTheEditorShownAndTabInsertsTheUnit() {
        val (model, commands, _) = runBlocking(Dispatchers.Main) { workspace(mapOf("a.kt" to "ab"), open = "a.kt") }
        compose.setContent { SenkoTheme { CodeKeyboardBar(commands, onHideKeyboard = {}) } }
        compose.runOnIdle { model.editor.select(listOf(CodeSel.caret(CodePos(0, 1)))) }
        // Tab: Kotlin's indent unit at the caret (spaces to the next stop), then Indent with a selection.
        key("tab")
        compose.runOnIdle {
            assertEquals("a   b", engineText(model))
            model.editor.select(listOf(CodeSel(CodePos(0, 0), CodePos(0, 1))))
        }
        key("tab")
        compose.runOnIdle {
            assertEquals("    a   b", engineText(model))
            // With the Files tab up, nothing edits the tab behind it.
            model.phoneTab = CodePhoneTab.FILES
            assertFalse(commands.canRun(CodeCommandID.TOGGLE_COMMENT))
            assertFalse(commands.canRun(CodeCommandID.CARET_LEFT))
            assertTrue(commands.canRun(CodeCommandID.COMMAND_PALETTE))
        }
    }

    @Test
    fun workspaceRootTakesKeysWithoutSemanticsOrStealingFocus() {
        val (model, _, _) = runBlocking(Dispatchers.Main) { workspace(mapOf("a.kt" to "val x = 1\n"), open = "a.kt") }
        compose.setContent {
            SenkoTheme {
                androidx.compose.foundation.layout.Column {
                    androidx.compose.foundation.layout.Box(androidx.compose.ui.Modifier.weight(1f)) {
                        com.usesenko.app.code.ui.CodeWorkspaceScreen(model, "demo", onClosed = {})
                    }
                    val probe = androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf("") }
                    androidx.compose.material3.TextField(probe.value, { text -> probe.value = text },
                        androidx.compose.ui.Modifier.testTag("probe"))
                }
            }
        }
        // The root is a key focus target only: no focus semantics, no merging of what is inside it.
        waitFor("code.workspace")
        val root = compose.onNodeWithTag("code.workspace", useUnmergedTree = true).fetchSemanticsNode().config
        assertFalse(root.contains(SemanticsProperties.Focused))
        assertFalse(root.contains(androidx.compose.ui.semantics.SemanticsActions.RequestFocus))
        assertFalse(root.contains(androidx.compose.ui.semantics.SemanticsActions.OnClick))
        assertFalse(root.isMergingSemanticsOfDescendants)
        for (merged in listOf(false, true)) {
            assertEquals(1, compose.onAllNodesWithTag("code.workspace.title", useUnmergedTree = !merged).fetchSemanticsNodes().size)
            assertEquals(1, compose.onAllNodesWithTag("code.editor.text", useUnmergedTree = !merged).fetchSemanticsNodes().size)
        }
        // A field elsewhere in the window keeps the focus it takes from the editor.
        focusEditor()
        compose.onNodeWithTag("probe").performClick()
        compose.waitUntil(5_000) { compose.onAllNodes(hasTestTag("probe") and isFocused()).fetchSemanticsNodes().isNotEmpty() }
        Thread.sleep(800)
        compose.waitForIdle()
        assertTrue("the field keeps focus", compose.onAllNodes(hasTestTag("probe") and isFocused()).fetchSemanticsNodes().isNotEmpty())
        // With no tab, the empty state is its own node in both trees.
        runBlocking(Dispatchers.Main) { model.closeTab(model.activeTab!!) }
        waitFor("code.editor.empty")
        for (merged in listOf(false, true)) {
            assertEquals(1, compose.onAllNodesWithTag("code.editor.empty", useUnmergedTree = !merged).fetchSemanticsNodes().size)
        }
    }

    @Test
    fun barKeyDuringCompositionDropsIt() {
        val (model, commands, ime) = runBlocking(Dispatchers.Main) { workspace(mapOf("a.kt" to "x"), open = "a.kt") }
        compose.setContent { SenkoTheme { CodeKeyboardBar(commands, onHideKeyboard = {}) } }
        compose.runOnIdle {
            model.editor.select(listOf(CodeSel.caret(CodePos(0, 1))))
            ime.setComposingText("にほ", 1)
        }
        key("bracketOpen")
        compose.runOnIdle {
            // The composition is dropped (as on iOS): the kana never reach the engine; the key runs.
            assertEquals(null, model.editor.composing)
            assertEquals("x[]", engineText(model))
        }
    }

    @Test
    fun everyBarKeyHasAnIconLabelAndTarget() {
        val (_, commands, _) = runBlocking(Dispatchers.Main) { workspace(mapOf("a.kt" to ""), open = "a.kt") }
        val rtl = androidx.compose.runtime.mutableStateOf(false)
        compose.setContent {
            SenkoTheme {
                androidx.compose.runtime.CompositionLocalProvider(
                    androidx.compose.ui.platform.LocalLayoutDirection provides
                        if (rtl.value) androidx.compose.ui.unit.LayoutDirection.Rtl else androidx.compose.ui.unit.LayoutDirection.Ltr,
                ) { CodeKeyboardBar(commands, onHideKeyboard = {}) }
            }
        }
        val shown = CodeKeyboardBarLayout.shown(CodeKeyboardBarLayout.shared(app)).map { it.id }
        assertFalse("definition" in shown)
        for (id in shown + "hideKeyboard") {
            waitFor("code.keys.$id")
            val node = compose.onNodeWithTag("code.keys.$id")
            val label = node.fetchSemanticsNode().config.getOrNull(SemanticsProperties.ContentDescription)?.joinToString()
            assertFalse("$id has a label", label.isNullOrBlank())
            assertTrue("$id has no visible text", node.fetchSemanticsNode().config.getOrNull(SemanticsProperties.Text).isNullOrEmpty())
            node.assertWidthIsAtLeast(48.dp).assertHeightIsAtLeast(48.dp)
        }
        compose.onNodeWithTag("code.keys.find").assertIsEnabled()
        // Left to right in a right-to-left layout too: Tab first, the brackets in order, Hide keyboard at the right.
        val left = { tag: String -> compose.onNodeWithTag(tag).fetchSemanticsNode().boundsInRoot.left }
        rtl.value = true
        compose.waitForIdle()
        assertTrue(left("code.keys.tab") < left("code.keys.braceOpen"))
        assertTrue(left("code.keys.parenOpen") < left("code.keys.parenClose"))
        assertTrue(left("code.keys.braceOpen") < left("code.keys.hideKeyboard"))
        // The system's keyboard shortcuts helper lists them with their titles.
        val groups = CodeKeys.helperGroups(app, CodeShortcutTable.shared(app))
        assertTrue(groups.flatMap { it.items }.any { it.label == app.getString(com.usesenko.app.R.string.code_cmd_toggle_comment) })
    }
}
