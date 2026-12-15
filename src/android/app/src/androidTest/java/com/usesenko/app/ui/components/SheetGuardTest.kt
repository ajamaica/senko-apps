package com.usesenko.app.ui.components

import android.os.Build
import androidx.activity.ComponentActivity
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import com.usesenko.app.publish.PublishConsentRequest
import com.usesenko.app.publish.PublishConsentSheet
import com.usesenko.app.ui.settings.EnvVarDraft
import com.usesenko.app.ui.settings.EnvVarFormSheet
import org.junit.Rule
import org.junit.Test

/**
 * The bottom sheets a link or the agent can open with something filled in drop taps that come through another app's
 * window and, on Android 12+, find their own window to hide other apps' overlays.
 */
class SheetGuardTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private val filtered = SemanticsMatcher.expectValue(ObscuredTouchGuard.Filtered, true)
    private val overlaysHidden = SemanticsMatcher.expectValue(ObscuredTouchGuard.OverlaysHidden, Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)

    private fun guarded() {
        compose.waitUntil(10_000) { runCatching { compose.onNode(filtered, useUnmergedTree = true).assertExists() }.isSuccess }
        compose.onNode(overlaysHidden, useUnmergedTree = true).assertExists()
    }

    @Test fun theEnvironmentVariableSheetALinkOpensIsGuarded() {
        compose.setContent {
            EnvVarFormSheet(
                initial = EnvVarDraft(key = "OPENAI_API_KEY", value = "from-a-link", note = ""),
                validKey = { true }, duplicateKey = { _, _ -> false }, save = { true }, onDismiss = {},
            )
        }
        guarded()
    }

    @Test fun thePublishSheetFindsItsWindow() {
        compose.setContent {
            PublishConsentSheet(PublishConsentRequest(PublishConsentRequest.Kind.PUBLISH, "Fixture", "/var/senko/workspace/site",
                url = null, files = 1, bytes = 10, showsTerms = false, key = "fixture")) {}
        }
        guarded()
    }
}
