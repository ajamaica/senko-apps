package com.usesenko.app.ui.settings

import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextReplacement
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.data.repository.MCPRepository.MCPServerConfig
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ConnectedServicesSettingsUiTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    @Test fun importUsesCurrentTextAndDisablesCommitAfterInvalidEdit() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val commits = mutableListOf<String>()
        var done = false
        compose.setContent {
            MaterialTheme {
                Column {
                    MCPImportTab(
                        preview = { text -> if (text == "valid-fixture") 2 else 0 },
                        commit = { text ->
                            commits += text
                            listOf(MCPServerConfig(
                                id = "synthetic-disabled", enabled = false,
                                url = "https://example.invalid/mcp", createdAt = 123L,
                            ))
                        },
                        onDone = { done = true },
                    )
                }
            }
        }
        val field = compose.onNode(hasSetTextAction())
        val button = compose.onNodeWithText(context.getString(R.string.mcp_import_submit))
        field.performTextReplacement("valid-fixture")
        button.assertIsEnabled()
        field.performTextReplacement("invalid-fixture")
        button.assertIsNotEnabled()
        compose.runOnIdle {
            assertTrue(commits.isEmpty())
            assertFalse(done)
        }
        field.performTextReplacement("valid-fixture")
        button.assertIsEnabled().performClick()
        compose.runOnIdle {
            assertEquals(listOf("valid-fixture"), commits)
            assertTrue(done)
        }
    }
}
