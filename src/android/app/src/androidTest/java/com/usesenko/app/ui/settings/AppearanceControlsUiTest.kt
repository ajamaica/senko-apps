package com.usesenko.app.ui.settings

import android.content.SharedPreferences
import androidx.activity.ComponentActivity
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasAnyDescendant
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTouchInput
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class AppearanceControlsUiTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private val fontKeys = listOf(KEY_FONT_CHAT_INPUT, KEY_FONT_MESSAGE, KEY_FONT_APP_BASE)

    private fun restore(prefs: SharedPreferences, previous: Map<String, Any?>) {
        val editor = prefs.edit()
        previous.forEach { (key, value) ->
            when (value) {
                null -> editor.remove(key)
                is Int -> editor.putInt(key, value)
                is String -> editor.putString(key, value)
                else -> error("Unexpected appearance fixture value: $key")
            }
        }
        assertTrue(editor.commit())
        previous.forEach { (key, value) -> assertEquals(value, prefs.all[key]) }
    }

    @Test fun themePersistsAndCallsBackAfterStorePublication() {
        val prefs = getAppearancePrefs(compose.activity)
        val previous = mapOf(KEY_THEME_MODE to prefs.all[KEY_THEME_MODE])
        val events = mutableListOf<String>()
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { p, key ->
            if (key == KEY_THEME_MODE) events += "listener:${p.getInt(key, 0)}"
        }
        assertTrue(prefs.edit().putInt(KEY_THEME_MODE, 0).commit())
        prefs.registerOnSharedPreferenceChangeListener(listener)
        try {
            compose.setContent {
                SenkoTheme {
                    AppearanceScreen(onBack = {}, onThemeChanged = {
                        assertEquals(it, prefs.getInt(KEY_THEME_MODE, 0))
                        events += "callback:$it"
                    })
                }
            }
            // Light and Dark also name icon choices. Bind the actual theme group.
            val themeGroup = SemanticsMatcher.keyIsDefined(SemanticsProperties.SelectableGroup) and
                hasAnyDescendant(hasText("System"))
            for ((label, value) in listOf("Light" to 1, "Dark" to 2, "System" to 0)) {
                compose.onNode(hasText(label) and hasAnyAncestor(themeGroup))
                    .performScrollTo().performClick().assertIsSelected()
                compose.runOnIdle { assertEquals(value, prefs.getInt(KEY_THEME_MODE, -1)) }
            }
            compose.runOnIdle {
                assertEquals(listOf("listener:1", "callback:1", "listener:2", "callback:2", "listener:0", "callback:0"), events)
            }
        } finally {
            prefs.unregisterOnSharedPreferenceChangeListener(listener)
            restore(prefs, previous)
        }
    }

    @Test fun allThreeSlidersCommitOnReleaseAndResetInOnePublication() {
        val prefs = getAppearancePrefs(compose.activity)
        val previous = fontKeys.associateWith { prefs.all[it] }
        assertTrue(prefs.edit().apply { fontKeys.forEach { putInt(it, 0) } }.commit())
        val observed = mutableListOf<List<Int>>()
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { p, key ->
            if (key in fontKeys) observed += fontKeys.map { p.getInt(it, 0) }
        }
        prefs.registerOnSharedPreferenceChangeListener(listener)
        try {
            compose.setContent { SenkoTheme { AppearanceScreen(onBack = {}) } }
            val sliders = compose.onAllNodes(SemanticsMatcher.keyIsDefined(SemanticsProperties.ProgressBarRangeInfo))
            sliders.assertCountEquals(3)
            for (index in fontKeys.indices) {
                sliders[index].performScrollTo()
                val bounds = sliders[index].fetchSemanticsNode().boundsInRoot
                // The rendered A labels deliberately clear their text semantics.
                // Identify the two real clearing nodes beside this slider by bounds,
                // then inspect click AND focus capability, not only current focus.
                val decorations = compose.onAllNodes(SemanticsMatcher("cleared font decoration") {
                    it.config.isClearingSemantics &&
                        it.boundsInRoot.height > 0 && it.boundsInRoot.width > 0 &&
                        it.boundsInRoot.center.y >= bounds.top && it.boundsInRoot.center.y <= bounds.bottom &&
                        (it.boundsInRoot.center.x < bounds.left || it.boundsInRoot.center.x > bounds.right)
                }, useUnmergedTree = true).fetchSemanticsNodes()
                // Slider accessibility bounds overlap the glyph edges slightly
                // (5 px on the baseline phone); their centers still flank it.
                assertEquals("Two decorative A nodes must flank slider $index; slider=$bounds", 2, decorations.size)
                assertTrue(decorations.any { it.boundsInRoot.center.x < bounds.left })
                assertTrue(decorations.any { it.boundsInRoot.center.x > bounds.right })
                decorations.forEach {
                    assertFalse(it.config.contains(SemanticsActions.OnClick))
                    assertFalse(it.config.contains(SemanticsActions.RequestFocus))
                    assertFalse(it.config.contains(SemanticsProperties.Focused))
                }
                val before = fontKeys.map { prefs.getInt(it, 0) }
                sliders[index].performTouchInput {
                    down(center)
                    moveTo(Offset(width - 1f, center.y))
                }
                compose.runOnIdle { assertEquals(before, fontKeys.map { prefs.getInt(it, 0) }) }
                sliders[index].performTouchInput { up() }
                compose.runOnIdle {
                    assertEquals(before.mapIndexed { i, value -> if (i == index) 3 else value }, fontKeys.map { prefs.getInt(it, 0) })
                }
            }
            compose.runOnIdle { observed.clear() }
            compose.onNodeWithText("Reset to Defaults").performScrollTo().performClick()
            compose.runOnIdle {
                assertEquals(listOf(0, 0, 0), fontKeys.map { prefs.getInt(it, -1) })
                assertTrue(observed.isNotEmpty())
                assertTrue(observed.all { it == listOf(0, 0, 0) })
            }
        } finally {
            prefs.unregisterOnSharedPreferenceChangeListener(listener)
            restore(prefs, previous)
        }
    }

    @Test fun languageCancelKeepsSavedSelection() {
        val prefs = getAppearancePrefs(compose.activity)
        val previous = prefs.all[KEY_LANGUAGE]
        val wasPresent = prefs.contains(KEY_LANGUAGE)
        compose.setContent { SenkoTheme { AppearanceScreen(onBack = {}) } }
        compose.onNodeWithText("Language").performScrollTo().performClick()
        compose.onNodeWithText("Cancel").performClick()
        compose.runOnIdle {
            assertEquals(previous, prefs.all[KEY_LANGUAGE])
            assertEquals(wasPresent, prefs.contains(KEY_LANGUAGE))
        }
    }
}
