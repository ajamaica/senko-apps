package com.usesenko.app.images.ui

import android.app.Activity
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import com.usesenko.app.images.ImagesModel
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import androidx.window.layout.FoldingFeature
import androidx.window.layout.WindowInfoTracker
import com.usesenko.app.images.ImagesFold
import com.usesenko.app.images.ImagesLayout
import com.usesenko.app.ui.theme.SenkoTheme

/** A real Activity window keeps picker, keyboard and folding coordinates in one window. */
class ImagesActivity : ComponentActivity() {
    /** The hardware keyboard's helper (Meta+/): the editor's shortcuts (ImagesKeys), while an image is open. */
    override fun onProvideKeyboardShortcuts(data: MutableList<android.view.KeyboardShortcutGroup>, menu: android.view.Menu?, deviceId: Int) {
        super.onProvideKeyboardShortcuts(data, menu, deviceId)
        if (ImagesModel.get(application).state.value.project != null) data.addAll(ImagesKeys.helperGroups(this))
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val model = ImagesModel.get(application)
        fakeAsk(model)
        val project = intent.getStringExtra(EXTRA_PROJECT)?.let { runCatching { java.util.UUID.fromString(it) }.getOrNull() }
        if (project != null && savedInstanceState == null) model.openID(project, ask = intent.getBooleanExtra(EXTRA_ASK, false))
        setContent {
            val folds = rememberImagesFolds()
            // The hinges the panes avoid: separating or occluding folds (as before). A half-open one lying across the
            // window is also the tabletop crease, which the editor lays out around instead (ImagesEditorLayout.crease).
            val hinges = remember(folds) { folds.filter { it.separating }.map { it.fold.bounds } }
            // Settings › Appearance, as Slides and Sheets (not only the system's theme).
            SenkoTheme(darkTheme = com.usesenko.app.ui.theme.senkoAppDarkTheme()) {
                ImagesScreen(model, hinges, folds.map { it.fold }) { finish() }
                com.usesenko.app.ui.chat.OffloadPermissionHost()
            }
        }
    }

    /**
     * DEBUG only: with the `imagesAskFake` extra (a script, ScriptedEditorTurns.parse; calls without a name are
     * `senko_images`), the panel's chat answers from it and senko_picture paints the ember test picture (UI tests,
     * screenshots; no model call), as Sheets' `sheetsAskFake`. iOS twin: `-imagesAskFake`.
     */
    private fun fakeAsk(model: ImagesModel) {
        if (!com.usesenko.app.BuildConfig.DEBUG) return
        val script = intent.getStringExtra(EXTRA_FAKE_ASK) ?: return
        val runner = runCatching {
            com.usesenko.app.ui.editor.host.ScriptedEditorTurns.parse(script, delayMs = 60, defaultName = com.usesenko.app.images.ask.ImagesAsk.TOOL_NAME)
        }.getOrNull() ?: return
        model.askProviderOverride = com.usesenko.app.ui.editor.host.ScriptedEditorChatProvider(runner, "Photos")
        model.askPicturesOverride = com.usesenko.app.images.ask.DebugImagesPictureGenerator
    }

    companion object {
        private const val EXTRA_PROJECT = "project"
        private const val EXTRA_ASK = "ask"
        const val EXTRA_FAKE_ASK = "imagesAskFake"

        /**
         * Photos on image [project] (its project id), or on the image already open in the shared model. With [ask] (a
         * chat-list row of the image's chat, EditorDocumentCatalog) Ask Senko's panel opens at half once the image has.
         */
        fun intent(context: android.content.Context, project: java.util.UUID? = null, ask: Boolean = false): android.content.Intent =
            android.content.Intent(context, ImagesActivity::class.java).apply {
                project?.let { putExtra(EXTRA_PROJECT, it.toString()) }
                if (ask) putExtra(EXTRA_ASK, true)
            }
    }
}

/** A fold of the window and whether it separates the window (FoldingFeature.isSeparating or a full occlusion). */
data class ImagesWindowFold(val fold: ImagesFold, val separating: Boolean)

/**
 * The folds of the Activity window, from androidx.window's WindowLayoutInfo: state only changes when the window's layout
 * info does (a fold or posture change), not per recomposition. Empty outside an Activity or on a device without folds.
 */
@Composable
fun rememberImagesFolds(): List<ImagesWindowFold> {
    val context = LocalContext.current
    val activity = remember(context) { generateSequence(context) { (it as? android.content.ContextWrapper)?.baseContext }.firstOrNull { it is Activity } as? Activity }
    var folds by remember { mutableStateOf(emptyList<ImagesWindowFold>()) }
    LaunchedEffect(activity) {
        val window = activity ?: return@LaunchedEffect
        WindowInfoTracker.getOrCreate(window).windowLayoutInfo(window).collect { info ->
            val next = info.displayFeatures.filterIsInstance<FoldingFeature>().map {
                ImagesWindowFold(ImagesFold(ImagesLayout.Rect(it.bounds.left, it.bounds.top, it.bounds.right, it.bounds.bottom),
                    halfOpened = it.state == FoldingFeature.State.HALF_OPENED, horizontal = it.orientation == FoldingFeature.Orientation.HORIZONTAL),
                    separating = it.isSeparating || it.occlusionType == FoldingFeature.OcclusionType.FULL)
            }
            if (next != folds) folds = next
        }
    }
    return folds
}
