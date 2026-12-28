package com.usesenko.app.ui.peoplechat

import android.content.res.Configuration
import android.graphics.Bitmap
import android.os.LocaleList
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.width
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.Density
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.peoplechat.PeopleChat
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

/** The unread count of a group chat's History row. */
class PeopleChatUnreadCountTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    private val unread = mutableIntStateOf(3)
    private var error = Color.Unspecified

    private fun mount(fontScale: Float = 1f) {
        compose.mainClock.autoAdvance = false
        compose.setContent {
            SenkoTheme(darkTheme = false) {
                error = MaterialTheme.colorScheme.error
                // German groups thousands with a dot, which tells the drawn number from the plain one.
                val german = Configuration(LocalConfiguration.current).apply { setLocales(LocaleList.forLanguageTags("de-DE")) }
                CompositionLocalProvider(LocalReduceMotion provides false, LocalConfiguration provides german,
                    LocalDensity provides Density(LocalDensity.current.density, fontScale)) {
                    PeopleChatHistoryRow(PeopleChat("c1", "Trip", null, null, emptyList(), lastSeq = unread.intValue)) {}
                }
            }
        }
        compose.mainClock.advanceTimeByFrame()
    }

    private fun texts(): List<String> = compose.onNodeWithTag("history.group-chat.c1").fetchSemanticsNode()
        .config.getOrNull(SemanticsProperties.Text).orEmpty().map { it.text }

    /** The size in dp of what is drawn in the error fill; zero when nothing is. */
    private fun fill(): Pair<Float, Float> {
        val image = compose.onNodeWithTag("history.group-chat.c1").captureToImage().asAndroidBitmap()
        val xs = mutableListOf<Int>()
        val ys = mutableListOf<Int>()
        for (x in 0 until image.width) for (y in 0 until image.height) if (image.getPixel(x, y) == error.toArgb()) { xs += x; ys += y }
        if (xs.isEmpty()) return 0f to 0f
        val density = compose.density.density
        return (xs.max() - xs.min() + 1) / density to (ys.max() - ys.min() + 1) / density
    }

    private fun settle() = compose.mainClock.advanceTimeBy(SenkoMotion.STANDARD.toLong() * 2)

    @Test fun unreadCountIsTheFilledCountAndIsReadWithTheRow() {
        mount()
        val (width, height) = fill()
        assertEquals("fill width", 18f, width, 1f)
        assertEquals("fill height", 18f, height, 1f)
        assertTrue("the row reads the count: ${texts()}", "3" in texts())
        unread.intValue = 4
        settle()
        assertTrue("the row reads the new count: ${texts()}", "4" in texts() && "3" !in texts())
        unread.intValue = 0
        settle()
        assertEquals(0f to 0f, fill())
        assertTrue("nothing unread is not read: ${texts()}", "0" !in texts())
    }

    @Test fun aLargeCountStaysOnOneLineInItsSlot() {
        unread.intValue = 12345
        mount()
        val (width, height) = fill()
        assertEquals("fill height", 18f, height, 1f)
        assertTrue("fill width $width", width > 30f && width <= 48f)
        assertTrue("the row reads the count as it is drawn: ${texts()}", "12.345" in texts())
    }

    @Test fun aWideCountAtLargeTextStaysOnOneLine() {
        unread.intValue = 1
        mount(fontScale = 2f)
        val oneDigit = fill().second
        unread.intValue = 1234
        settle()
        val (width, height) = fill()
        val image = compose.onNodeWithTag("history.group-chat.c1").captureToImage().asAndroidBitmap()
        File(InstrumentationRegistry.getInstrumentation().targetContext.getExternalFilesDir(null), "wide-unread.png")
            .outputStream().use { image.compress(Bitmap.CompressFormat.PNG, 100, it) }
        assertTrue("fill width $width", width <= 48f)
        assertEquals("one line high", oneDigit, height, 1f)
    }
}
