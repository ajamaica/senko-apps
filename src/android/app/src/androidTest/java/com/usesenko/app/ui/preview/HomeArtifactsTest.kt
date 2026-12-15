package com.usesenko.app.ui.preview

import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.Surface
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.Rule
import org.junit.Test

class HomeArtifactsTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()

    @Test fun emptyHomeHidesArtifactsAndViewAllKeepsEveryPinReachable() {
        check(android.os.Build.FINGERPRINT.contains("generic") || android.os.Build.MODEL.contains("sdk"))
        val prefs = ui.activity.getSharedPreferences("pinned_artifacts", 0)
        val before = prefs.getString("items", null)
        val viewAll = ui.activity.getString(R.string.home_artifacts_view_all)
        try {
            prefs.edit().remove("items").commit()
            lateinit var store: ArtifactStore
            ui.setContent {
                SenkoTheme {
                    store = rememberArtifactStore()
                    Surface(Modifier.fillMaxSize()) { HomeArtifacts(store) }
                }
            }
            ui.onNodeWithText(viewAll).assertDoesNotExist()
            ui.runOnIdle {
                for (i in 1..5) store.toggle("file:///home-artifact-test-$i.html", "Creation $i")
            }
            ui.onNodeWithText(viewAll).assertIsDisplayed()
            ui.onNodeWithContentDescription("Creation 5").assertIsDisplayed()
            ui.onNodeWithContentDescription("Creation 2").assertIsDisplayed()
            ui.onNodeWithText("Creation 1").assertDoesNotExist()
            ui.onNodeWithText(viewAll).performClick()
            ui.onNodeWithText("Creation 1").performScrollTo().assertIsDisplayed()
            ui.onNodeWithText(ui.activity.getString(R.string.done)).performClick()
            ui.runOnIdle {
                for (i in 1..5) store.toggle("file:///home-artifact-test-$i.html", "Creation $i")
            }
            ui.onNodeWithText(viewAll).assertDoesNotExist()
            ui.onNodeWithText("Creation 5").assertDoesNotExist()
        } finally {
            prefs.edit().apply { if (before == null) remove("items") else putString("items", before) }.commit()
        }
    }
}
