package com.usesenko.app.code.ui

import android.content.Context
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Code
import androidx.compose.material.icons.outlined.Dns
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.KeyboardCommandKey
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.RemoveCircleOutline
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.vectorResource
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeCommandID
import com.usesenko.app.code.core.CodeFailure
import com.usesenko.app.code.core.CodeFileKind
import com.usesenko.app.code.core.CodeLayoutMode
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.core.CodeProjectLocation
import com.usesenko.app.code.core.codeFail
import com.usesenko.app.code.senko.CodeApprovalRequest
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.ui.components.SenkoEditorApp
import com.usesenko.app.ui.components.SenkoToolStripItem
import com.usesenko.app.ui.editor.panel.askSenkoWorking
import com.usesenko.app.ui.shell.ShellCommands
import com.usesenko.app.ui.shell.ShellDocument
import com.usesenko.app.ui.shell.ShellIds
import com.usesenko.app.ui.shell.ShellInfoLine
import com.usesenko.app.ui.shell.ShellMenu
import com.usesenko.app.ui.shell.ShellMenuRow
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

// Code in the Studio app shell (docs/design/senko-style.md, "Studio app shell"): what the workspace puts in the shell's bar,
// Project menu, tool strip and mode column, and what each slot shows. The stage, its bar and the phone's context bar are in
// CodePhoneTabs.kt; the panes beside and under a wide window's stage in CodeWidePanes.kt. iOS twin: Code/UI/CodeShell.swift.

internal val codeShellIds = ShellIds(close = "code.workspace.close", title = "code.workspace.title", undo = "code.workspace.undo",
    redo = "code.workspace.redo", ask = "code.workspace.ask", action = "code.workspace.action", menu = "code.workspace.menu",
    keyboard = "code.keys")

/**
 * What the stage shows: Senko's panel over everything, project search and its replace preview in Files' place, or the mode.
 * On wide Files and search are in the pane beside it, and Senko in a column of its own where that fits.
 */
enum class CodeStage { SENKO, REPLACE_PREVIEW, SEARCH, FILES, CODE, GIT, RUN }

/** How the Project menu parts with the project: its files go too, or only its place in the recents. */
internal enum class CodeRemoval { DELETE, FORGET }

// MARK: What shows

val CodeCommands.stage: CodeStage
    get() {
        val wide = model.layout == CodeLayoutMode.WIDE
        return when {
            model.senkoOpen && model.senkoCoversStage -> CodeStage.SENKO
            search.plan != null -> CodeStage.REPLACE_PREVIEW
            search.shown && !wide -> CodeStage.SEARCH
            else -> when (model.phoneTab) {
                CodePhoneTab.FILES -> if (wide) CodeStage.CODE else CodeStage.FILES
                CodePhoneTab.GIT -> CodeStage.GIT
                CodePhoneTab.RUN -> CodeStage.RUN
                CodePhoneTab.CODE, CodePhoneTab.SENKO -> CodeStage.CODE
            }
        }
    }

/** The editor is in front of the person, so its commands have something to act on. */
val CodeCommands.editorShows: Boolean get() = stage == CodeStage.CODE

/** The pane beside a wide window's stage: project search while it is open, else Files; null: hidden. */
internal val CodeCommands.pane: CodeStage?
    get() = when {
        model.layout != CodeLayoutMode.WIDE -> null
        search.shown -> CodeStage.SEARCH
        model.panes.filesHidden -> null
        else -> CodeStage.FILES
    }

/** The status line is on screen: with the editor and a file of the project, and not over a phone's keyboard. */
internal fun CodeCommands.showsStatusLine(keyboardUp: Boolean): Boolean =
    editorShows && model.active != null && !model.peekShown && !(model.layout == CodeLayoutMode.PHONE && keyboardUp)

/** Git or Run asks something, and is in front of the person. */
internal val CodeCommands.modeAsks: Boolean
    get() = when (stage) {
        CodeStage.GIT -> model.git?.isAsking == true
        CodeStage.RUN -> model.run?.editing != null
        else -> false
    }

/** The request Senko waits on while its panel is away. */
@Composable
internal fun waitingRequest(model: CodeWorkspaceModel): CodeApprovalRequest? {
    val request = model.senko?.agentTools?.broker?.current?.collectAsState()?.value
    return request.takeIf { !model.senkoOpen }
}

// MARK: Senko and search

/** Ask Senko: opens the panel, or puts it away over the mode it was opened on. On wide it shows and hides the column. */
internal fun CodeCommands.toggleSenko() { model.senkoOpen = !model.senkoOpen }

/**
 * Senko's column stops fitting, so its panel is about to cover the stage. What is being typed in there ([typing]) stays in
 * front: the panel closes instead, and its chat goes on as after Minimize. A sheet of Git's or Run's would go with its mode.
 */
internal fun CodeCommands.keepTypingInFront(typing: Boolean) { if (typing || modeAsks) model.senkoOpen = false }

/** The approval banner: Senko's panel, at the request that waits. */
internal fun CodeCommands.showApproval() {
    model.senkoOpen = true
    model.senko?.reviewApproval()
}

/** The mode column's Files: shows and hides the pane, and takes search's place in it. */
private fun CodeCommands.toggleFiles() {
    val searching = search.shown
    search.hide()
    model.panes = model.panes.copy(filesHidden = if (searching) false else !model.panes.filesHidden)
}

/** The status line's path: the file in Files. */
internal fun CodeCommands.showInFiles(path: String) {
    model.tree.reveal(path)
    if (model.layout != CodeLayoutMode.WIDE) return model.choose(CodePhoneTab.FILES)
    search.hide()
    model.panes = model.panes.copy(filesHidden = false)
}

// MARK: The bar

/** Undo and Redo are the editor's: off in the other modes and under Senko's panel. */
@Composable
internal fun codeCommands(commands: CodeCommands, close: () -> Unit): ShellCommands {
    val model = commands.model
    return ShellCommands(close = close, undo = { commands.run(CodeCommandID.UNDO) }, redo = { commands.run(CodeCommandID.REDO) },
        canUndo = commands.canRun(CodeCommandID.UNDO), canRedo = commands.canRun(CodeCommandID.REDO), ask = commands::toggleSenko,
        askWorking = askSenkoWorking(!model.senkoOpen, model.senko?.chat), askOpen = model.senkoOpen, askToggles = true)
}

/** The project's name, its Git branch and whether the open files' edits are on disk. [fallback]: the name until it is open. */
@Composable
internal fun codeDocument(model: CodeWorkspaceModel, fallback: String): ShellDocument {
    val files = model.tabs.filter { it.kind == CodeFileKind.TEXT }
    val failed = !model.loading && files.any { it.notice == CodeNotice.DiskChanged || it.notice == CodeNotice.DeletedOnDisk ||
        it.notice == CodeNotice.SaveFailed || it.notice == CodeNotice.LinkInPath }
    val state = when {
        model.loading -> R.string.filepreview_loading
        failed -> R.string.code_editor_not_saved
        files.any { it.dirty } -> R.string.code_editor_edited
        else -> R.string.code_editor_saved
    }
    return ShellDocument(SenkoEditorApp.Code, model.title.ifEmpty { fallback }, stringResource(state), stateIsError = failed,
        detail = model.gitBranch?.let(CodeVisibleText::plain))
}

// MARK: The modes

/**
 * The four modes. None is selected under Senko's panel, and choosing one closes it; off while a replace writes files, whose
 * report must show.
 */
@Composable
internal fun codeModes(commands: CodeCommands): List<SenkoToolStripItem> {
    val stage = commands.stage
    val free = !commands.search.applying
    @Composable fun mode(mode: CodePhoneTab, label: Int, icon: ImageVector, vararg shown: CodeStage) =
        SenkoToolStripItem("code.tab.${mode.name.lowercase()}", stringResource(label), icon, selected = stage in shown, enabled = free) {
            commands.model.choose(mode)
        }
    return listOf(
        mode(CodePhoneTab.FILES, R.string.code_tab_files, Icons.Outlined.Folder, CodeStage.FILES, CodeStage.SEARCH, CodeStage.REPLACE_PREVIEW),
        mode(CodePhoneTab.CODE, R.string.code_title, Icons.Outlined.Code, CodeStage.CODE),
        mode(CodePhoneTab.GIT, R.string.code_tab_git, ImageVector.vectorResource(R.drawable.ic_code_branch), CodeStage.GIT),
        mode(CodePhoneTab.RUN, R.string.code_tab_run, Icons.Outlined.PlayArrow, CodeStage.RUN),
    )
}

/** The mode column on wide: Files, which shows and hides the pane beside the stage, then what the stage can show. */
@Composable
internal fun codeColumnModes(commands: CodeCommands): List<SenkoToolStripItem> {
    val shown = commands.pane == CodeStage.FILES
    val files = SenkoToolStripItem("code.tab.files", stringResource(R.string.code_tab_files), Icons.Outlined.Folder, selected = shown,
        enabled = !commands.search.applying, hint = stringResource(if (shown) R.string.code_files_hide else R.string.code_files_show)) {
        commands.toggleFiles()
    }
    return listOf(files) + codeModes(commands).drop(1)
}

// MARK: The Project menu

/** The Project menu. [delete] and [forget] leave the project, which the screen does. */
internal fun CodeCommands.shellMenu(context: Context, keyboardUp: Boolean, delete: () -> Unit, forget: () -> Unit): ShellMenu {
    val rows = buildList {
        add(ShellMenuRow("code.workspace.more.palette", context.getString(R.string.code_cmd_command_palette), Icons.Outlined.KeyboardCommandKey,
            enabled = canRun(CodeCommandID.COMMAND_PALETTE)) { run(CodeCommandID.COMMAND_PALETTE) })
        // The status line has both while it shows.
        if (!showsStatusLine(keyboardUp)) {
            add(ShellMenuRow("code.workspace.menu.problems", context.getString(R.string.code_problems), Icons.Outlined.WarningAmber,
                enabled = canRun(CodeCommandID.PROBLEMS)) { run(CodeCommandID.PROBLEMS) })
            add(ShellMenuRow("code.workspace.menu.languageServer", context.getString(R.string.code_server_title), Icons.Outlined.Dns,
                enabled = canRun(CodeCommandID.LANGUAGE_SERVER)) { run(CodeCommandID.LANGUAGE_SERVER) })
        }
        if (model.location is CodeProjectLocation.Folder) add(ShellMenuRow("code.workspace.menu.forget",
            context.getString(R.string.code_remove_from_recents), Icons.Outlined.RemoveCircleOutline, action = forget))
    }
    val labels = Triple(context.getString(R.string.code_info_folder), context.getString(R.string.code_action_branch), context.getString(R.string.code_option_files))
    return ShellMenu(
        rename = if (model.session == null) null else ({ name -> model.scope.launch { model.rename(name) } }),
        renamesRefused = model.renamesRefused,
        info = { model.infoLines(labels.first, labels.second, labels.third) },
        projectRows = rows,
        delete = delete.takeIf { model.location is CodeProjectLocation.Library },
    )
}

/** The Project menu's Info: the folder with the one it is in, the branch, and how many files Go to file finds. */
private suspend fun CodeWorkspaceModel.infoLines(folder: String, branch: String, files: String): List<ShellInfoLine> {
    val session = session
    val count = if (session == null) null else withContext(Dispatchers.IO) { runCatching { session.findFiles("", MOST_COUNTED).size }.getOrNull() }
    val root = root
    // A library project's folder has the project's name, one that waits for the project to close included.
    val name = if (location is CodeProjectLocation.Library) title else root?.name ?: title
    return listOfNotNull(
        ShellInfoLine(folder, listOfNotNull(root?.parentFile?.name, name).joinToString("/")),
        gitBranch?.let { ShellInfoLine(branch, CodeVisibleText.plain(it)) },
        // l10n-ok: a count, with a plus sign where the engine lists no more.
        count?.let { ShellInfoLine(files, if (it < MOST_COUNTED) "$it" else "$MOST_COUNTED+") },
    )
}

/** The most files one engine answer lists. */
private const val MOST_COUNTED = 200

/** The Project menu's name field. A name that can't be used keeps the old one, and the dialog says why. */
internal suspend fun CodeWorkspaceModel.rename(name: String) {
    runCatching { coordinator.renameOpenProject(project, name) }.onSuccess {
        title = name
        renamed = true
    }.onFailure {
        renamesRefused += 1
        error = it
    }
}

// MARK: Leaving

/** A replace was still writing the project's files when it was asked to close. */
internal class CodeStillWorkingException : Exception("still working")

/** Waits for a replace that is writing the project's files. False, with a dialog that says so, when it outlasts [limit]. */
internal suspend fun CodeCommands.replaceSettled(limit: Long = 5_000): Boolean {
    val settled = withTimeoutOrNull(limit) { while (search.applying) delay(50) } != null
    if (!settled) model.error = CodeStillWorkingException()
    return settled
}

/**
 * What waits until the workspace has closed: the project is deleted or forgotten, as the Project menu asked, or its folder
 * has taken the name it was given. Throws when it couldn't.
 */
internal suspend fun CodeWorkspaceModel.finishLeaving() {
    when (removal.also { removal = null }) {
        CodeRemoval.DELETE -> coordinator.deleteProject(project)
        CodeRemoval.FORGET -> coordinator.forget(project)
        null -> {
            // Only a name given here: a folder renamed elsewhere has another title than this workspace too.
            val now = if (renamed) coordinator.recent(project)?.title else null
            if (now == null || now == title) return
            codeFail(if (title in coordinator.libraryNames()) CodeFailure.NameTaken else CodeFailure.Storage("rename failed"))
        }
    }
}
