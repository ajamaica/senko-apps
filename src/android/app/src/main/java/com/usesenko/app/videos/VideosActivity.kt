package com.usesenko.app.videos

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.enableEdgeToEdge
import androidx.activity.compose.setContent
import androidx.activity.viewModels
import com.usesenko.app.images.ui.rememberImagesFolds
import com.usesenko.app.ui.theme.SenkoTheme

class VideosActivity : ComponentActivity() {
    private val videos by viewModels<VideosModel>()
    /** The hardware keyboard's helper (Meta+/): the editor's shortcuts (VideoKeys), while a project is open. The Production
     *  tab's editor is in a Dialog, whose window has no helper of its own: the keys work there, unlisted. */
    override fun onProvideKeyboardShortcuts(data: MutableList<android.view.KeyboardShortcutGroup>, menu: android.view.Menu?, deviceId: Int) {
        super.onProvideKeyboardShortcuts(data, menu, deviceId)
        if (videos.open) data.addAll(VideoKeys.helperGroups(this))
    }
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        fakeAsk()
        val project = intent.getStringExtra(EXTRA_PROJECT)?.let { runCatching { java.util.UUID.fromString(it) }.getOrNull() }
        if (project != null && savedInstanceState == null) videos.openID(project, ask = intent.getBooleanExtra(EXTRA_ASK, false))
        // The process was ended in the background: the new model has nothing open. The project comes back, without the panel.
        else if (project != null && !videos.open && !videos.openingID && videos.error == null) videos.openID(project)
        setContent {
            // The window's folds (androidx.window, the Photos editor's): a half-open one across the editor is its crease.
            val folds = rememberImagesFolds()
            // Settings › Appearance, as Slides and Sheets (not only the system's theme).
            SenkoTheme(darkTheme = com.usesenko.app.ui.theme.senkoAppDarkTheme()) { VideosScreen(onClose = { finish() }, model = videos, folds = folds.map { it.fold }, singleProject = project != null); com.usesenko.app.ui.chat.OffloadPermissionHost() }
        }
    }
    override fun onStop() {
        super.onStop()
        if (videos.recordingSince != null) videos.stopRecording()
    }

    /**
     * DEBUG only: with the `videosAskFake` extra (a script, ScriptedEditorTurns.parse; calls without a name are
     * `senko_videos`), the panel's chat answers from it (UI tests, screenshots; no model call), as Photos' `imagesAskFake`.
     * iOS twin: `-videosAskFake`.
     */
    private fun fakeAsk() {
        if (!com.usesenko.app.BuildConfig.DEBUG) return
        val script = intent.getStringExtra(EXTRA_FAKE_ASK) ?: return
        val turns = runCatching {
            com.usesenko.app.ui.editor.host.ScriptedEditorTurns.parse(script, delayMs = 60, defaultName = com.usesenko.app.videos.ask.VideosAsk.TOOL_NAME)
        }.getOrNull() ?: return
        videos.askProviderOverride = com.usesenko.app.ui.editor.host.ScriptedEditorChatProvider(turns, "Videos") // l10n-ok: the test model's name
    }

    companion object {
        private const val EXTRA_PROJECT = "project"
        private const val EXTRA_ASK = "ask"
        const val EXTRA_FAKE_ASK = "videosAskFake"

        /**
         * Videos on project [project] (its folder name). With [ask] (a chat-list row of the project's chat,
         * EditorDocumentCatalog) Ask Senko's panel opens at half once the project has.
         */
        fun intent(context: android.content.Context, project: java.util.UUID? = null, ask: Boolean = false): android.content.Intent =
            android.content.Intent(context, VideosActivity::class.java).apply {
                project?.let { putExtra(EXTRA_PROJECT, it.toString()) }
                if (ask) putExtra(EXTRA_ASK, true)
            }
    }
}
