package com.usesenko.app.images

import android.app.Application
import android.view.KeyEvent
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextReplacement
import androidx.test.core.app.ApplicationProvider
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.images.ui.ImagesScreen
import com.usesenko.app.ui.theme.SenkoTheme
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import java.io.File
import java.util.UUID

/** P3 Task 11 on a device: real hardware KeyEvents through the editor's root (iOS twin: ImagesKeyCommandsTests' host tests). */
class ImagesKeysDeviceTest {
    @get:Rule val rule = createComposeRule()
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val root = File(app.filesDir, "images-keys-test-${UUID.randomUUID()}")
    private val model = ImagesModel(app, root)
    private val instrumentation = InstrumentationRegistry.getInstrumentation()

    @After fun tearDown() {
        ImagesEditorLayout.wideMinWidthOverride = null
        model.library(); model.submit {}.get(); model.shutdown(); root.deleteRecursively()
    }

    private fun flush() { rule.waitForIdle(); model.submit {}.get(); rule.waitForIdle() }
    private fun steps() = model.state.value.document?.optJSONArray("history")?.length() ?: 0

    private fun key(code: Int, meta: Int = 0) {
        val now = android.os.SystemClock.uptimeMillis()
        val ctrl = meta and KeyEvent.META_CTRL_ON != 0
        if (ctrl) instrumentation.sendKeySync(KeyEvent(now, now, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_CTRL_LEFT, 0, meta))
        instrumentation.sendKeySync(KeyEvent(now, now, KeyEvent.ACTION_DOWN, code, 0, meta))
        instrumentation.sendKeySync(KeyEvent(now, now + 30, KeyEvent.ACTION_UP, code, 0, meta))
        if (ctrl) instrumentation.sendKeySync(KeyEvent(now, now + 40, KeyEvent.ACTION_UP, KeyEvent.KEYCODE_CTRL_LEFT, 0, 0))
        flush()
    }
    private fun ctrl(code: Int) = key(code, KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON)

    @Test fun toolLettersUndoAndZoomReachTheEditor() {
        model.submit {}.get(); model.create("Keys", 64, 64, "white"); model.submit {}.get()
        model.run("layer.new.layer"); model.submit {}.get()
        model.run("edit.fill", JSONObject().put("color", "#ff0000")); model.submit {}.get()
        assertNull(model.state.value.error)
        ImagesEditorLayout.wideMinWidthOverride = 100_000f
        rule.setContent { SenkoTheme { ImagesScreen(model, emptyList()) {} } }
        flush()
        rule.onNodeWithTag("images.editor.keys").assertExists()

        // V: Move. E on the phone: Brush erasing, then E again paints. B paints.
        key(KeyEvent.KEYCODE_V)
        assertEquals(ImagesTools.Inspector.MOVE, model.state.value.inspector)
        key(KeyEvent.KEYCODE_E)
        assertEquals(ImagesTools.Inspector.PAINT, model.state.value.inspector); assertTrue(model.erasing)
        key(KeyEvent.KEYCODE_E)
        assertEquals(ImagesTools.Inspector.PAINT, model.state.value.inspector); assertEquals(false, model.erasing)

        // Ctrl+Z undoes one step, Ctrl+Shift+Z redoes it.
        val history = steps()
        ctrl(KeyEvent.KEYCODE_Z)
        rule.waitUntil(10_000) { model.submit {}.get(); steps() == history - 1 }
        key(KeyEvent.KEYCODE_Z, KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON or KeyEvent.META_SHIFT_ON or KeyEvent.META_SHIFT_LEFT_ON)
        rule.waitUntil(10_000) { model.submit {}.get(); steps() == history }

        // Ctrl+= zooms in ×1.5 on the canvas's own zoom; Ctrl+0 fits again.
        val fit = model.canvasScale
        ctrl(KeyEvent.KEYCODE_EQUALS)
        assertEquals(fit * 1.5f, model.canvasScale, fit * 0.01f)
        ctrl(KeyEvent.KEYCODE_0)
        assertEquals(fit, model.canvasScale, fit * 0.01f)
        assertNull(model.state.value.error)
    }

    /** A layer rename has the keys: V types into it (no Move) and Ctrl+Z is the field's, never the image's Undo. */
    @Test fun aRenameFieldKeepsTheKeys() {
        model.submit {}.get(); model.create("Typing", 64, 64, "white"); model.submit {}.get()
        model.run("layer.new.layer"); model.submit {}.get()
        val layer = checkNotNull(model.state.value.document).getLong("activeLayer")
        ImagesEditorLayout.wideMinWidthOverride = 100_000f
        rule.setContent { SenkoTheme { ImagesScreen(model, emptyList()) {} } }
        flush()
        rule.onNodeWithTag("images.tool.layers").performScrollTo().performClick(); flush()
        rule.onNodeWithTag("images.layers.row.$layer").performScrollTo().performClick(); flush()
        rule.onNodeWithTag("images.layers.rename").performTextReplacement("Sky"); flush()
        val history = steps(); val identity = model.state.value.identity
        key(KeyEvent.KEYCODE_V)
        assertEquals(ImagesTools.Inspector.LAYERS, model.state.value.inspector)
        assertEquals("Skyv", model.layerRename.current?.text)
        ctrl(KeyEvent.KEYCODE_Z)
        assertEquals(identity, model.state.value.identity); assertEquals(history, steps())
    }
}
