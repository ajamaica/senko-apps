package com.usesenko.app.ui.chat

import android.graphics.Bitmap
import androidx.activity.ComponentActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.browser.CheckoutHold
import com.usesenko.app.ui.chat.blocks.checkout.CheckoutCard
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/** How a checkout looks where the JVM tests can't tell. Each page is also saved in the app's external files. */
@RunWith(AndroidJUnit4::class)
class CheckoutLooksTest {
    @get:Rule
    val compose = createAndroidComposeRule<ComponentActivity>()

    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    private fun show(fontScale: Float, content: @Composable () -> Unit) = compose.setContent {
        SenkoTheme {
            CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, fontScale)) {
                Box(Modifier.testTag("page").requiredWidth(360.dp).background(MaterialTheme.colorScheme.background).padding(12.dp)) { content() }
            }
        }
    }

    private fun save(name: String) {
        val file = File(context.getExternalFilesDir(null), "$name.png")
        file.outputStream().use { compose.onNodeWithTag("page").captureToImage().asAndroidBitmap().compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    @Test fun noLineOfTheCardIsCutAtTheLargestTextSize() {
        show(fontScale = 2f) {
            CheckoutCard(
                """{"url":"https://checkout.hydrogen.shop/c","title":"Snowboard order","currency":"USD","total":530,"note":"Shipping is added after you enter your address",
                "items":[{"name":"The Hydrogen Snowboard, 154cm","qty":1,"price":500},{"name":"Wax","qty":2,"price":15}]}""",
            )
        }
        compose.waitForIdle()
        save("fix-large-text")
        val texts = compose.onAllNodes(SemanticsMatcher.keyIsDefined(SemanticsActions.GetTextLayoutResult), useUnmergedTree = true).fetchSemanticsNodes()
        val cut = texts.filter { node ->
            val layout = mutableListOf<TextLayoutResult>()
            node.config[SemanticsActions.GetTextLayoutResult].action?.invoke(layout)
            // Not didOverflowHeight, which is also true for a name that ends in an ellipsis.
            node.boundsInRoot.height < layout.single().multiParagraph.height - 1
        }.map { it.config.getOrNull(SemanticsProperties.Text).toString() }
        assertEquals(emptyList<String>(), cut)
        assertTrue("the prices are among them", texts.any { "500" in it.config.getOrNull(SemanticsProperties.Text).toString() })
    }

    @Test fun aRefusedStepShowsTheRefusalAndNoEarlierPicture() {
        val picture = File(context.cacheDir, "earlier-page.png")
        picture.outputStream().use {
            Bitmap.createBitmap(300, 500, Bitmap.Config.ARGB_8888).apply { eraseColor(0xFF2060C0.toInt()) }.compress(Bitmap.CompressFormat.PNG, 100, it)
        }
        val earlier = AssistantBlock("a", "tool", "Screenshot captured", ToolBlockStatus.SUCCESS, "Looking at the page", "browser_use",
            """{"action":"screenshot"}""", imageFilePath = picture.path)
        val refused = earlier.copy(id = "b", content = CheckoutHold.NOT_RUN, toolStatus = ToolBlockStatus.FAILED, imageFilePath = null)
        show(fontScale = 1f) { Box(Modifier.height(640.dp)) { ToolDetailSheet(listOf(earlier, refused), initialIndex = 1, onDismiss = {}, isDocked = true) } }
        // Decoding is off the main thread.
        Thread.sleep(1_500)
        compose.waitForIdle()
        save("fix-refused-detail")
        compose.onNodeWithText(CheckoutHold.NOT_RUN).assertIsDisplayed()
        compose.onNodeWithContentDescription(context.getString(R.string.chat_tool_browser_screenshot)).assertDoesNotExist()
    }
}
