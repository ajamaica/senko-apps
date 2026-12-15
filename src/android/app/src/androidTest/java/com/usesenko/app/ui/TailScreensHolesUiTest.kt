package com.usesenko.app.ui

import android.content.Context
import android.os.Build
import androidx.activity.ComponentActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.Typography
import androidx.compose.runtime.Composable
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.R
import com.usesenko.app.data.db.ProviderDatabase
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.main.rememberAppearance
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoDialogCard
import com.usesenko.app.ui.components.ModelChoiceRow
import com.usesenko.app.ui.onboarding.OnboardingModelSelectionScreen
import com.usesenko.app.ui.settings.KEY_KEEP_SCREEN_AWAKE
import com.usesenko.app.ui.settings.KEY_THEME_MODE
import com.usesenko.app.ui.settings.getAppearancePrefs
import com.usesenko.app.ui.theme.SenkoTheme
import kotlin.math.abs
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Measures the screen holes of docs/cleanroom/android/tail-screens.md that draw something or
 * listen to the system: positions in dp, colours as the theme gives them, semantics and callbacks.
 */
@RunWith(AndroidJUnit4::class)
class TailScreensHolesUiTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    private lateinit var colors: ColorScheme
    private lateinit var type: Typography
    private val cleanups = mutableListOf<() -> Unit>()

    @After fun cleanUp() { cleanups.asReversed().forEach { runCatching(it) } }

    private val shown = androidx.compose.runtime.mutableStateOf<(@Composable () -> Unit)?>(null)
    private var started = false

    /** Shows [content]; a later call replaces it in the same composition (a test may set content once). */
    private fun show(content: @Composable () -> Unit) {
        if (!started) {
            started = true
            shown.value = content
            compose.setContent {
                SenkoTheme(darkTheme = false) {
                    val density = LocalDensity.current
                    androidx.compose.runtime.CompositionLocalProvider(LocalDensity provides Density(density.density, fontScale = 1f)) {
                        colors = MaterialTheme.colorScheme
                        type = MaterialTheme.typography
                        androidx.compose.runtime.key(shown.value) { shown.value?.invoke() }
                    }
                }
            }
        } else {
            compose.runOnUiThread { shown.value = content }
        }
        compose.waitForIdle()
    }

    private fun context(): Context = compose.activity
    private fun string(id: Int) = context().getString(id)
    private fun text(value: String) = compose.onNodeWithText(value, useUnmergedTree = true)
    private fun tag(value: String) = compose.onNodeWithTag(value, useUnmergedTree = true)
    private fun px(dp: Dp): Float = dp.value * context().resources.displayMetrics.density

    private fun assertDp(expected: Dp, actual: Dp, what: String) =
        assertTrue("$what: expected $expected, was $actual", abs(expected.value - actual.value) <= 0.75f)

    private fun SemanticsNodeInteraction.layout(): TextLayoutResult {
        val results = mutableListOf<TextLayoutResult>()
        fetchSemanticsNode().config[SemanticsActions.GetTextLayoutResult].action!!(results)
        return results.single()
    }

    private fun close(a: Color, b: Color, tolerance: Float = 0.03f) =
        abs(a.red - b.red) <= tolerance && abs(a.green - b.green) <= tolerance && abs(a.blue - b.blue) <= tolerance

    /** Whether any pixel of the tagged node inside [fromDp, toDp) horizontally is close to [colour]. */
    private fun hasColourBetween(nodeTag: String, fromDp: Dp, toDp: Dp, colour: Color): Boolean {
        val pixels = tag(nodeTag).captureToImage().toPixelMap()
        val start = px(fromDp).toInt().coerceIn(0, pixels.width)
        val end = px(toDp).toInt().coerceIn(0, pixels.width)
        for (x in start until end) for (y in 0 until pixels.height) if (close(pixels[x, y], colour, 0.08f)) return true
        return false
    }

    // Hole 56: the appearance follows its preferences

    @Test fun hole56_appearanceFollowsThePreferencesAndKeepAwakeIsReported() {
        val prefs = getAppearancePrefs(context())
        val saved = prefs.all.toMap()
        cleanups += {
            val editor = prefs.edit().clear()
            for ((key, value) in saved) when (value) {
                is Int -> editor.putInt(key, value); is Boolean -> editor.putBoolean(key, value)
                is Long -> editor.putLong(key, value); is Float -> editor.putFloat(key, value)
                is String -> editor.putString(key, value)
                is Set<*> -> editor.putStringSet(key, value.filterIsInstance<String>().toSet())
            }
            editor.commit()
        }
        prefs.edit().putInt(KEY_THEME_MODE, 0).commit()
        val keepAwakeCalls = mutableIntStateOf(0)
        show {
            val appearance = rememberAppearance(LocalContext.current) { keepAwakeCalls.intValue++ }
            Text("mode ${appearance.themeMode}", Modifier.testTag("mode"))
        }
        text("mode 0").assertExistsCompat()
        compose.runOnUiThread { prefs.edit().putInt(KEY_THEME_MODE, 2).commit() }
        compose.waitUntil(5_000) { runCatching { text("mode 2").fetchSemanticsNode() }.isSuccess }
        compose.runOnIdle { assertEquals(0, keepAwakeCalls.intValue) }
        compose.runOnUiThread { prefs.edit().putBoolean(KEY_KEEP_SCREEN_AWAKE, true).commit() }
        compose.waitUntil(5_000) { keepAwakeCalls.intValue == 1 }
        compose.runOnUiThread { prefs.edit().putString("tail_screens_made_up_key", "x").commit() }
        compose.waitForIdle()
        compose.runOnIdle { assertEquals(1, keepAwakeCalls.intValue) }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            // Clearing the file reports a null key, which counts as a keep-awake change.
            compose.runOnUiThread { prefs.edit().clear().commit() }
            compose.waitUntil(5_000) { keepAwakeCalls.intValue == 2 }
            compose.waitUntil(5_000) { runCatching { text("mode 0").fetchSemanticsNode() }.isSuccess }
        }
        // Leaving the composition unregisters the listener.
        show { Text("gone") }
        val before = keepAwakeCalls.intValue
        compose.runOnUiThread { prefs.edit().putBoolean(KEY_KEEP_SCREEN_AWAKE, false).commit() }
        compose.waitForIdle()
        compose.runOnIdle { assertEquals(before, keepAwakeCalls.intValue) }
    }

    private fun SemanticsNodeInteraction.assertExistsCompat() { fetchSemanticsNode() }

    // Holes 59 and 60: a model row's leading icon and check

    private fun row(icon: Boolean, selected: Boolean) = show {
        Box(Modifier.width(360.dp).background(Color.White).testTag("row")) {
            ModelChoiceRow(
                title = "Row title", subtitle = null, selected = selected, onClick = {},
                icon = if (icon) Icons.Rounded.Search else null,
            )
        }
    }

    @Test fun hole59_aRowWithAnIconStartsItsTitleAfterTheIconAndItsGap() {
        row(icon = true, selected = false)
        val rowLeft = tag("row").getUnclippedBoundsInRoot().left
        // 16 start padding, the 22 icon, then the remaining 14 gap.
        assertDp(rowLeft + 52.dp, text("Row title").getUnclippedBoundsInRoot().left, "title start with icon")
        row(icon = false, selected = false)
        assertDp(tag("row").getUnclippedBoundsInRoot().left + 16.dp, text("Row title").getUnclippedBoundsInRoot().left, "title start without icon")
    }

    @Test fun hole59_theLeadingIconIsTintedPrimary() {
        row(icon = true, selected = false)
        assertTrue("primary icon pixels", hasColourBetween("row", 16.dp, 38.dp, colors.primary))
        row(icon = false, selected = false)
        assertFalse("no icon pixels", hasColourBetween("row", 16.dp, 38.dp, colors.primary))
    }

    @Test fun hole60_onlyASelectedRowDrawsAPrimaryCheck() {
        row(icon = false, selected = true)
        assertTrue("check pixels", hasColourBetween("row", 320.dp, 360.dp, colors.primary))
        row(icon = false, selected = false)
        assertFalse("no check pixels", hasColourBetween("row", 320.dp, 360.dp, colors.primary))
    }

    // Hole 61: the alert card (now the Style dialog card: surfaceContainer, radius 28)

    @Test fun hole61_theCardIsTheTonalSurfaceWithRoundedCorners() {
        val magenta = Color(0xFFFF00FF)
        show {
            Box(Modifier.background(magenta).testTag("outer")) {
                Box(Modifier.width(280.dp)) {
                    SenkoDialogCard("Title", null, listOf(
                        SenkoDialogAction("Cancel", Icons.Outlined.Close) {},
                        SenkoDialogAction("Fine", Icons.Outlined.Check) {},
                    ))
                }
            }
        }
        // Material tints only the surface role by elevation, so the card's surfaceContainer is drawn as it is.
        val expected = colors.surfaceContainer
        val pixels = tag("outer").captureToImage().toPixelMap()
        val middle = pixels.height / 2
        assertTrue("card colour at its start edge", close(pixels[px(4.dp).toInt(), middle], expected))
        assertTrue("card colour inside the corner", close(pixels[px(16.dp).toInt(), px(16.dp).toInt()], expected))
        // A 28 radius leaves the very corner to the background.
        assertTrue("rounded top start corner", close(pixels[px(2.dp).toInt(), px(2.dp).toInt()], magenta, 0.1f))
        assertTrue("rounded bottom end corner", close(pixels[pixels.width - px(2.dp).toInt(), pixels.height - px(2.dp).toInt()], magenta, 0.1f))
    }

    // Holes 68 and 69: the onboarding model selection page

    private fun repository(): ProviderRepository {
        val context = context()
        val database = Room.inMemoryDatabaseBuilder(context, ProviderDatabase::class.java).build()
        cleanups += { database.close() }
        val prefs = context.getSharedPreferences("tail_screens_providers", 0)
        prefs.edit().clear().commit()
        cleanups += { prefs.edit().clear().commit() }
        return ProviderRepository(context, prefs, database.providerConfigDao(), false)
    }

    @Test fun hole68_theBarShowsTheTitleBackAndSkip() {
        val providers = repository()
        var backs = 0
        show { OnboardingModelSelectionScreen(providers) { backs++ } }
        text(string(R.string.onboarding_select_models_title)).fetchSemanticsNode()
        compose.onNodeWithContentDescription(string(R.string.common_back)).performClick()
        compose.runOnIdle { assertEquals(1, backs) }
        text(string(R.string.common_skip)).performClick()
        compose.runOnIdle { assertEquals(2, backs) }
        val bar = text(string(R.string.onboarding_select_models_title)).getUnclippedBoundsInRoot()
        val back = compose.onNodeWithContentDescription(string(R.string.common_back)).getUnclippedBoundsInRoot()
        assertTrue("back sits before the title", back.right <= bar.left)
        val root = compose.onRoot().getUnclippedBoundsInRoot()
        assertTrue("skip sits at the end", text(string(R.string.common_skip)).getUnclippedBoundsInRoot().left > root.right / 2)
    }

    @Test fun hole69_theSubtitleThenTheFilterTwelveBelowIt() {
        val providers = repository()
        show { OnboardingModelSelectionScreen(providers) {} }
        val subtitle = text(string(R.string.onboarding_select_models_subtitle))
        val style = subtitle.layout().layoutInput.style
        assertEquals(type.bodyMedium.fontSize, style.fontSize)
        assertEquals(colors.onSurfaceVariant, style.color)
        val root = compose.onRoot().getUnclippedBoundsInRoot()
        val sub = subtitle.getUnclippedBoundsInRoot()
        assertDp(root.left + 16.dp, sub.left, "subtitle start")
        val label = text(string(R.string.onboarding_filter_models)).getUnclippedBoundsInRoot()
        assertTrue("the filter's label is below the subtitle", label.top >= sub.bottom + 12.dp)
        assertTrue("and within the field's first 30", label.top <= sub.bottom + 12.dp + 30.dp)
    }

    // Fixed after the rewrite (known bug 3): the picker's search text survives recreation.

    @Test fun bug3_thePickersSearchTextSurvivesRecreation() {
        val providers = repository()
        val restoration = androidx.compose.ui.test.junit4.StateRestorationTester(compose)
        restoration.setContent {
            SenkoTheme {
                com.usesenko.app.ui.components.UnifiedModelPickerSheet(
                    providerRepository = providers, title = "Picker",
                    modalityFilter = com.usesenko.app.ui.components.PickerModalityFilter.entries.first(),
                    boundGroup = null, boundGroupName = null, selectedId = null, onSelect = {}, onDismiss = {},
                )
            }
        }
        val field = androidx.compose.ui.test.hasSetTextAction()
        compose.onNode(field).performTextInput("made-up model")
        restoration.emulateSavedInstanceStateRestore()
        compose.onNode(field).assertTextContains("made-up model")
    }
}
