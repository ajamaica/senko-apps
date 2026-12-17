package com.usesenko.app.ui.voice

import android.content.Context
import android.content.Intent
import android.graphics.Rect
import android.os.Bundle
import android.os.SystemClock
import android.view.MotionEvent
import android.view.accessibility.AccessibilityNodeInfo
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.MainActivity
import com.usesenko.app.SenkoApp
import com.usesenko.app.office.editor.click
import com.usesenko.app.office.editor.idle
import com.usesenko.app.office.editor.node
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.speech.RecognitionState
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/** Real Translate UI and IME, with a counted mic callback that never opens audio hardware. */
@RunWith(AndroidJUnit4::class)
class TranslateComposerTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context get() = instrumentation.targetContext
    private var scenario: ActivityScenario<MainActivity>? = null
    private var model: VoiceWorkspaceModel? = null
    private var activity: MainActivity? = null
    private var micCalls = 0
    private var savedLanguages = emptyMap<String, String?>()

    @Before fun showTranslate() {
        val prefs = context.getSharedPreferences("senko_voice", Context.MODE_PRIVATE)
        savedLanguages = listOf("language_a", "language_b").associateWith { prefs.getString(it, null) }
        scenario = ActivityScenario.launch(Intent(context, MainActivity::class.java))
        scenario!!.onActivity { host ->
            activity = host
            val workspace = VoiceWorkspaceModel(context.applicationContext as SenkoApp, VoiceMode.TRANSLATE)
            model = workspace
            workspace.setLanguage(SIDE_A, "en-US")
            workspace.setLanguage(SIDE_B, "es-ES")
            host.setContent {
                SenkoTheme(darkTheme = false) {
                    Box(Modifier.fillMaxSize().systemBarsPadding().imePadding().semantics { testTagsAsResourceId = true }) {
                        VoiceTranslateTab(workspace, listOf("en-US", "es-ES"), { it }, RecognitionState.IDLE,
                            onMic = { micCalls++; workspace.running = !workspace.running }, onTypingChanged = {}, messages = {})
                    }
                }
            }
        }
        need("voice.composer.0")
    }

    @After fun closeTranslate() {
        onMain { model?.close() }
        scenario?.close()
        val editor = context.getSharedPreferences("senko_voice", Context.MODE_PRIVATE).edit()
        savedLanguages.forEach { (key, value) -> if (value == null) editor.remove(key) else editor.putString(key, value) }
        editor.commit()
    }

    private fun need(tag: String): AccessibilityNodeInfo =
        waitFor { node(tag) } ?: throw AssertionError("Missing $tag")

    private fun until(message: String, predicate: () -> Boolean) {
        assertNotNull(message, waitFor { true.takeIf { predicate() } })
    }

    private fun open(side: Int) {
        click("voice.speaker.$side")
        click("voice.composer.$side")
        need("voice.input")
    }

    private fun setDraft(text: String) {
        assertTrue(need("voice.input").performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text)
        }))
        until("The draft is editable") { node("voice.input")?.text?.toString() == text }
    }

    private fun keyboardVisible(): Boolean = onMain {
        ViewCompat.getRootWindowInsets(activity!!.window.decorView)?.isVisible(WindowInsetsCompat.Type.ime()) == true
    }

    /** Native pointer events on blank canvas, not an accessibility dismissal callback. */
    private fun tapOutside() {
        val bounds = Rect().also(need("voice.composer.surface")::getBoundsInScreen)
        val x = bounds.exactCenterX()
        val y = bounds.top - 4 * context.resources.displayMetrics.density
        val downTime = SystemClock.uptimeMillis()
        for (action in listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP)) {
            val event = MotionEvent.obtain(downTime, SystemClock.uptimeMillis(), action, x, y, 0)
            try { assertTrue(instrumentation.uiAutomation.injectInputEvent(event, true)) } finally { event.recycle() }
        }
        until("Outside tap returns to bubbles") { node("voice.input") == null && node("voice.auto") != null }
        until("Outside tap hides the keyboard") { !keyboardVisible() }
        assertEquals(0, onMain { micCalls })
        assertFalse(onMain { model!!.running })
        need("voice.status")
    }

    @Test fun jumpToBottomAppearsWhenScrolledUpReturnsToMicAndHidesWhileTyping() {
        onMain {
            repeat(12) { i ->
                model!!.turns += VoiceTurn(id = 1_000L + i, side = i % 2, sourceLanguage = if (i % 2 == 0) "en-US" else "es-ES",
                    targetLanguage = if (i % 2 == 0) "es-ES" else "en-US", sourceText = "Turn $i", translatedText = "Turno $i")
            }
        }
        // The mic is always present. Wait for the list to settle on the last turn.
        until("The latest turn is visible and there is no jump button") {
            node("voice.turn.1011") != null && node("voice.scrollToBottom") == null
        }
        val before = Rect().also(need("voice.auto")::getBoundsInScreen)
        until("Mic stays pinned while scrolling to older turns") {
            node("voice.transcript")?.performAction(AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD)
            node("voice.auto") != null && node("voice.scrollToBottom") != null
        }
        assertEquals(before, Rect().also(need("voice.auto")::getBoundsInScreen))
        click("voice.scrollToBottom")
        until("The jump returns to the mic and hides itself") { node("voice.auto") != null && node("voice.scrollToBottom") == null }
        assertEquals(0, onMain { micCalls })
        // Typing pins the editor; the jump button never shows over it.
        open(SIDE_A)
        node("voice.transcript")?.performAction(AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD)
        idle(400)
        assertNull(node("voice.scrollToBottom"))
    }

    @Test fun selectedSpeakerHasVisibleIndicatorAndControlsMicrophoneLanguage() {
        for (side in listOf(SIDE_B, SIDE_A)) {
            click("voice.speaker.$side")
            until("Selected bubble follows the speaker") { node("voice.speaker.$side")?.isChecked == true }
            need("voice.speaker.selected.$side")
            assertNull(node("voice.speaker.selected.${1 - side}"))
            assertEquals(side, onMain { model!!.speaker })
            assertEquals(0, onMain { micCalls })
        }
    }

    @Test fun outsideTapPreservesIndependentLanguageDraftsWithoutCallingMic() {
        open(SIDE_A)
        assertFalse(need("voice.send").isEnabled)
        setDraft("   ")
        assertFalse(need("voice.send").isEnabled)
        setDraft("First draft\nSecond line")
        until("Nonblank input enables send") { node("voice.send")?.isEnabled == true }
        until("The software keyboard is visible") { keyboardVisible() }
        tapOutside()
        open(SIDE_B)
        assertFalse(need("voice.send").isEnabled)
        setDraft("Otro borrador")
        tapOutside()
        for ((side, draft) in listOf(SIDE_A to "First draft\nSecond line", SIDE_B to "Otro borrador")) {
            open(side)
            assertEquals(draft, need("voice.input").text.toString())
            tapOutside()
        }
    }

    @Test fun composerMicClosesInputInvokesListeningAndRetainsDraft() {
        open(SIDE_B)
        setDraft("Keep this draft")
        val mic = Rect().also(need("voice.auto")::getBoundsInScreen)
        val density = context.resources.displayMetrics.density
        assertTrue(mic.width() / density >= 48f)
        assertTrue(mic.height() / density >= 48f)
        click("voice.auto")
        until("Mic leaves the composer") { node("voice.input") == null }
        until("Mic hides the keyboard") { !keyboardVisible() }
        assertEquals(1, onMain { micCalls })
        assertTrue(onMain { model!!.running })
        need("voice.status")
        click("voice.auto")
        open(SIDE_B)
        assertEquals("Keep this draft", need("voice.input").text.toString())
    }

    @Test fun busyTranslationDisablesSendWithoutDiscardingInput() {
        open(SIDE_A)
        setDraft("Keep while busy")
        onMain { model!!.busy = true }
        until("Busy disables send") { node("voice.send")?.isEnabled == false }
        assertEquals("Keep while busy", need("voice.input").text.toString())
        onMain { model!!.busy = false }
        until("Send is enabled after busy clears") { node("voice.send")?.isEnabled == true }
    }
}
