package com.usesenko.app.office.editor

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.view.KeyEvent
import android.view.KeyboardShortcutGroup
import android.view.Menu
import android.view.Window
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import com.usesenko.app.BuildConfig
import com.usesenko.app.office.docs.ask.DocsAskPanel
import com.usesenko.app.ui.theme.SenkoTheme
import com.usesenko.app.ui.theme.senkoAppDarkTheme
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import java.io.File

/**
 * Hosts the editor in its own window. A Compose dialog keeps input focus on its
 * own root view, so an EditText inside it never gets the keyboard; an Activity
 * is an ordinary window. Rotation, dark mode, font size and keyboard changes
 * don't recreate it (manifest configChanges), so the undo history stays. The
 * current path is kept across re-creation, which follows a rename.
 */
class OfficeEditorActivity : ComponentActivity() {
    private var path: String? = null

    /**
     * Ask Senko's panel on the document (phase 5 Task 6) and the scope its host runs on: the main thread, outliving the
     * activity's own scope until the host has let go of the document once the screen has gone ([onDestroy]), so a queued
     * end of message (its squash and save) is never skipped.
     */
    private val askScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    @get:androidx.annotation.VisibleForTesting
    val askPanel = DocsAskPanel(askScope)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.callback = HeldShortcutCallback(this, window.callback)
        enableEdgeToEdge()
        val opened = savedInstanceState?.getString(EXTRA_PATH) ?: intent.getStringExtra(EXTRA_PATH)
        if (opened == null) {
            finish()
            return
        }
        path = opened
        // DEBUG only (plan ruling 19): the document's page becomes a 15840-twip landscape page before it opens.
        if (BuildConfig.DEBUG && savedInstanceState == null && intent.getBooleanExtra(EXTRA_TEST_LANDSCAPE_SECTION, false)) {
            com.usesenko.app.office.ui.OfficeDocumentsModel.seedLandscapeSection(File(opened))
        }
        askPanel.scriptedProvider = fakeAskProvider()
        // A chat-list row opened this document (EditorDocumentCatalog): the panel opens at half once it has loaded.
        val askOnOpen = savedInstanceState == null && intent.getBooleanExtra(EXTRA_ASK, false)
        setContent {
            // The editor follows the app's theme (Settings → Appearance); WordCraft draws the page dark.
            val dark = senkoAppDarkTheme()
            SenkoTheme(darkTheme = dark) {
                androidx.compose.runtime.CompositionLocalProvider(
                    LocalOfficeChromeDark provides dark,
                    LocalOfficeFormatPalette provides officeFormatPalette(),
                ) {
                    OfficeEditorScreen(File(opened), onFileChanged = { path = it.path }, askPanel = askPanel, askOnOpen = askOnOpen) {
                        finish()
                    }
                }
                // senko-docs asks for "Documents" while the editor is in front (SPEC B.11).
                com.usesenko.app.ui.chat.OffloadPermissionHost()
            }
        }
    }

    /**
     * DEBUG only: with the `docsAskFake` extra, the panel's chat answers from a script (UI tests, screenshots; no model
     * call): `YES` runs the built-in one ([DocsAskPanel.scriptedTurns]), anything else is a ScriptedEditorTurns.parse
     * script whose calls without a name are `senko_docs_edit`. iOS twin: `-docsAskFake`.
     */
    private fun fakeAskProvider(): com.usesenko.app.provider.LLMProvider? {
        if (!BuildConfig.DEBUG) return null
        val script = intent.getStringExtra(EXTRA_FAKE_ASK) ?: return null
        return DocsAskPanel.scriptedProvider(script)
    }

    /**
     * The editor went away: Ask's message stops and the host lets go of the document (then is abandoned) on its own scope,
     * which ends once it has.
     */
    override fun onDestroy() {
        val letting = askPanel.drop()
        if (letting == null) askScope.cancel() else letting.invokeOnCompletion { askScope.cancel() }
        super.onDestroy()
    }

    /** The model the editor screen shows (set while it shows one): the target of [onKeyShortcut]'s fallback. */
    internal var shortcutModel: OfficeEditorModel? = null

    /**
     * The shortcuts' fallback (SPEC "Wide layout, ribbon, shortcuts and pointer" 7): the page and the cell
     * editor handle their own; when the focus is elsewhere in the editor (a ribbon or top-bar button), the
     * key acts on the page or the focused cell here. A text field (find, Ask Senko's field) keeps its keys.
     */
    override fun onKeyShortcut(keyCode: Int, event: KeyEvent): Boolean {
        val model = shortcutModel
        if (model != null && currentFocus?.onCheckIsTextEditor() != true && OfficeKeys.handle(event, model, inCell = false)) return true
        return super.onKeyShortcut(keyCode, event)
    }

    /**
     * A held Undo or Redo with the focus elsewhere in the editor (a ribbon button) repeats, as in the page
     * (ruling 17): ViewRootImpl sends only a first press to [onKeyShortcut], so the repeats are taken here.
     * Other held Office keys act once. The page, a cell and text fields handle their own keys.
     */
    private fun heldShortcut(event: KeyEvent): Boolean {
        val model = shortcutModel ?: return false
        return event.action == KeyEvent.ACTION_DOWN && event.repeatCount > 0 && event.isCtrlPressed &&
            currentFocus?.onCheckIsTextEditor() != true && OfficeKeys.handle(event, model, inCell = false)
    }

    /**
     * The window's key events reach [heldShortcut] first, then the Activity as before. androidx's
     * ComponentActivity marks its dispatchKeyEvent override library-restricted, so the Activity can't
     * override it; wrapping the window's callback (the Activity) is the same step: the decor view hands
     * every key to the callback before any view sees it.
     */
    private class HeldShortcutCallback(
        private val activity: OfficeEditorActivity,
        private val base: Window.Callback,
    ) : Window.Callback by base {
        override fun dispatchKeyEvent(event: KeyEvent): Boolean = activity.heldShortcut(event) || base.dispatchKeyEvent(event)
    }

    /** The Meta+/ keyboard shortcuts helper lists the Office shortcuts, one group per kind. */
    override fun onProvideKeyboardShortcuts(data: MutableList<KeyboardShortcutGroup>, menu: Menu?, deviceId: Int) {
        super.onProvideKeyboardShortcuts(data, menu, deviceId)
        data.addAll(OfficeKeys.helperGroups(this))
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        path?.let { outState.putString(EXTRA_PATH, it) }
    }

    companion object {
        private const val EXTRA_PATH = "path"
        private const val EXTRA_ASK = "ask"
        /** DEBUG only: the panel's chat answers from a script ([fakeAskProvider]). */
        const val EXTRA_FAKE_ASK = "docsAskFake"
        /** DEBUG only: "on" or "off" overrides whether a hardware keyboard is attached (the emulator reports the host's). */
        const val EXTRA_HARDWARE_KEYBOARD = "officeHardwareKeyboard"
        /** DEBUG only: the opened document gets a landscape Letter page (15840 twips wide) first (plan ruling 19). */
        const val EXTRA_TEST_LANDSCAPE_SECTION = "officeTestLandscapeSection"

        /** With [ask] (a chat-list row of the document's chat, EditorDocumentCatalog) Ask Senko's panel opens at half once the document has. */
        fun intent(context: Context, file: File, ask: Boolean = false): Intent =
            Intent(context, OfficeEditorActivity::class.java).putExtra(EXTRA_PATH, file.path).apply {
                if (ask) putExtra(EXTRA_ASK, true)
            }
    }
}
