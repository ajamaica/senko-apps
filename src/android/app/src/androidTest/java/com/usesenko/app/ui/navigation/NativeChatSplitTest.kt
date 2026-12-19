package com.usesenko.app.ui.navigation

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import android.view.KeyEvent
import androidx.activity.ComponentActivity
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.*
import androidx.compose.material3.Button
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.*
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.StateRestorationTester
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.unit.*
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.After
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.util.UUID
import kotlin.math.roundToInt

@RunWith(AndroidJUnit4::class)
class NativeChatSplitTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private val window = mutableStateOf(IntSize(390, 800))
    private val rtl = mutableStateOf(false)
    private val preferenceName = "split-fixture-${UUID.randomUUID()}"
    private val prefs: SharedPreferences get() = ui.activity.getSharedPreferences(preferenceName, 0)
    private var pixelsPerDp = 1f
    private var current = ""
    private var highlighted: String? = null
    private var placeholder: String? = null
    private var detailMounts = 0
    private var keyboard: FocusRequester? = null
    private val release = mutableListOf<String>()

    @After fun clean() {
        ui.runOnIdle { release.forEach(ChatViewModelStore::release) }
        ui.activity.deleteSharedPreferences(preferenceName)
    }
    private fun show(initial: String? = null): StateRestorationTester {
        val context = object : ContextWrapper(ui.activity) {
            override fun getSharedPreferences(name: String, mode: Int) = prefs
        }
        val restore = StateRestorationTester(ui)
        restore.setContent {
            val base = LocalWindowInfo.current
            val size = window.value
            // Fit every fixture into the real device window; keep adaptive sizes in dp.
            val scale = minOf(base.containerSize.width / 1000f, base.containerSize.height / 800f, 1f)
            val pixels = IntSize((size.width * scale).roundToInt(), (size.height * scale).roundToInt())
            val info = remember(base, pixels) { object : WindowInfo by base { override val containerSize = pixels } }
            SideEffect { pixelsPerDp = scale }
            CompositionLocalProvider(LocalContext provides context, LocalWindowInfo provides info,
                LocalDensity provides Density(scale), LocalLayoutDirection provides if (rtl.value) LayoutDirection.Rtl else LayoutDirection.Ltr) {
                SenkoTheme {
                    Box(Modifier.fillMaxSize()) {
                        Box(Modifier.requiredSize(size.width.dp, size.height.dp)) {
                            ChatSplitScaffold(initial,
                                listPane = { selected, draft, select, toggle ->
                                    var count by rememberSaveable { mutableIntStateOf(0) }
                                    val focus = remember { FocusRequester() }
                                    SideEffect { highlighted = selected; placeholder = draft; keyboard = focus }
                                    Column(Modifier.fillMaxSize()) {
                                        Text("History count $count")
                                        if (toggle != null) Button(onClick = toggle) { Text("Hide sidebar") }
                                        Button(onClick = { count++ }) { Text("Bump history") }
                                        Button(onClick = { select("fixture-A") }) { Text("Open A") }
                                        Button(onClick = { select("fixture-B") }) { Text("Open B") }
                                        Box(Modifier.size(1.dp).focusRequester(focus).focusable())
                                    }
                                },
                                detailPane = { id, back, fresh, move, toggle, collapsed ->
                                    remember { detailMounts++ }
                                    SideEffect { current = id }
                                    Column(Modifier.fillMaxSize()) {
                                        Text("Detail $id")
                                        Text("Collapsed $collapsed")
                                        Button(onClick = back) { Text("Back to history") }
                                        Button(onClick = fresh) { Text("New draft") }
                                        Button(onClick = { move("fixture-B") }) { Text("Move B") }
                                        if (toggle != null) Button(onClick = toggle) { Text("Toggle sidebar") }
                                    }
                                })
                        }
                    }
                }
            }
        }
        ui.waitForIdle()
        return restore
    }
    private fun visible(node: SemanticsNodeInteraction) {
        try { ui.waitUntil(5_000) { node.isDisplayed() } }
        catch (error: Throwable) { throw AssertionError(ui.onRoot().printToString(), error) }
        node.assertIsDisplayed()
    }

    private fun click(text: String) { ui.onNodeWithText(text).performClick(); ui.waitForIdle() }
    private fun resize(width: Int, height: Int = 800) { ui.runOnIdle { window.value = IntSize(width, height) }; ui.waitForIdle() }
    private fun divider() = ui.onNodeWithTag("chat.divider")
    private fun paneWidth(tag: String) = ui.onNodeWithTag(tag).fetchSemanticsNode().boundsInRoot.width / pixelsPerDp
    private fun listWidth() = paneWidth("chat.list")
    private fun key(code: Int, mask: Int) {
        ui.runOnUiThread {
            ui.activity.dispatchKeyEvent(KeyEvent(0, 0, KeyEvent.ACTION_DOWN, code, 0, mask))
            ui.activity.dispatchKeyEvent(KeyEvent(0, 0, KeyEvent.ACTION_UP, code, 0, mask))
        }
        ui.waitForIdle()
    }
    @Test fun phoneBackSkipsPriorChatsAndRestoresHistoryState() {
        show(); click("Bump history"); click("Open A")
        visible(ui.onNodeWithText("Detail fixture-A"))
        click("Move B"); ui.onNodeWithText("Detail fixture-B").assertIsDisplayed()
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        ui.waitForIdle()
        visible(ui.onNodeWithText("History count 1"))
        ui.onNodeWithText("Detail fixture-A").assertDoesNotExist()
    }
    @Test fun breakpointsAndResizeKeepTheSelectedChatAndHistoryState() {
        show(); click("Bump history"); click("Open A")
        resize(839); divider().assertDoesNotExist()
        resize(840); visible(divider())
        visible(ui.onNodeWithText("Detail fixture-A"))
        visible(ui.onNodeWithText("History count 1"))
        resize(1000, 479); divider().assertDoesNotExist()
        visible(ui.onNodeWithText("Detail fixture-A"))
        resize(1000, 480); visible(divider())
        resize(390); click("Back to history")
        visible(ui.onNodeWithText("History count 1"))
    }
    @Test fun collapseDoesNotRemountChatAndSavedStateRestoresSelection() {
        window.value = IntSize(1000, 800)
        prefs.edit().putFloat(ChatPanePolicy.widthKey, 360f).commit()
        val restore = show("fixture-A")
        assertEquals(360f, listWidth(), 1f / pixelsPerDp)
        click("Move B")
        val before = detailMounts
        click("Hide sidebar")
        divider().assertDoesNotExist()
        visible(ui.onNodeWithText("Collapsed true"))
        assertEquals(before, detailMounts)
        assertEquals(1000f, paneWidth("chat.detail"), 1f / pixelsPerDp)
        assertEquals(0f, listWidth(), 1f / pixelsPerDp)
        assertTrue(prefs.getBoolean(ChatPanePolicy.collapsedKey, false))
        restore.emulateSavedInstanceStateRestore()
        visible(ui.onNodeWithText("Detail fixture-B"))
        visible(ui.onNodeWithText("Collapsed true"))
        click("Toggle sidebar"); visible(divider())
        assertEquals(360f, listWidth(), 1f / pixelsPerDp)
    }
    @Test fun emptyColdStartCorrectsCollapsedPreferences() {
        window.value = IntSize(1000, 800)
        prefs.edit().putBoolean(ChatPanePolicy.collapsedKey, true).commit()
        show()
        visible(divider())
        ui.onNodeWithText("Detail __home__").assertIsDisplayed()
        assertFalse(prefs.getBoolean(ChatPanePolicy.collapsedKey, true))
    }
    @Test fun dividerDragsBothWaysClampsAndPersistsOnlyOnRelease() {
        window.value = IntSize(840, 800); show("fixture-A")
        assertEquals(280f, listWidth(), 1f / pixelsPerDp)
        divider().performTouchInput { down(center); moveBy(Offset(300f * pixelsPerDp, 0f), 500) }
        ui.waitForIdle()
        assertFalse(prefs.contains(ChatPanePolicy.widthKey))
        divider().performTouchInput { up() }; ui.waitForIdle()
        assertEquals(460f, listWidth(), 1f / pixelsPerDp)
        assertEquals(460f, prefs.getFloat(ChatPanePolicy.widthKey, 0f), 1f)
        divider().performTouchInput { swipe(center, center - Offset(300f * pixelsPerDp, 0f), 500) }; ui.waitForIdle()
        assertEquals(280f, listWidth(), 1f / pixelsPerDp)
        assertEquals(280f, prefs.getFloat(ChatPanePolicy.widthKey, 0f), 1f)
    }
    @Test fun rtlDividerUsesTheLeadingEdgeAndReversesTheDrag() {
        window.value = IntSize(1000, 800); rtl.value = true; show("fixture-A")
        val list = ui.onNodeWithTag("chat.list").fetchSemanticsNode().boundsInRoot
        val detail = ui.onNodeWithTag("chat.detail").fetchSemanticsNode().boundsInRoot
        assertTrue(list.center.x > detail.center.x)
        val before = listWidth()
        divider().performTouchInput { swipe(center, center - Offset(100f * pixelsPerDp, 0f), 500) }; ui.waitForIdle()
        assertTrue(listWidth() > before)
    }
    @Test fun draftAliasUpdatesTheHighlightedRowWithoutReplacingDetail() {
        window.value = IntSize(1000, 800); show("fixture-A"); click("New draft")
        val draft = current
        assertTrue(isDraftSessionId(draft)); assertEquals(draft, placeholder)
        val persisted = UUID.randomUUID().toString(); release += persisted
        ui.runOnIdle { ChatViewModelStore.ownerFor(draft); ChatViewModelStore.rename(draft, persisted) }
        ui.waitForIdle()
        assertEquals(persisted, highlighted); assertNull(placeholder); assertEquals(draft, current)
    }
    @Test fun keyboardChordsDispatchOneDraftAndRepeatableSearchRequests() {
        window.value = IntSize(1000, 800); show("fixture-A")
        ui.runOnIdle { keyboard!!.requestFocus() }
        val requests = SessionSearchRequest.requests.value
        key(KeyEvent.KEYCODE_F, KeyEvent.META_CTRL_ON)
        key(KeyEvent.KEYCODE_F, KeyEvent.META_META_ON)
        assertEquals(requests + 2, SessionSearchRequest.requests.value)
        key(KeyEvent.KEYCODE_N, KeyEvent.META_CTRL_ON)
        val first = current; assertTrue(isDraftSessionId(first)); assertEquals(first, placeholder)
        key(KeyEvent.KEYCODE_N, KeyEvent.META_META_ON)
        assertTrue(isDraftSessionId(current)); assertNotEquals(first, current)
    }
}
