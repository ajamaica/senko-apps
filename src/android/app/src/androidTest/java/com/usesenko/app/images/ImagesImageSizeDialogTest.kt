package com.usesenko.app.images

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.test.junit4.StateRestorationTester
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import com.usesenko.app.images.ui.ImageSizeDialog
import com.usesenko.app.images.ui.ImageSizeRequest
import java.util.UUID
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test

class ImagesImageSizeDialogTest {
    @get:Rule val rule = createComposeRule()

    @Test fun typingWidthUpdatesLockedHeightAndValidity() {
        rule.setContent { ImageSizeDialog(ImageSizeRequest(4000, 3000, null), busy = false, onDismiss = {}, onApply = { _, _ -> }) }
        rule.onNodeWithTag("images.imageSize.width").performTextReplacement("2000")
        rule.onNodeWithTag("images.imageSize.height").assertTextContains("1500")
        rule.onNodeWithTag("images.imageSize.apply").assertIsEnabled()
        rule.onNodeWithTag("images.imageSize.width").performTextReplacement("0")
        rule.onNodeWithTag("images.imageSize.apply").assertIsNotEnabled()
    }

    @Test fun busyEditorDisablesApply() {
        rule.setContent { ImageSizeDialog(ImageSizeRequest(4000, 3000, null), busy = true, onDismiss = {}, onApply = { _, _ -> }) }
        rule.onNodeWithTag("images.imageSize.apply").assertIsNotEnabled()
    }

    /**
     * ImagesActivity is recreated on rotation and folding: the open dialog (the editor bar's saveable `sizing`),
     * its revision and the typed width and height come back from the saved instance state.
     */
    @Test fun openDialogWithTypedValuesSurvivesRecreation() {
        val identity = ImageIdentity(UUID.randomUUID(), 7, 42)
        var applied: Pair<Int, Int>? = null
        var request: ImageSizeRequest? = null
        val tester = StateRestorationTester(rule)
        tester.setContent {
            var sizing by rememberSaveable(stateSaver = ImageSizeRequest.Saver) { mutableStateOf<ImageSizeRequest?>(ImageSizeRequest(4000, 3000, identity)) }
            sizing?.let { open ->
                request = open
                ImageSizeDialog(open, busy = false, onDismiss = { sizing = null }) { w, h -> applied = w to h }
            }
        }
        rule.onNodeWithTag("images.imageSize.width").performTextReplacement("2000")
        rule.onNodeWithTag("images.imageSize.height").assertTextContains("1500")
        request = null
        tester.emulateSavedInstanceStateRestore()
        rule.onNodeWithTag("images.imageSize.width").assertIsDisplayed().assertTextContains("2000")
        rule.onNodeWithTag("images.imageSize.height").assertTextContains("1500")
        assertEquals(ImageSizeRequest(4000, 3000, identity), request)
        rule.onNodeWithTag("images.imageSize.apply").assertIsEnabled()
    }
}
