package com.usesenko.app.ui.voice

import android.os.Bundle
import android.view.accessibility.AccessibilityNodeInfo
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.MainActivity
import com.usesenko.app.SenkoApp
import com.usesenko.app.office.editor.click
import com.usesenko.app.office.editor.node
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.speech.RecognitionState
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith

/** The UI gets a synthetic capture. No permission, provider or real user notes are involved. */
@RunWith(AndroidJUnit4::class)
class VoiceNotesFlowTest {
    @get:Rule val temp = TemporaryFolder()

    @Test fun finishReviewsLocallyAndEditsWithoutGeneratingNotes() {
        val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as SenkoApp
        val files = VoiceMeetingFiles(File(temp.root, "draft.json"), File(temp.root, "Voice"))
        val model = onMain { VoiceWorkspaceModel(app, VoiceMode.MEETING, files) }
        try {
            ActivityScenario.launch(MainActivity::class.java).use { scenario ->
                scenario.onActivity { activity ->
                    activity.setContent {
                        SenkoTheme(darkTheme = false) {
                            var editing by remember { mutableStateOf(false) }
                            Box(Modifier.fillMaxSize().systemBarsPadding().semantics { testTagsAsResourceId = true }) {
                                VoiceNotesTab(model, RecognitionState.IDLE, editing, { editing = it }, {}, {
                                    model.notePage = NotePage.CAPTURE
                                    model.running = !model.running
                                    model.transcript = "Meet on Saturday"
                                }, {}, {}, {}, "English", listOf("en-US"), { it })
                            }
                        }
                    }
                }
                click("voice.mic")
                assertNotNull(waitFor { node("voice.stop") })
                click("voice.mic")
                assertFalse(onMain { model.running })
                assertTrue(onMain { model.notePage == NotePage.CAPTURE })
                click("voice.mic")
                assertTrue(onMain { model.running })
                click("voice.stop")
                assertNotNull(waitFor { node("voice.createNotes") })
                assertFalse(onMain { model.busy || model.running })
                assertEquals("Meet on Saturday", files.readDraft()?.transcript)
                click("voice.edit")
                val field = requireNotNull(waitFor { node("voice.edit.input") })
                assertTrue(field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, Bundle().apply {
                    putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, "Meet on Sunday")
                }))
                click("voice.edit.save")
                assertNotNull(waitFor { files.readDraft()?.takeIf { it.transcript == "Meet on Sunday" } })
                assertTrue(files.entries().isEmpty())
            }
        } finally { onMain { model.close() } }
    }
}
