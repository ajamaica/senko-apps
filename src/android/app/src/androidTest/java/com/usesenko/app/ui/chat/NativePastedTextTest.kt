package com.usesenko.app.ui.chat

import android.view.KeyEvent
import androidx.activity.ComponentActivity
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class NativePastedTextTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private val item = mutableStateOf(PastedText(7, "First line\n  preserved spaces\nlast line"))
    private var removed = 0
    private fun show(rtl: Boolean = false, large: Boolean = false) = ui.setContent {
        val density = LocalDensity.current
        CompositionLocalProvider(LocalLayoutDirection provides if (rtl) LayoutDirection.Rtl else LayoutDirection.Ltr,
            LocalDensity provides Density(density.density, if (large) 1.8f else 1f)) {
            SenkoTheme(darkTheme = rtl) { PastedTextChip(item.value) { removed++ } }
        }
    }
    private fun tag(name: String) = ui.onNodeWithTag(name)
    private fun ok() = ui.onNodeWithText(ui.activity.getString(android.R.string.ok))

    @Test fun tileKeepsAttachmentGeometryAndOpensFullReadOnlyText() {
        show()
        tag("paste.slot.7").assertWidthIsEqualTo(72.dp).assertHeightIsEqualTo(70.dp)
        tag("paste.preview.7").assertWidthIsEqualTo(64.dp).assertHeightIsEqualTo(64.dp)
        tag("paste.preview.7").performTouchInput { click(center.copy(y = height * 0.75f)) }
        tag("paste.text").assertTextEquals(item.value.text).assertIsDisplayed()
        assertFalse(tag("paste.text").fetchSemanticsNode().config.contains(SemanticsActions.SetText))
        ok().performClick(); tag("paste.text").assertDoesNotExist()
        assertEquals(0, removed)
    }
    @Test fun removeBadgeHasAnAccessibleActionAndDoesNotOpenThePreview() {
        show()
        val label = ui.activity.getString(com.usesenko.app.R.string.delete) + " [Pasted#7]"
        tag("paste.remove.7").assertHasClickAction().assertContentDescriptionEquals(label).performClick()
        ui.runOnIdle { assertEquals(1, removed) }
        tag("paste.text").assertDoesNotExist()
    }
    @Test fun largePreviewScrollsAndKeepsOkReachableInRtlAndLargeType() {
        item.value = PastedText(7, (1..500).joinToString("\n") { "Line $it — 文本" })
        show(rtl = true, large = true)
        val remove = tag("paste.remove.7").fetchSemanticsNode().boundsInRoot
        val tile = tag("paste.preview.7").fetchSemanticsNode().boundsInRoot
        assertTrue(remove.center.x < tile.center.x)
        tag("paste.preview.7").performClick()
        ok().assertIsDisplayed()
        tag("paste.text").performSemanticsAction(SemanticsActions.ScrollBy) { it(0f, 900f) }
        ui.waitForIdle()
        assertTrue(tag("paste.text").fetchSemanticsNode().config[SemanticsProperties.VerticalScrollAxisRange].value() > 0)
        ok().assertIsDisplayed().performClick()
        tag("paste.text").assertDoesNotExist()
    }
    @Test fun systemBackDismissesOnlyThePreview() {
        show(); tag("paste.preview.7").performClick()
        tag("paste.text").assertIsDisplayed()
        ui.waitUntil(5_000) { !ui.activity.hasWindowFocus() }
        InstrumentationRegistry.getInstrumentation().sendKeyDownUpSync(KeyEvent.KEYCODE_BACK)
        ui.waitForIdle(); tag("paste.text").assertDoesNotExist()
        tag("paste.preview.7").assertIsDisplayed()
        assertEquals(0, removed)
    }
    @Test fun previewUpdatesForTheSameIdAndClosesWhenTheItemChanges() {
        show(); tag("paste.preview.7").performClick()
        ui.runOnIdle { item.value = PastedText(7, "Updated body") }
        tag("paste.text").assertTextEquals("Updated body")
        ui.runOnIdle { item.value = PastedText(8, "New body") }
        tag("paste.text").assertDoesNotExist()
        tag("paste.preview.8").performClick()
        tag("paste.text").assertTextEquals("New body")
    }
}
