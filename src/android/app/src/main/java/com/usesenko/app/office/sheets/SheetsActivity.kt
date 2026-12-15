package com.usesenko.app.office.sheets

import com.usesenko.app.ui.editor.panel.EditorChatSettings
import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ProcessLifecycleOwner
import androidx.lifecycle.lifecycleScope
import com.usesenko.app.office.sheets.ask.SheetsAsk
import com.usesenko.app.office.sheets.ask.SheetsAskPanel
import com.usesenko.app.ui.editor.host.ScriptedEditorChatProvider
import com.usesenko.app.ui.editor.host.ScriptedEditorTurns
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import com.usesenko.app.office.OfficeEnvironment
import com.usesenko.app.office.OfficeOpenDocuments
import com.usesenko.app.ui.settings.getThemeMode
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File

/**
 * Hosts the Sheets screen in its own window, as the Docs editor does (the formula bar's text field
 * gets the keyboard). Not exported: other apps reach it through [SheetsOpenActivity], which copies
 * their file into Documents first. Rotation, dark mode, font size and keyboard changes don't
 * recreate it (manifest configChanges), so the engine session and its undo history stay.
 */
class SheetsActivity : ComponentActivity() {
    private var model: SheetsModel? = null

    /**
     * Ask Senko's panel (phase 3 Task 10) and the scope its host runs on: the main thread, outliving the activity's own
     * scope just long enough for the host to let go of the sheet once the screen has gone ([release]).
     */
    private val askScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    @get:androidx.annotation.VisibleForTesting
    val askPanel = SheetsAskPanel(askScope)
    /** The screen's model, for the instrumented tests. */
    @get:androidx.annotation.VisibleForTesting
    val sheetsModel: SheetsModel? get() = model
    /** The app going to the background is Stop (plan ruling 4): the panel's message stops and lets go of the sheet. */
    private val backgroundObserver = LifecycleEventObserver { _, event -> if (event == Lifecycle.Event.ON_STOP) askPanel.backgrounded() }
    private var closing = false

    @OptIn(ExperimentalComposeUiApi::class)
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val path = savedInstanceState?.getString(EXTRA_PATH) ?: intent.getStringExtra(EXTRA_PATH)
        if (path == null) {
            finish()
            return
        }
        val file = File(path)
        val first = OfficeOpenDocuments.registerSheet(file)
        val app = applicationContext
        val model = SheetsModel(
            file, OfficeEnvironment.store(this), lifecycleScope, SheetsSaves.scope, openElsewhere = !first,
            // The screen is gone when the final save fails: say so over whatever shows now.
            onCloseFailed = { lost ->
                // style: exception (System alerts, menus and lists: a toast with no screen; the screen is gone when the final save fails, so the app's toast says so over whatever shows now)
                android.widget.Toast.makeText(app, app.getString(com.usesenko.app.R.string.sheets_close_save_failed, lost.nameWithoutExtension), android.widget.Toast.LENGTH_LONG).show()
            },
            // A note made while closing (Back with a formula in a CSV's bar) outlives the screen: the app's toast,
            // long (about iOS's 4 s). On screen, notes are the screen's own toast (SheetsScreen).
            // style: exception (System alerts, menus and lists: a toast with no screen; a note made while closing outlives the screen)
            onNote = { note -> android.widget.Toast.makeText(app, app.getString(note), android.widget.Toast.LENGTH_LONG).show() },
            clipboard = SystemClipboard(app),
            startSheet = if (savedInstanceState == null) intent.getStringExtra(EXTRA_SHEET) else null,
            // R5 wave 2: an .xls saved its first edit as a new .xlsx: this screen now holds that file.
            onFileMoved = { old, new ->
                OfficeOpenDocuments.unregisterSheet(old)
                OfficeOpenDocuments.registerSheet(new)
            },
        )
        this.model = model
        // senko-sheets edits a file open here through this screen (R4); never a read-only second window.
        if (first) OfficeOpenDocuments.registerSheetEditor(model)
        // Leaving the app saves now.
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onStop(owner: LifecycleOwner) = model.saveNow()
        })
        val themeMode = getThemeMode(this)
        askPanel.scriptedProvider = fakeAskProvider()
        ProcessLifecycleOwner.get().lifecycle.addObserver(backgroundObserver)
        // A chat-list row opened this spreadsheet (EditorDocumentCatalog): the panel opens at half once it has loaded.
        val askOnOpen = savedInstanceState == null && intent.getBooleanExtra(EXTRA_ASK, false)
        setContent {
            val screen: @Composable () -> Unit = {
                Box(Modifier.semantics { testTagsAsResourceId = true }) {
                    SheetsScreen(
                        model,
                        askPanel = askPanel,
                        askOnOpen = askOnOpen,
                        onOpen = { copy ->
                            startActivity(intent(this@SheetsActivity, copy))
                            finish()
                        },
                        onClose = { close() },
                        // "Open AI Settings": the editor closes first (Ask stops, every change saved), then Settings ›
                        // Providers opens, as iOS and the docs say.
                        onOpenSettings = { close { EditorChatSettings.open(this@SheetsActivity) } },
                    )
                }
            }
            // Senko's own theme (Settings > Appearance); "System" is SenkoTheme's default. Inside it the
            // screen and the grid read the resolved theme (ChatColors.isDark), never the system's.
            when (themeMode) {
                1 -> SenkoTheme(darkTheme = false, content = screen)
                2 -> SenkoTheme(darkTheme = true, content = screen)
                else -> SenkoTheme(content = screen)
            }
        }
    }

    /**
     * Done (and Back): a running Ask Senko message stops and lets go of the sheet first (bounded; its host is then
     * abandoned), so the close saves the workbook as Senko left it; then the screen finishes.
     */
    private fun close(then: (() -> Unit)? = null) {
        if (closing) return
        closing = true
        lifecycleScope.launch {
            try {
                askPanel.stopForClose()
            } finally {
                finish()
                then?.invoke()
            }
        }
    }

    /** Finishing (Back, Save a Copy): saves, closes the session and frees the file for the next screen at once,
     *  not when onDestroy comes, which can be seconds after the next screen opened the same file. */
    override fun onPause() {
        super.onPause()
        if (isFinishing) release()
    }

    override fun onDestroy() {
        release()
        ProcessLifecycleOwner.get().lifecycle.removeObserver(backgroundObserver)
        super.onDestroy()
    }

    private fun release() {
        // Ask goes with the screen: its message stops, and the host lets go of the sheet (then is abandoned) on its own
        // scope, which ends once it has.
        if (model != null) {
            val letting = askPanel.drop()
            if (letting == null) askScope.cancel() else letting.invokeOnCompletion { askScope.cancel() }
        }
        model?.let {
            OfficeOpenDocuments.unregisterSheetEditor(it)
            it.close()
            OfficeOpenDocuments.unregisterSheet(it.file)
        }
        model = null
    }

    /**
     * DEBUG only: with the `sheetsAskFake` extra (a script, ScriptedEditorTurns.parse with `senko_sheets` calls), the
     * panel's chat answers from it (UI tests, screenshots; no model call), as the old card's runner did.
     */
    private fun fakeAskProvider(): com.usesenko.app.provider.LLMProvider? {
        if (!com.usesenko.app.BuildConfig.DEBUG) return null
        val script = intent.getStringExtra(EXTRA_FAKE_ASK) ?: return null
        val runner = runCatching { ScriptedEditorTurns.parse(script, delayMs = 60, defaultName = SheetsAsk.TOOL_NAME) }.getOrNull() ?: return null
        return ScriptedEditorChatProvider(runner, "Sheets")
    }

    /** The Meta+/ keyboard shortcuts helper lists the grid's shortcuts, one group per kind (R3 Part 2). */
    override fun onProvideKeyboardShortcuts(data: MutableList<android.view.KeyboardShortcutGroup>, menu: android.view.Menu?, deviceId: Int) {
        super.onProvideKeyboardShortcuts(data, menu, deviceId)
        data.addAll(SheetKeys.helperGroups(this))
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        model?.let { outState.putString(EXTRA_PATH, it.file.path) }
    }

    /** The system clipboard: Copy puts one item with plain text and HTML; Paste reads both. */
    private class SystemClipboard(private val context: Context) : SheetClipboardAccess {
        private val manager get() = context.getSystemService(Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager

        override fun put(clip: SheetClipboard.Clip) {
            val label = context.getString(com.usesenko.app.R.string.sheets_clipboard_label)
            val data = if (clip.html != null) android.content.ClipData.newHtmlText(label, clip.text, clip.html)
            else android.content.ClipData.newPlainText(label, clip.text)
            runCatching { manager.setPrimaryClip(data) }
        }

        /** Text or HTML on the clipboard, from its description alone (no read, so no "pasted from" notice). */
        override fun hasText(): Boolean = runCatching {
            manager.hasPrimaryClip() && manager.primaryClipDescription?.let { d ->
                d.hasMimeType(android.content.ClipDescription.MIMETYPE_TEXT_PLAIN) || d.hasMimeType(android.content.ClipDescription.MIMETYPE_TEXT_HTML) ||
                    d.hasMimeType("text/*")
            } == true
        }.getOrDefault(false)

        override fun read(): SheetClipboard.Clip? {
            val item = runCatching { manager.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0) }.getOrNull() ?: return null
            val text = item.text?.toString() ?: runCatching { item.coerceToText(context)?.toString() }.getOrNull() ?: return null
            return SheetClipboard.Clip(text, item.htmlText?.takeIf { it.isNotEmpty() })
        }
    }

    companion object {
        private const val EXTRA_PATH = "path"
        private const val EXTRA_SHEET = "sheet"
        private const val EXTRA_ASK = "ask"
        const val EXTRA_FAKE_ASK = "sheetsAskFake"

        /**
         * [sheet]: the sheet to show first, by name (a chat card's Open). With [ask] (a chat-list row of the spreadsheet's
         * chat, EditorDocumentCatalog) Ask Senko's panel opens at half once the spreadsheet has.
         */
        fun intent(context: Context, file: File, sheet: String? = null, ask: Boolean = false): Intent =
            Intent(context, SheetsActivity::class.java).putExtra(EXTRA_PATH, file.path).apply {
                sheet?.let { putExtra(EXTRA_SHEET, it) }
                if (ask) putExtra(EXTRA_ASK, true)
            }
    }
}
