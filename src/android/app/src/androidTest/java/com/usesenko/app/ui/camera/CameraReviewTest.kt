package com.usesenko.app.ui.camera

import android.graphics.BitmapFactory
import androidx.compose.runtime.*
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test

/** Exercise the production review without granting a camera permission or sending a message. */
class CameraReviewTest {
    @get:Rule val rule = createComposeRule()
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val photo = CameraPhoto(
        BitmapFactory.decodeResource(context.resources, R.drawable.onboarding_kyoto),
        File(context.cacheDir, "camera-review-test.jpg"),
    )
    private var used: String? = null

    private fun show(start: CameraMode, ar: CameraARRuler? = null) {
        rule.setContent {
            SenkoTheme(darkTheme = false) {
                var mode by remember { mutableStateOf(start) }
                var question by remember { mutableStateOf("") }
                var source by remember { mutableStateOf("Taller de cerámica") }
                var original by remember { mutableStateOf(false) }
                var metric by remember { mutableStateOf(true) }
                var points by remember { mutableStateOf(emptyList<PhotoPoint>()) }
                var reference by remember { mutableStateOf("") }
                val estimate = photoEstimate(points, photo.bitmap.width, photo.bitmap.height, reference.toDoubleOrNull() ?: 0.0)
                CameraReview(
                    shot = photo, mode = mode, select = { mode = it },
                    points = points, mark = { points = points + it }, annotated = ar != null,
                    question = question, ask = { question = it },
                    enabled = mode != CameraMode.MEASURE || estimate != null || ar != null,
                    loading = false, error = null, hint = null, retake = {}, pick = {},
                    use = { used = cameraDraft(mode, question, source, "English", ar?.summary(metric)) },
                ) { expanded, expand ->
                    when (mode) {
                        CameraMode.ASK -> CameraAskReview(null, question, { question = it }, expanded)
                        CameraMode.MEASURE -> CameraMeasureReview(ar, metric, { metric = it }, points.size,
                            { points = points.dropLast(1) }, { points = emptyList() }, reference, { reference = it },
                            "cm", {}, estimate?.let { String.format(java.util.Locale.US, "%.1f", it) }, expanded, expand)
                        else -> CameraTextReview(mode == CameraMode.TRANSLATE, false, null, source,
                            "Pottery workshop", "es", "English", listOf("en"), {}, {}, original,
                            { original = !original }, null, {}, expanded, expand, { source = it })
                    }
                }
            }
        }
    }

    @Test fun reviewPreservesTheQuestionAcrossModesAndWaitsForContinue() {
        show(CameraMode.ASK)
        rule.onNodeWithText(context.getString(R.string.camera_suggest_what)).performClick()
        rule.onNodeWithTag("camera.mode.read").performClick()
        rule.onNodeWithTag("camera.editText").performClick()
        rule.onNodeWithTag("camera.recognizedText").performTextReplacement("Estudio 12")
        rule.onNodeWithTag("camera.recognizedText.save").performClick()
        rule.onNodeWithTag("camera.source").assertTextContains("Estudio 12")
        rule.onNodeWithTag("camera.mode.ask").performClick()
        rule.onNodeWithTag("camera.question").assertTextContains(context.getString(R.string.camera_suggest_what))
        rule.onNodeWithTag("camera.mode.read").performClick()
        rule.runOnIdle { assertNull(used) }
        rule.onNodeWithTag("camera.usePhoto").performClick()
        rule.runOnIdle { assertTrue(used.orEmpty().contains("Estudio 12")) }
    }

    @Test fun optionalQuestionWaitsForAnExplicitSave() {
        show(CameraMode.READ)
        rule.onNodeWithTag("camera.addQuestion").performClick()
        rule.onNodeWithTag("camera.question").performTextReplacement("What time does it start?")
        rule.onNodeWithTag("camera.question.save").performClick()
        rule.onNodeWithText("What time does it start?").assertExists()
        rule.runOnIdle { assertNull(used) }
        rule.onNodeWithTag("camera.usePhoto").performClick()
        rule.runOnIdle { assertTrue(used.orEmpty().contains("What time does it start?")) }
    }

    @Test fun expandedTranslationShowsBothLanguages() {
        show(CameraMode.TRANSLATE)
        rule.onNodeWithTag("camera.liveTranslation").assertIsDisplayed()
        rule.onNodeWithTag("camera.expand").performClick()
        rule.onNodeWithText("Taller de cerámica").assertExists()
        rule.onNodeWithText(context.getString(R.string.camera_show_original)).performClick()
        rule.onNodeWithTag("camera.source").assertTextContains("Taller de cerámica")
        rule.onNodeWithText("Pottery workshop").assertExists()
        rule.runOnIdle { assertNull(used) }
    }

    @Test fun markedReferenceSurvivesExpansion() {
        show(CameraMode.MEASURE)
        rule.onNodeWithTag("camera.usePhoto").assertIsNotEnabled()
        rule.onNodeWithTag("camera.referenceLength").performTextReplacement("10")
        for ((x, y) in listOf(.1f to .3f, .3f to .3f, .1f to .7f, .5f to .7f)) {
            rule.onNodeWithTag("camera.ruler").performTouchInput { click(percentOffset(x, y)) }
        }
        rule.onNodeWithTag("camera.measurementResult").assertTextContains("20.0 cm")
        rule.onNodeWithTag("camera.expand").performClick()
        rule.onNodeWithTag("camera.measurementResult").assertTextContains("20.0 cm")
        rule.onNodeWithTag("camera.usePhoto").assertIsEnabled()
    }

    @Test fun arReviewConvertsTheCapturedLine() {
        show(CameraMode.MEASURE, CameraARRuler().add(Vec3(0f, 0f, 0f)).add(Vec3(0.455f, 0f, 0f)))
        rule.onNodeWithTag("camera.measurementResult").assertTextContains("cm", substring = true)
        rule.onNodeWithText("in").performClick()
        rule.onNodeWithTag("camera.measurementResult").assertTextContains("in", substring = true)
        rule.runOnIdle { assertNull(used) }
    }
}
