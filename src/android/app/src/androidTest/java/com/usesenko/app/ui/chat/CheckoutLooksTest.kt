package com.usesenko.app.ui.chat

import android.graphics.Bitmap
import androidx.activity.ComponentActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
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
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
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
            layout.single().didOverflowHeight || node.boundsInRoot.height < layout.single().multiParagraph.height - 1
        }.map { it.config.getOrNull(SemanticsProperties.Text).toString() }
        assertEquals(emptyList<String>(), cut)
        assertTrue("the prices are among them", texts.any { "500" in it.config.getOrNull(SemanticsProperties.Text).toString() })
    }
}
