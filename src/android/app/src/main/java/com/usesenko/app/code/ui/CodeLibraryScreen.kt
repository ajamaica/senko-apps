package com.usesenko.app.code.ui

import com.usesenko.app.ui.theme.senkoItemMotion
import com.usesenko.app.ui.components.SenkoNavigationBar
import android.net.Uri
import android.provider.DocumentsContract
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Code
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.CreateNewFolder
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.RemoveCircleOutline
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeCloneAuth
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodeOpenFolder
import com.usesenko.app.code.core.CodeProjectLocation
import com.usesenko.app.code.core.CodeRecent
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoBadge
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoEmptyState
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuDivider
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.SenkoTone
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import kotlinx.coroutines.launch
import java.io.File
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTone

/** A picked folder with no POSIX path: it can't be opened in place, only copied into Code. */
private data class CopyOffer(val tree: Uri, val name: String)

/**
 * Production › Code: the recent projects, built like the Images library. A row opens the project in
 * [CodeActivity]; its ⋯ or a hold renames (library projects), removes it from recents, or deletes it (library projects;
 * asks first, through the engine's trash). + makes a new project, clones one or opens a folder; a folder with no path
 * shows "This folder can't be opened in place" with Copy into Code. iOS twin: Code/UI/CodeLibraryView.swift.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun CodeLibraryScreen(switcher: @Composable () -> Unit, onClose: () -> Unit) {
    val context = LocalContext.current
    val coordinator = remember { CodeCoordinator.shared(context) }
    val grants = remember { CodeTreeGrants(context) }
    val defaultName = stringResource(R.string.code_default_project_name)
    val scope = rememberCoroutineScope()
    var recents by remember { mutableStateOf<List<CodeRecent>?>(null) }
    var copyOffer by remember { mutableStateOf<CopyOffer?>(null) }
    var creating by remember { mutableStateOf(false) }
    var cloning by remember { mutableStateOf<Set<String>?>(null) }
    var renaming by remember { mutableStateOf<CodeRecent?>(null) }
    var deleting by remember { mutableStateOf<CodeRecent?>(null) }
    var forgetting by remember { mutableStateOf<CodeRecent?>(null) }
    // A workspace is starting: a second tap before this screen comes back starts nothing (CodeActivity refuses a second
    // workspace of one project anyway).
    var launching by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<Int?>(null) }
    var busy by remember { mutableStateOf(false) }

    fun refresh() {
        scope.launch {
            runCatching { coordinator.recents() }
                .onSuccess { recents = it }
                .onFailure { if (recents == null) recents = emptyList(); error = codeErrorString(it) }
        }
    }

    fun run(action: suspend () -> Unit) {
        if (busy) return
        busy = true
        scope.launch {
            runCatching { action() }.onFailure { error = codeErrorString(it) }
            busy = false
        }
    }

    fun show(recent: CodeRecent) {
        if (launching) return
        launching = true
        context.startActivity(CodeActivity.intent(context, recent.id))
    }

    /** Remove from recents: asks first when unsaved edits kept from last time would go with it. */
    fun forget(recent: CodeRecent) {
        run {
            if (coordinator.hasUnsavedWork(recent.id)) forgetting = recent
            else { coordinator.forget(recent.id); grants.releaseFor(recent.id); refresh() }
        }
    }

    // The workspace is its own activity: the list refreshes when this screen comes back.
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle) {
        val observer = LifecycleEventObserver { _, event -> if (event == Lifecycle.Event.ON_RESUME) { launching = false; refresh() } }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer) }
    }

    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { tree ->
        if (tree == null) return@rememberLauncherForActivityResult
        // Read and write, persisted as Settings' mounted folders do; given back when the project leaves the recents.
        grants.take(tree)
        val previous = copyOffer?.tree
        run {
            val result = runCatching { coordinator.openFolder(tree) }
            val outcome = when (result.getOrNull()) {
                is CodeOpenFolder.Opened -> CodeTreeGrants.PickOutcome.OPENED
                CodeOpenFolder.CopyNeeded -> CodeTreeGrants.PickOutcome.COPY_NEEDED
                null -> CodeTreeGrants.PickOutcome.FAILED
            }
            (result.getOrNull() as? CodeOpenFolder.Opened)?.let { grants.record(it.recent.id, tree) }
            // The grants this pick leaves unused (each still kept while a project or mounted folder uses it).
            CodeTreeGrants.afterPick(tree.toString(), previous?.toString(), outcome).forEach { grants.release(Uri.parse(it)) }
            when (val opened = result.getOrThrow()) {
                is CodeOpenFolder.Opened -> { copyOffer = null; refresh(); show(opened.recent) }
                CodeOpenFolder.CopyNeeded -> copyOffer = CopyOffer(tree, treeName(tree).ifEmpty { defaultName })
            }
        }
    }
    val startClone = { scope.launch { cloning = runCatching { coordinator.libraryNames() }.getOrDefault(emptySet()) }; Unit }
    val openFolder = { picker.launch(null) }

    Column(Modifier.fillMaxSize().statusBarsPadding()) {
        CompositionLocalProvider(LocalContentColor provides MaterialTheme.colorScheme.onBackground) {
            // The mockups' bar: ✕, the title beside it, one + menu.
            SenkoNavigationBar(
                title = { Text(stringResource(R.string.code_title)) },
                insetTop = false,
                navigationIcon = { SenkoCloseButton(onClose, Modifier.testTag("production.close")) },
            ) {
                var addMenu by remember { mutableStateOf(false) }
                Box {
                    SenkoCircleButton(Icons.Outlined.Add, stringResource(R.string.code_new_or_open), { addMenu = true },
                        Modifier.testTag("code.library.add"), enabled = !busy)
                    SenkoMenu(addMenu, { addMenu = false }, modifier = Modifier.testTag("code.library.addMenu"), alignEnd = true) {
                        SenkoMenuItem(
                            stringResource(R.string.code_new_project),
                            onClick = { addMenu = false; creating = true },
                            modifier = Modifier.testTag("code.library.new"),
                            icon = Icons.Outlined.CreateNewFolder,
                        )
                        SenkoMenuItem(
                            stringResource(R.string.code_clone_from_url),
                            onClick = { addMenu = false; startClone() },
                            modifier = Modifier.testTag("code.library.clone"),
                            icon = Icons.Outlined.Download,
                        )
                        SenkoMenuItem(
                            stringResource(R.string.code_open_folder),
                            onClick = { addMenu = false; openFolder() },
                            modifier = Modifier.testTag("code.library.open"),
                            icon = Icons.Outlined.FolderOpen,
                        )
                    }
                }
            }
            switcher()
            val list = recents
            when {
                list == null -> Column(Modifier.fillMaxSize().testTag("code.library.loading"), horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12, Alignment.CenterVertically)) {
                    SenkoSpinner()
                    Text(stringResource(R.string.code_loading), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                list.isEmpty() && copyOffer == null -> SenkoEmptyState(stringResource(R.string.code_empty_title), stringResource(R.string.code_empty_message),
                    Icons.Outlined.Code, Modifier.weight(1f).testTag("code.empty")) {
                    // One action per row, as the Images library stacks New image over Import: the create action first,
                    // then the two secondary ones, never wrapping two-and-one at a width in between.
                    SenkoActionButton(stringResource(R.string.code_new_project), Icons.Outlined.Add, { creating = true }, enabled = !busy,
                        modifier = Modifier.testTag("code.empty.new"))
                    CodeOutlinedAction(stringResource(R.string.code_clone_from_url), Icons.Outlined.Download, startClone, "code.empty.clone", enabled = !busy)
                    CodeOutlinedAction(stringResource(R.string.code_open_folder), Icons.Outlined.FolderOpen, openFolder, "code.empty.open", enabled = !busy)
                }
                else -> LazyColumn(Modifier.fillMaxWidth().widthIn(max = 720.dp).align(Alignment.CenterHorizontally).testTag("code.library.list"),
                    contentPadding = PaddingValues(vertical = 8.dp)) {
                    item(key = "recent") {
                        Text(stringResource(R.string.code_recent).uppercase(), Modifier.senkoItemMotion(this).padding(start = 18.dp, top = 16.dp, bottom = 6.dp),
                            style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    items(list, key = { it.id.raw }) { recent ->
                        Box(Modifier.senkoItemMotion(this)) {
                            ProjectRow(recent, enabled = !busy, onOpen = { show(recent) },
                                onRename = { renaming = recent }, onForget = { forget(recent) },
                                onDelete = { deleting = recent })
                        }
                    }
                    copyOffer?.let { offer ->
                        item(key = "copy") {
                            Box(Modifier.senkoItemMotion(this)) {
                                CopyRow(offer, enabled = !busy, onCopy = {
                                    run {
                                        val taken = coordinator.libraryNames()
                                        val name = freeName(offer.name, taken).ifEmpty { freeName(defaultName, taken) }
                                        val recent = coordinator.copyIntoLibrary(context, offer.tree, name)
                                        // The copy is Code's own now: the picked folder's grant is no longer needed.
                                        grants.release(offer.tree)
                                        copyOffer = null
                                        refresh()
                                        show(recent)
                                    }
                                }, onForget = { grants.release(offer.tree); copyOffer = null })
                            }
                        }
                    }
                }
            }
        }
    }

    if (creating) CodeNewDialog(create = { coordinator.create(it) }, onCreated = { refresh(); show(it) }, onDismiss = { creating = false })
    cloning?.let { taken ->
        CodeCloneDialog(taken, clone = { url, name -> coordinator.clone(url, name) }, onCloned = { name ->
            scope.launch {
                val list = runCatching { coordinator.recents() }.getOrNull()
                if (list != null) recents = list
                list?.firstOrNull { it.location == CodeProjectLocation.Library(name) }?.let(::show)
            }
        }, onDismiss = { cloning = null },
            cloneFromGitHub = { url, name, identity -> coordinator.clone(url, name, CodeCloneAuth.GITHUB, identity) })
    }
    renaming?.let { project ->
        var name by remember(project.id) { mutableStateOf(project.title) }
        SenkoDialog(stringResource(R.string.code_rename_project), null, listOf(
            SenkoDialogAction(stringResource(R.string.code_cancel), Icons.Outlined.Close) { renaming = null },
            SenkoDialogAction(stringResource(R.string.code_rename), Icons.Outlined.Check, SenkoActionKind.Primary, enabled = name.isNotEmpty(),
                tag = "code.project.rename.confirm") {
                renaming = null
                run { coordinator.renameProject(project.id, name); refresh() }
            },
        ), onDismiss = { renaming = null }) {
            SenkoField(stringResource(R.string.code_name), name, { name = it }, testTag = "code.project.rename.name")
        }
    }
    deleting?.let { project ->
        SenkoDialog(stringResource(R.string.code_delete_project), stringResource(R.string.code_delete_message, project.title), listOf(
            SenkoDialogAction(stringResource(R.string.code_cancel), Icons.Outlined.Close) { deleting = null },
            SenkoDialogAction(stringResource(R.string.code_delete), Icons.Outlined.Delete, SenkoActionKind.Destructive) {
                deleting = null; run { coordinator.deleteProject(project.id); grants.releaseFor(project.id); refresh() }
            },
        ), onDismiss = { deleting = null })
    }
    forgetting?.let { project ->
        SenkoDialog(stringResource(R.string.code_forget_unsaved_title, project.title), stringResource(R.string.code_forget_unsaved_message), listOf(
            SenkoDialogAction(stringResource(R.string.code_cancel), Icons.Outlined.Close, tag = "code.project.forget.cancel") { forgetting = null },
            SenkoDialogAction(stringResource(R.string.code_remove_from_recents), Icons.Outlined.Delete, SenkoActionKind.Destructive,
                tag = "code.project.forget.confirm") { forgetting = null; run { coordinator.forget(project.id); grants.releaseFor(project.id); refresh() } },
        ), onDismiss = { forgetting = null })
    }
    error?.let { message ->
        SenkoDialog(stringResource(R.string.code_title), stringResource(message), listOf(
            SenkoDialogAction(stringResource(R.string.code_cancel), Icons.Outlined.Close) { error = null },
            SenkoDialogAction(stringResource(R.string.code_ok), Icons.Outlined.Check, SenkoActionKind.Primary) { error = null },
        ), onDismiss = { error = null })
    }
}

@OptIn(ExperimentalFoundationApi::class, ExperimentalLayoutApi::class)
@Composable
private fun ProjectRow(recent: CodeRecent, enabled: Boolean, onOpen: () -> Unit, onRename: () -> Unit, onForget: () -> Unit, onDelete: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    val more = stringResource(R.string.code_more_for, recent.title)
    val library = recent.location is CodeProjectLocation.Library
    val place = when (val location = recent.location) {
        is CodeProjectLocation.Library -> stringResource(R.string.code_on_this_device)
        is CodeProjectLocation.Folder -> stringResource(R.string.code_folder_place, File(location.path).parentFile?.name ?: location.path)
    }
    val time = android.text.format.DateUtils.getRelativeTimeSpanString(recent.lastOpened).toString()
    Column(Modifier.fillMaxWidth().padding(horizontal = 18.dp)) {
        Box {
            Row(Modifier.fillMaxWidth().heightIn(min = 88.dp)
                .combinedClickable(enabled = enabled, onClick = onOpen, onLongClickLabel = more, onLongClick = { menu = true })
                .testTag("code.project.${recent.title}").padding(vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                CodeThumbnail(recent.id.raw.hashCode())
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(recent.title, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp),
                        itemVerticalAlignment = Alignment.CenterVertically) {
                        Text("$place · $time", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        if (recent.isGit) SenkoBadge(stringResource(R.string.code_git), SenkoTone.Neutral)
                    }
                }
                Box {
                    SenkoCircleButton(Icons.Outlined.MoreHoriz, more, { menu = true }, Modifier.testTag("code.project.${recent.title}.more"), enabled = enabled)
                    SenkoMenu(menu, { menu = false }, alignEnd = true) {
                        if (library) SenkoMenuItem(
                            stringResource(R.string.code_rename),
                            onClick = { menu = false; onRename() },
                            modifier = Modifier.testTag("code.project.menu.rename"),
                            icon = Icons.Outlined.Edit,
                        )
                        SenkoMenuItem(
                            stringResource(R.string.code_remove_from_recents),
                            onClick = { menu = false; onForget() },
                            modifier = Modifier.testTag("code.project.menu.forget"),
                            icon = Icons.Outlined.RemoveCircleOutline,
                        )
                        if (library) {
                            SenkoMenuDivider()
                            SenkoMenuItem(
                                stringResource(R.string.code_delete),
                                onClick = { menu = false; onDelete() },
                                modifier = Modifier.testTag("code.project.menu.delete"),
                                icon = Icons.Outlined.Delete,
                                tone = SenkoMenuTone.Destructive,
                            )
                        }
                    }
                }
            }
            HorizontalDivider(Modifier.align(Alignment.BottomCenter), color = MaterialTheme.colorScheme.outlineVariant)
        }
    }
}

/** A picked folder with no POSIX path, waiting for Copy into Code (or to be dismissed). */
@Composable
private fun CopyRow(offer: CopyOffer, enabled: Boolean, onCopy: () -> Unit, onForget: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth().padding(horizontal = 18.dp)) {
        Box {
            Row(Modifier.fillMaxWidth().heightIn(min = 88.dp).padding(vertical = 12.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                Box(Modifier.size(width = 64.dp, height = 60.dp).background(MaterialTheme.colorScheme.surfaceContainer, RoundedCornerShape(SenkoRadius.sm))
                    .border(SenkoBorder.regular, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(SenkoRadius.sm)), contentAlignment = Alignment.Center) {
                    Icon(Icons.Outlined.Folder, null, Modifier.size(SenkoIconSize.large), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(offer.name, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Outlined.WarningAmber, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.error)
                        Spacer(Modifier.width(SenkoSpace.s6))
                        Text(stringResource(R.string.code_cant_open_in_place), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
                    }
                    CodeOutlinedAction(stringResource(R.string.code_copy_into_code), Icons.Outlined.ContentCopy, onCopy,
                        "code.project.${offer.name}.copyIn", enabled = enabled)
                }
                Box {
                    SenkoCircleButton(Icons.Outlined.MoreHoriz, stringResource(R.string.code_more), { menu = true }, Modifier.testTag("code.project.${offer.name}.more"))
                    SenkoMenu(menu, { menu = false }, alignEnd = true) {
                        SenkoMenuItem(
                            stringResource(R.string.code_remove_from_recents),
                            onClick = { menu = false; onForget() },
                            modifier = Modifier.testTag("code.project.menu.forget"),
                            icon = Icons.Outlined.RemoveCircleOutline,
                        )
                    }
                }
            }
            HorizontalDivider(Modifier.align(Alignment.BottomCenter), color = MaterialTheme.colorScheme.outlineVariant)
        }
    }
}

/** A recent's thumbnail: a few lines of code in the syntax palette's colours, seeded by the project. */
@Composable
private fun CodeThumbnail(seed: Int) {
    val dark = MaterialTheme.colorScheme.background.luminance() < 0.5f
    val colors = if (dark) CodeSyntaxSwatch.dark else CodeSyntaxSwatch.light
    val start = Math.floorMod(seed, colors.size)
    Box(Modifier.size(width = 64.dp, height = 60.dp).background(MaterialTheme.colorScheme.surfaceContainer, RoundedCornerShape(SenkoRadius.sm))
        .border(SenkoBorder.regular, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(SenkoRadius.sm)).padding(horizontal = SenkoSpace.s10),
        contentAlignment = Alignment.CenterStart) {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            repeat(6) { line ->
                val percent = (Math.floorMod(seed, 97) * 13 + line * 29) % 46 + 40
                Box(Modifier.width((44 * percent / 100).dp).height(2.5.dp).background(colors[(line + start) % colors.size].copy(alpha = 0.85f), CircleShape))
            }
        }
    }
}

/** Six scopes of src/shared/code/ui/syntax-palette.json (keyword, function, string, comment, type, variable). */
private object CodeSyntaxSwatch {
    // style: exception (Markdown and code: the syntax palette's colours, drawn as the lines of code in a project's thumbnail)
    val light = listOf(Color(0xFFAA421D), Color(0xFF2F578A), Color(0xFF4D6B26), Color(0xFF6F6553), Color(0xFF1D6A6A), Color(0xFF332F27))
    // style: exception (Markdown and code: the syntax palette's colours, drawn as the lines of code in a project's thumbnail)
    val dark = listOf(Color(0xFFFFAB7D), Color(0xFF93BAE9), Color(0xFFB8CC8A), Color(0xFFA69B89), Color(0xFF86D0C3), Color(0xFFF2EADF))
}

/** [base], made free among [taken] with " 2", " 3"…; empty when [base] is no project name. */
internal fun freeName(base: String, taken: Set<String>): String {
    val name = base.trimStart('.').trim { it.isWhitespace() }
    if (runCatching { com.usesenko.app.code.core.CodeStore.checkName(name) }.isFailure) return ""
    if (name !in taken) return name
    var number = 2
    while ("$name $number" in taken) number += 1
    return "$name $number"
}

/** A tree's folder name: the last segment of its document id ("primary:Documents/Sites" → "Sites"); empty when none. */
private fun treeName(tree: Uri): String =
    runCatching { DocumentsContract.getTreeDocumentId(tree) }.getOrNull()?.substringAfterLast(':')?.substringAfterLast('/').orEmpty()
