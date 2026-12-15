package com.usesenko.app.ui.settings

import androidx.activity.ComponentActivity
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.StateRestorationTester
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class SettingsNavigationUiTest {
    @get:Rule
    val compose = createAndroidComposeRule<ComponentActivity>()

    private fun row(title: String) = compose.onNodeWithText(title)

    private fun clickRow(title: String) {
        row(title).performScrollTo().performClick()
        compose.waitForIdle()
    }

    @Test
    fun advancedSurvivesRestorationAndBackReturnsToSettings() {
        val restoration = StateRestorationTester(compose)
        var outerBackCalls = 0
        restoration.setContent {
            SenkoTheme {
                SettingsScreen(
                    onBack = { outerBackCalls++ },
                    onNavigate = {},
                )
            }
        }

        clickRow("Advanced")
        row("Advanced settings").assertIsDisplayed()
        restoration.emulateSavedInstanceStateRestore()
        row("Advanced settings").assertIsDisplayed()
        compose.onNodeWithContentDescription("Back").performClick()
        row("Settings").assertIsDisplayed()
        assertEquals(0, outerBackCalls)
        compose.onNodeWithContentDescription("Close").performClick()
        assertEquals(1, outerBackCalls)
    }

    @Test
    fun advancedRowsKeepTheirOriginalDestinations() {
        val events = mutableListOf<String>()
        compose.setContent {
            SenkoTheme {
                SettingsScreen(
                    onBack = {},
                    onNavigate = { events += it.name },
                )
            }
        }

        clickRow("Advanced")
        val cases = listOf(
            "Model groups" to "ModelGroups",
            "Skills" to "Skills",
            "Assistant identity" to "Soul",
            "Memory" to "Memory",
            "Connected services" to "Mcp",
            "Environment variables" to "EnvironmentVariables",
            "Storage" to "Storage",
            "Shared folders" to "SharedFolders",
            "External folders" to "MountedFolders",
            "Logs" to "Logs",
        )
        for ((label, event) in cases) {
            clickRow(label)
            assertEquals(event, events.last())
        }
        assertEquals(cases.map { it.second }, events)
    }
}
