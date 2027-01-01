package com.usesenko.app.decks

import com.usesenko.app.ui.shell.holdsPlace
import android.view.KeyEvent
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Text
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * S4 #16 fix round 2: the phone strip hidden under Ask Senko's card takes no keyboard focus (Tab and the D-pad pass it by)
 * and is out of the semantics tree; shown, its slides are reachable again. Runs on emulator-5590.
 */
@RunWith(AndroidJUnit4::class)
class SlidesHiddenStripTest {
    @get:Rule val rule = createComposeRule()
    private val instrumentation = InstrumentationRegistry.getInstrumentation()

    /** Tabs from the control above the strip to the one below it, noting every focus the strip's slides take. */
    private fun walk(shown: Boolean): List<String> {
        val focused = mutableStateListOf<String>()
        val start = FocusRequester()
        rule.setContent {
            Column {
                Box(Modifier.size(48.dp).focusRequester(start).onFocusChanged { if (it.isFocused) focused += "above" }.clickable {}.testTag("above")) { Text("A") }
                Box(Modifier.holdsPlace(shown)) {
                    Column {
                        for (n in 1..3) Box(Modifier.size(48.dp).onFocusChanged { if (it.isFocused) focused += "slide.$n" }.clickable {}.testTag("strip.slide.$n")) { Text("$n") }
                    }
                }
                Box(Modifier.size(48.dp).onFocusChanged { if (it.isFocused) focused += "below" }.clickable {}.testTag("below")) { Text("B") }
            }
        }
        rule.waitForIdle()
        // Key input mode first (a key press), then focus the control above the strip.
        instrumentation.sendKeyDownUpSync(KeyEvent.KEYCODE_TAB)
        rule.runOnIdle { start.requestFocus() }
        rule.waitForIdle()
        repeat(5) { key ->
            instrumentation.sendKeyDownUpSync(if (key % 2 == 0) KeyEvent.KEYCODE_TAB else KeyEvent.KEYCODE_DPAD_DOWN)
            rule.waitForIdle()
        }
        return focused.toList()
    }

    @Test fun theHiddenStripTakesNoKeyboardFocus() {
        val focused = walk(shown = false)
        assertTrue("the walk ran: $focused", "above" in focused && "below" in focused)
        assertFalse("no slide of the hidden strip took focus: $focused", focused.any { it.startsWith("slide.") })
        assertEquals("out of the semantics tree TalkBack reads", 0, rule.onAllNodes(androidx.compose.ui.test.hasTestTag("strip.slide.1")).fetchSemanticsNodes().size)
    }

    @Test fun theShownStripTakesFocusAgain() {
        val focused = walk(shown = true)
        assertTrue("the shown strip's slides take focus: $focused", "slide.1" in focused)
    }
}
