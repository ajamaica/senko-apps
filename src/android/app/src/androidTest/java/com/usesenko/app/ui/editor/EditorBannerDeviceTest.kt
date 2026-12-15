package com.usesenko.app.ui.editor

import android.graphics.Bitmap
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.StopCircle
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.ui.components.SenkoBanner
import com.usesenko.app.ui.components.SenkoBannerAction
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * The floating notice card's "Working" banner in German (V4 final review M5): the percentage is its own text and is never
 * cut, only the word ellipsizes, and the 64 dp bar goes under a 260 dp card. 336 dp is the card on a 360 dp phone (12 dp
 * inset each side); 228 dp is the narrowest wide monitor column's. iOS twin: EditorBannerTests.
 */
@RunWith(AndroidJUnit4::class)
class EditorBannerDeviceTest {
    @get:Rule val compose = createComposeRule()
    private val width = mutableFloatStateOf(336f)

    private fun show() {
        compose.setContent {
            SenkoTheme(darkTheme = false) {
                Box(Modifier.padding(12.dp)) {
                    Surface(Modifier.width(width.floatValue.dp), shape = RoundedCornerShape(24.dp), color = MaterialTheme.colorScheme.surface, shadowElevation = 4.dp,
                        border = BorderStroke(1.dp, MaterialTheme.colorScheme.primary.copy(alpha = .18f))) {
                        SenkoBanner("In Arbeit", { Icon(Icons.Outlined.Settings, null, Modifier.size(18.dp)) }, "banner", floating = true,
                            detail = "42 %", progress = EditorBannerProgress.Fraction(.42f)) {
                            SenkoBannerAction("Stoppen", Icons.Outlined.StopCircle, true, "banner.stop") {}
                        }
                    }
                }
            }
        }
        compose.waitForIdle()
    }

    private fun layout(tag: String): TextLayoutResult {
        val results = mutableListOf<TextLayoutResult>()
        compose.onNodeWithTag(tag, useUnmergedTree = true).fetchSemanticsNode().config.getOrNull(SemanticsActions.GetTextLayoutResult)?.action?.invoke(results)
        return results.single()
    }
    private fun exists(tag: String) = compose.onAllNodes(hasTestTag(tag), useUnmergedTree = true).fetchSemanticsNodes().size

    private fun shot(name: String) {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val dir = File(instrumentation.targetContext.getExternalFilesDir(null), "shots").apply { mkdirs() }
        val file = File(dir, "$name.png")
        file.outputStream().use { instrumentation.uiAutomation.takeScreenshot().compress(Bitmap.CompressFormat.PNG, 100, it) }
        android.os.ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand("cp ${file.path} /data/local/tmp/videos-shots/")).use { it.readBytes() }
    }

    @Test fun phoneCardKeepsWordPercentAndBar() {
        width.floatValue = 336f
        show()
        shot("m5-de-card336-working")
        assertFalse("the percentage is whole", layout("banner.detail").isLineEllipsized(0))
        layout("banner.detail").let { assertTrue("the percentage is whole: line ${it.getLineRight(0)} in ${it.size.width}", it.getLineRight(0) <= it.size.width + 0.5f) }
        assertEquals("42 %", layout("banner.detail").layoutInput.text.text)
        assertFalse("the word fits at 336 dp", layout("banner.text").isLineEllipsized(0))
        assertEquals("the bar shows from 260 dp", 1, exists("banner.progress"))
    }

    @Test fun narrowCardDropsBarKeepsPercent() {
        width.floatValue = 228f
        show()
        shot("m5-de-card228-working")
        assertEquals("no bar under 260 dp", 0, exists("banner.progress"))
        assertFalse("the percentage is whole", layout("banner.detail").isLineEllipsized(0))
        layout("banner.detail").let { assertTrue("the percentage is whole: line ${it.getLineRight(0)} in ${it.size.width}", it.getLineRight(0) <= it.size.width + 0.5f) }
        val text = compose.onNodeWithTag("banner.text", useUnmergedTree = true).fetchSemanticsNode().size.width
        assertTrue("the word keeps some room ($text px)", text > 0)
    }
}
