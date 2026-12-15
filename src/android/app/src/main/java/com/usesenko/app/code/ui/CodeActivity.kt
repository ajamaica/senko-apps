package com.usesenko.app.code.ui

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.view.KeyboardShortcutGroup
import android.view.Menu
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.viewModels
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.lifecycle.lifecycleScope
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoDialog
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.Icons
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodeFeature
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.core.CodeShortcutTable
import com.usesenko.app.ui.theme.SenkoTheme
import kotlinx.coroutines.launch

/**
 * An open Code project: [CodeWorkspaceScreen] over the workspace model that [CodeWorkspaceHold] (a ViewModel) keeps, with
 * the window's folds (phone tabs or wide panes; a fold or an unfold recreates nothing the model holds).
 * The hold on the project is the model's: taken once across configuration changes, none carried over a process death
 * (a new process opens again and restores the tabs from app data), released after the buffers close when the workspace
 * finishes. An open that fails says why in words, then closes on OK.
 *
 * A chat-list row of a project's chat starts it with [TAB_SENKO] (CodeEditorDocuments): the project opens on Senko. The
 * manifest makes it `singleTop`, so a row tapped while a project is open comes to [onNewIntent]: the same project comes
 * forward on Senko; another one closes this workspace and opens that project. Test tags are resource ids (UI tests and
 * screenshots find `code.senko.panel` and the rest).
 */
class CodeActivity : ComponentActivity() {
    private val hold: CodeWorkspaceHold by viewModels()
    private var title by mutableStateOf("")

    /** The open workspace (tests read it). */
    var workspace: CodeWorkspaceModel? = null
        private set

    @OptIn(ExperimentalComposeUiApi::class)
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val id = intent.getStringExtra(EXTRA_PROJECT)?.let(::CodeProjectId)
        if (!CodeFeature.isEnabled || id == null) { finish(); return }
        title = savedInstanceState?.getString(STATE_TITLE).orEmpty()
        enableEdgeToEdge()
        // Debug builds only: the chat answers from a script (`codeAskFake`).
        hold.fakeAsk = intent.getStringExtra(EXTRA_FAKE_ASK)
        // Debug builds only: UI tests' file:// remotes (`codeTestRemotes`), before the first git call.
        if (com.usesenko.app.BuildConfig.DEBUG && intent.getBooleanExtra(EXTRA_TEST_REMOTES, false)) CodeCoordinator.askTestRemotes(this)
        val workspace = hold.workspace(id).also { workspace = it }
        // A row asked for Senko: the first launch shows it over the saved tab (a recreation keeps where the person was).
        if (savedInstanceState == null && intent.getStringExtra(EXTRA_TAB) == TAB_SENKO) workspace.startTab = CodePhoneTab.SENKO
        hold.owner.start(id)
        val coordinator = CodeCoordinator.shared(this)
        if (title.isEmpty()) lifecycleScope.launch {
            title = runCatching { coordinator.recents().firstOrNull { it.id == id }?.title }.getOrNull().orEmpty()
        }
        CodeGateFixture.runIfAsked(this, intent, workspace)
        setContent {
            SenkoTheme(darkTheme = com.usesenko.app.ui.theme.senkoAppDarkTheme()) {
                val state by hold.owner.state.collectAsState()
                // The window's folds: wide panes keep off a book fold, a tabletop fold keeps the phone tabs.
                val folds = com.usesenko.app.images.ui.rememberImagesFolds()
                Box(Modifier.fillMaxSize().semantics { testTagsAsResourceId = true }) {
                    CodeWorkspaceScreen(workspace, title, onClosed = { finish() }, folds = folds)
                }
                (state as? CodeHoldState.Failed)?.let { failed ->
                    SenkoDialog(stringResource(R.string.code_title), stringResource(codeErrorString(failed.error)), listOf(
                        SenkoDialogAction(stringResource(R.string.code_close_project), Icons.Outlined.Close) { finish() },
                        SenkoDialogAction(stringResource(R.string.code_ok), Icons.Outlined.Check, SenkoActionKind.Primary) { finish() },
                    ), onDismiss = { finish() })
                }
            }
        }
    }

    /**
     * A chat-list row while this project is open: it comes forward on Senko. A row of another project: this workspace
     * closes first, as a close nobody answered (autosave flushed, a recovery copy of each tab still unsaved, those
     * buffers kept for the next open; an unsaved-changes question that was up is left unanswered, so nothing is
     * discarded), and only then that project opens.
     */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val open = workspace ?: return
        when (route(open.project, intent.getStringExtra(EXTRA_PROJECT), intent.getStringExtra(EXTRA_TAB))) {
            CodeIntentRoute.SHOW_SENKO -> if (open.loading) open.startTab = CodePhoneTab.SENKO else open.phoneTab = CodePhoneTab.SENKO
            CodeIntentRoute.SWITCH -> {
                // Guarded synchronously: a second row tapped while the close runs only changes which project opens.
                val next = Intent(intent).setClass(this, CodeActivity::class.java).setFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                val app = applicationContext
                hold.projectSwitch.request(next) { target ->
                    finish()
                    app.startActivity(target)
                }
            }
            CodeIntentRoute.NOTHING -> Unit
        }
    }

    /** Meta+/ (the system's keyboard shortcuts helper) lists Code's shortcuts with their titles. */
    override fun onProvideKeyboardShortcuts(data: MutableList<KeyboardShortcutGroup>, menu: Menu?, deviceId: Int) {
        super.onProvideKeyboardShortcuts(data, menu, deviceId)
        data += CodeKeys.helperGroups(this, CodeShortcutTable.shared(this))
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putString(STATE_TITLE, title)
    }

    companion object {
        internal const val EXTRA_PROJECT = "project"
        /** The phone tab to open on ([TAB_SENKO]). */
        internal const val EXTRA_TAB = "tab"
        const val TAB_SENKO = "senko"
        /** Debug builds only: the Senko chat answers from a script (`YES`, or a ScriptedEditorTurns.parse script). */
        const val EXTRA_FAKE_ASK = "codeAskFake"
        /** Debug builds only: SE_CONFIGURE gets the test remotes' folder (`CodeCoordinator.askTestRemotes`). */
        const val EXTRA_TEST_REMOTES = "codeTestRemotes"
        private const val STATE_TITLE = "title"

        fun intent(context: Context, project: CodeProjectId, tab: String? = null): Intent =
            Intent(context, CodeActivity::class.java).putExtra(EXTRA_PROJECT, project.raw).apply {
                if (tab != null) putExtra(EXTRA_TAB, tab)
            }

        /** What an intent that reaches the open activity of project [open] does ([onNewIntent]). */
        fun route(open: CodeProjectId, project: String?, tab: String?): CodeIntentRoute {
            project ?: return CodeIntentRoute.NOTHING
            if (!project.equals(open.raw, ignoreCase = true)) return CodeIntentRoute.SWITCH
            return if (tab == TAB_SENKO) CodeIntentRoute.SHOW_SENKO else CodeIntentRoute.NOTHING
        }
    }
}

/** What an intent for the open CodeActivity does. */
enum class CodeIntentRoute {
    /** The open project, on the Senko tab. */
    SHOW_SENKO,
    /** Another project: this workspace closes and that one opens. */
    SWITCH,
    NOTHING,
}
