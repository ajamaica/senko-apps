package com.usesenko.app.ui.settings

import android.view.WindowManager
import android.view.inspector.WindowInspector
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.click
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.unit.Density
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.test.filters.SdkSuppress
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class EnvironmentVariablesSettingsUiTest {
    @get:Rule val compose = createComposeRule()
    private fun text(id: Int) = InstrumentationRegistry.getInstrumentation().targetContext.getString(id)

    @Test
    fun failedSaveSubmitsEditedDraftAndCancelDismissesWithoutAnotherWrite() {
        val submitted = mutableListOf<EnvVarDraft>()
        var dismissals = 0
        compose.setContent {
            MaterialTheme {
                EnvVarFormSheet(
                    initial = EnvVarDraft(key = "INITIAL", value = "before", note = "old note"),
                    validKey = { true }, duplicateKey = { _, _ -> false },
                    save = { submitted += it; false }, onDismiss = { dismissals++ },
                )
            }
        }
        compose.onAllNodes(hasSetTextAction())[0].performTextReplacement("changed")
        compose.onAllNodes(hasSetTextAction())[1].performTextReplacement("a\t~ b")
        compose.onAllNodes(hasSetTextAction())[2].performTextReplacement(" note ")
        compose.onNodeWithText(text(R.string.env_var_add)).performClick()
        compose.runOnIdle {
            assertEquals(listOf(EnvVarDraft(key = "CHANGED", value = "a\t~ b", note = " note ")), submitted)
            assertEquals(0, dismissals)
        }
        // The text each field holds; the value field draws it as dots until its eye is tapped.
        listOf("CHANGED", "a\t~ b", " note ").forEachIndexed { index, value ->
            compose.onAllNodes(hasSetTextAction())[index].assert(
                SemanticsMatcher.expectValue(SemanticsProperties.InputText, AnnotatedString(value)),
            )
        }
        compose.onAllNodes(hasSetTextAction())[1].assert(
            SemanticsMatcher.expectValue(SemanticsProperties.EditableText, AnnotatedString("\u2022".repeat("a\t~ b".length))),
        )
        compose.onNodeWithText(text(R.string.common_cancel)).performClick()
        compose.runOnIdle {
            assertEquals(1, submitted.size)
            assertEquals(1, dismissals)
        }
    }

    @Test
    fun successfulEditSubmitsChangedValueAndDismissesExactlyOnce() {
        val initial = EnvVarDraft(entryId = "stable", key = "TOKEN", value = "before", note = " note ")
        val submitted = mutableListOf<EnvVarDraft>()
        var dismissals = 0
        compose.setContent {
            MaterialTheme {
                EnvVarFormSheet(
                    initial = initial, validKey = { true }, duplicateKey = { _, _ -> false },
                    save = { submitted += it; true }, onDismiss = { dismissals++ },
                )
            }
        }
        compose.onAllNodes(hasSetTextAction())[1].performTextReplacement("changed\tvalue")
        compose.onNodeWithText(text(R.string.common_save)).performClick()
        compose.runOnIdle {
            assertEquals(listOf(EnvVarDraft("stable", "TOKEN", "changed\tvalue", " note ")), submitted)
            assertEquals(1, dismissals)
        }
    }

    @Test
    @SdkSuppress(minSdkVersion = 30)
    fun keyboardKeepsAddFieldsAndActionsReachable() {
        checkKeyboardReachability(EnvVarDraft(key = "TOKEN"), fontScale = 1f, submit = true)
    }

    @Test
    @SdkSuppress(minSdkVersion = 30)
    fun largeTextKeyboardKeepsEditFieldsAndActionsReachable() {
        checkKeyboardReachability(
            EnvVarDraft(entryId = "stable", key = "TOKEN", value = "before", note = "old note"),
            fontScale = 1.8f,
            submit = false,
        )
    }

    private fun checkKeyboardReachability(initial: EnvVarDraft, fontScale: Float, submit: Boolean) {
        val submitted = mutableListOf<EnvVarDraft>()
        var dismissals = 0
        compose.setContent {
            val density = LocalDensity.current
            CompositionLocalProvider(LocalDensity provides Density(density.density, fontScale)) {
                MaterialTheme {
                    EnvVarFormSheet(
                        initial = initial, validKey = { true }, duplicateKey = { _, _ -> false },
                        save = { submitted += it; true }, onDismiss = { dismissals++ },
                    )
                }
            }
        }
        val value = compose.onAllNodes(hasSetTextAction())[1]
        value.performTouchInput { click() }
        compose.waitUntil(timeoutMillis = 5_000) { keyboardTop() != null }
        value.performTextReplacement("changed\tvalue")
        val note = compose.onAllNodes(hasSetTextAction())[2]
        note.performScrollTo().assertIsDisplayed()
        assertAboveKeyboard(note)
        note.performTouchInput { click() }
        note.performTextReplacement(" updated note ")
        val save = compose.onNodeWithText(text(
            if (initial.entryId == null) R.string.env_var_add else R.string.common_save,
        ))
        val cancel = compose.onNodeWithText(text(R.string.common_cancel))
        save.performScrollTo().assertIsDisplayed()
        cancel.assertIsDisplayed()
        assertAboveKeyboard(save)
        assertAboveKeyboard(cancel)
        (if (submit) save else cancel).performTouchInput { click() }
        compose.runOnIdle {
            assertEquals(1, dismissals)
            assertEquals(
                if (submit) listOf(initial.copy(value = "changed\tvalue", note = " updated note ")) else emptyList(),
                submitted,
            )
        }
    }

    private fun keyboardTop(): Int? = compose.runOnIdle {
        val window = WindowInspector.getGlobalWindowViews().firstOrNull { it.hasWindowFocus() }
            ?: return@runOnIdle null
        val insets = ViewCompat.getRootWindowInsets(window) ?: return@runOnIdle null
        if (!insets.isVisible(WindowInsetsCompat.Type.ime())) return@runOnIdle null
        window.context.getSystemService(WindowManager::class.java).currentWindowMetrics.bounds.bottom -
            insets.getInsets(WindowInsetsCompat.Type.ime()).bottom
    }

    private fun assertAboveKeyboard(node: SemanticsNodeInteraction) {
        val keyboardTop = checkNotNull(keyboardTop()) { "The real software keyboard must remain open" }
        val bounds = node.fetchSemanticsNode().boundsInWindow
        assertTrue("Control must have visible height: $bounds", bounds.height > 0)
        assertTrue("Control $bounds must be above keyboard at $keyboardTop", bounds.bottom <= keyboardTop)
    }
}
