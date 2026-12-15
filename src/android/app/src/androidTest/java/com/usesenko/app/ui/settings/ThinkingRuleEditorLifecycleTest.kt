package com.usesenko.app.ui.settings

import androidx.activity.ComponentActivity
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.provider.thinking.*
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ThinkingRuleEditorLifecycleTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    @Test fun actualEditorRetainsDraftOnFalseAndThrowThenDismissesOnceOnSuccess() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("senkoModelSettingsDisposable") == "true")
        val shown = mutableStateOf(true)
        var attempts = 0
        var dismissals = 0
        val rule = ThinkingRule(ThinkingRule.Kind.CUSTOM, ThinkingRule.Scope.AllModels, ThinkingWireFormat.ReasoningEffort(null), label = "opening", id = "existing")
        compose.setContent { SenkoTheme {
            if (shown.value) ThinkingRuleEditor(ThinkingRuleEditorRequest(rule.id, rule, false),
                onDismiss = { dismissals++; shown.value = false }, onSave = { draft ->
                    assertEquals("Retained draft", draft.label)
                    attempts++
                    when (attempts) { 1 -> false; 2 -> error("Controlled failure"); else -> true }
                })
        } }
        compose.onNodeWithText("opening").performTextReplacement("Retained draft")
        val save = compose.activity.getString(R.string.common_save)
        repeat(2) {
            compose.onNodeWithText(save).performClick()
            compose.onNodeWithText("Retained draft").assertExists()
            compose.onNodeWithText(compose.activity.getString(R.string.soul_save_error_generic)).assertExists()
            compose.runOnIdle { assertEquals(0, dismissals) }
        }
        compose.onNodeWithText(save).performClick()
        compose.runOnIdle { assertEquals(3, attempts); assertEquals(1, dismissals) }
        compose.onNodeWithText("Retained draft").assertDoesNotExist()
    }
}
