package com.usesenko.app.ui.settings

import com.usesenko.app.ui.components.SenkoIconButton
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Sort
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.IosShare
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material.icons.outlined.UploadFile
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Tab
import androidx.compose.material3.TabRow
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import com.usesenko.app.R
import com.usesenko.app.data.repository.SkillDownloadTooLarge
import com.usesenko.app.data.repository.SkillImportDeclined
import com.usesenko.app.data.repository.SkillNameReserved
import com.usesenko.app.data.repository.SkillRepository
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuDivider
import com.usesenko.app.ui.direction.withContentDirection
import com.usesenko.app.ui.markdown.MarkdownText
import com.usesenko.app.ui.settings.kit.DestructiveRow
import com.usesenko.app.ui.settings.kit.NavigationRow
import com.usesenko.app.ui.settings.kit.SettingsBlock
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsMetrics
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.ValueRow
import com.usesenko.app.ui.theme.SenkoIconSize
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.components.SenkoSearchField
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.settings.kit.settingsGutter
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoMenuItem

/** Preference file and keys for the list's sort order (iOS skillsList.sortKey/sortAscending). */
private const val SORT_PREFS = "skills_prefs"
private const val PREF_SORT_BY_MODIFIED = "sort_by_modified"
private const val PREF_SORT_ASCENDING = "sort_ascending"

// ─── Skills list ───────────────────────────────────────────────────────────────

/**
 * Settings → Skills: the user's installed skills (Senko-managed ones are
 * hidden) with search, a persisted sort order and per-skill enable switches.
 * Add offers import (URL, paste, file) or Senko's catalog.
 */
@Composable
fun SkillsManagementScreen(
    skillRepository: SkillRepository,
    onBack: () -> Unit,
    onSkillClick: (String) -> Unit = {},
    onSenkoSkillsClick: () -> Unit = {},
) {
    val published by skillRepository.skills.collectAsState()
    val skills = remember(skillRepository, published) { skillRepository.userSkills }
    var showAddMenu by remember { mutableStateOf(false) }
    var showImportSheet by remember { mutableStateOf(false) }
    // The search outlives a rotation or a theme switch, as the sort (stored) does.
    var searchQuery by rememberSaveable { mutableStateOf("") }
    val context = LocalContext.current
    val sortPrefs = remember { context.getSharedPreferences(SORT_PREFS, Context.MODE_PRIVATE) }
    var sortByModified by remember { mutableStateOf(sortPrefs.getBoolean(PREF_SORT_BY_MODIFIED, false)) }
    var sortAscending by remember { mutableStateOf(sortPrefs.getBoolean(PREF_SORT_ASCENDING, true)) }

    val filteredSkills = remember(skills, searchQuery, sortByModified, sortAscending) {
        projectSkills(skills, searchQuery, sortByModified, sortAscending)
    }

    // Rescan on entry so a skill installed from a chat (e.g. a shell `git clone`
    // into the skills dir, which bypasses the SKILL.md write hook) shows up now.
    LaunchedEffect(Unit) { skillRepository.reloadFromDisk() }

    SettingsPage(
        title = stringResource(R.string.skill_title),
        onBack = onBack,
        actions = {
            SortControl(
                sortByModified = sortByModified,
                sortAscending = sortAscending,
                onSortByModified = {
                    sortByModified = it
                    sortPrefs.edit().putBoolean(PREF_SORT_BY_MODIFIED, it).apply()
                },
                onAscending = {
                    sortAscending = it
                    sortPrefs.edit().putBoolean(PREF_SORT_ASCENDING, it).apply()
                },
            )
            SenkoIconButton(Icons.Outlined.Add, stringResource(R.string.skill_add), onClick = { showAddMenu = true }, selected = null)
        },
    ) {
        if (skills.isNotEmpty()) {
            SenkoSearchField(
                text = searchQuery,
                onChange = { searchQuery = it },
                placeholder = stringResource(R.string.skills_search_placeholder),
                modifier = Modifier.settingsGutter().padding(top = SenkoSpace.s12),
            )
        }
        SettingsGroup(
            header = stringResource(R.string.skill_section_installed),
            footer = stringResource(R.string.skill_section_footer),
        ) {
            when {
                skills.isEmpty() -> SenkoSectionEmpty(
                    title = stringResource(R.string.skill_empty_title),
                    message = stringResource(R.string.skill_empty_action),
                    icon = Icons.Outlined.Description,
                )
                filteredSkills.isEmpty() -> SenkoSectionEmpty(
                    title = stringResource(R.string.skills_search_no_match, searchQuery),
                )
                else -> filteredSkills.forEach { skill ->
                    SkillRowItem(
                        name = skill.name,
                        description = skill.description,
                        importSource = skill.importSource,
                        isEnabled = skill.isEnabled,
                        onToggle = { skillRepository.setEnabled(skill.id, it) },
                        onClick = { onSkillClick(skill.id) },
                    )
                }
            }
        }
    }

    if (showAddMenu) {
        AddSkillSheet(
            onImport = {
                showAddMenu = false
                showImportSheet = true
            },
            onBrowse = {
                showAddMenu = false
                onSenkoSkillsClick()
            },
            onDismiss = { showAddMenu = false },
        )
    }

    if (showImportSheet) {
        SkillImportSheet(skillRepository = skillRepository, onDismiss = { showImportSheet = false })
    }
}

/**
 * Top-bar sort control: pick the key (name or date modified) and the
 * direction, each by name with the one in use checked. The menu only reports
 * choices; the caller owns and stores them.
 */
@Composable
private fun SortControl(
    sortByModified: Boolean,
    sortAscending: Boolean,
    onSortByModified: (Boolean) -> Unit,
    onAscending: (Boolean) -> Unit,
) {
    var menuOpen by rememberSaveable { mutableStateOf(false) }
    Box {
        SenkoIconButton(Icons.AutoMirrored.Outlined.Sort, stringResource(R.string.filebrowser_sort_by), onClick = { menuOpen = true }, selected = null)
        SenkoMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
            SortChoiceItem(
                label = stringResource(R.string.filebrowser_sort_name),
                isCurrent = !sortByModified,
                onClick = {
                    onSortByModified(false)
                    menuOpen = false
                },
            )
            SortChoiceItem(
                label = stringResource(R.string.filebrowser_sort_modified),
                isCurrent = sortByModified,
                onClick = {
                    onSortByModified(true)
                    menuOpen = false
                },
            )
            SenkoMenuDivider()
            SortChoiceItem(
                label = stringResource(R.string.filebrowser_sort_ascending),
                isCurrent = sortAscending,
                onClick = {
                    onAscending(true)
                    menuOpen = false
                },
            )
            SortChoiceItem(
                label = stringResource(R.string.filebrowser_sort_descending),
                isCurrent = !sortAscending,
                onClick = {
                    onAscending(false)
                    menuOpen = false
                },
            )
        }
    }
}

/** One sort choice; the one in use carries a check (and is announced as selected), the other keeps the same indent. */
@Composable
private fun SortChoiceItem(label: String, isCurrent: Boolean, onClick: () -> Unit) {
    SenkoMenuItem(
        label,
        onClick = onClick,
        selected = isCurrent,
    )
}

/** Add menu: import a skill, or browse Senko's catalog. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AddSkillSheet(onImport: () -> Unit, onBrowse: () -> Unit, onDismiss: () -> Unit) {
    ModalBottomSheet(onDismissRequest = onDismiss) {
        Column(Modifier.padding(bottom = 32.dp)) {
            SettingsGroup {
                SettingsItem(
                    title = stringResource(R.string.skill_import_modal_title),
                    icon = Icons.Outlined.Description,
                    onClick = onImport,
                )
                SettingsItem(
                    title = stringResource(R.string.skills_browse),
                    icon = Icons.Outlined.Language,
                    onClick = onBrowse,
                )
            }
        }
    }
}

// ─── Import sheet (URL / Paste / File) ─────────────────────────────────────────

/** Import a skill from a GitHub URL, pasted SKILL.md text, or a file (SKILL.md or .zip/.skill bundle). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SkillImportSheet(
    skillRepository: SkillRepository,
    onDismiss: () -> Unit,
    actions: SkillImportActions = remember(skillRepository) { SkillImportActions.of(skillRepository) },
) {
    // Tab positions, in the order the row shows them. The sheet opens on File.
    val urlTab = 0
    val pasteTab = 1
    val fileTab = 2
    var tab by remember { mutableIntStateOf(fileTab) }
    var url by remember { mutableStateOf("") }
    var pasted by remember { mutableStateOf("") }
    // Pasted text is measured as it arrives, off the main thread: over the limit, the message shows and Import is off.
    var pastedTooLarge by remember { mutableStateOf(false) }
    LaunchedEffect(pasted, actions.maxBytes) {
        pastedTooLarge = withContext(Dispatchers.Default) { skillTextTooLarge(pasted, actions.maxBytes) }
    }
    // One import at a time, whichever tab started it.
    val run = remember { SkillImportRun() }
    // Asked before an import replaces one of the user's own skills.
    val replaceQuestion = remember { SkillReplaceQuestion() }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current

    val filePicker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { picked: Uri? ->
        if (picked != null) run.start(scope) { importSkillFile(context, picked, skillRepository, onDismiss, replaceQuestion::ask) }
    }

    val submit: () -> Unit = {
        if (tab == urlTab) {
            val address = url.trim()
            run.start(scope) {
                importAttempt(context) {
                    if (actions.fromUrl(address, replaceQuestion::ask) != null) {
                        onDismiss()
                        null
                    } else {
                        context.getString(R.string.skill_import_error_invalid)
                    }
                }
            }
        } else if (tab == pasteTab) {
            // Blank lines or spaces picked up around a pasted document would keep its header from being read.
            val text = pastedSkillDocument(pasted)
            run.start(scope) {
                importAttempt(context) {
                    // Measuring and importing many megabytes of text is not work for the main thread.
                    val tooLarge = withContext(Dispatchers.Default) { skillTextTooLarge(text, actions.maxBytes) }
                    val replaces = if (tooLarge) null else withContext(Dispatchers.Default) { actions.replaces(text) }
                    if (replaces != null && !replaceQuestion.ask(replaces)) throw SkillImportDeclined()
                    when {
                        tooLarge -> context.getString(R.string.skill_import_error_too_large_text, megabytes(actions.maxBytes))
                        withContext(Dispatchers.IO) { actions.fromText(text) } != null -> {
                            onDismiss()
                            null
                        }
                        else -> context.getString(R.string.skill_import_error_format)
                    }
                }
            }
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 8.dp)
                .padding(bottom = 32.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(stringResource(R.string.skill_import_modal_title), style = MaterialTheme.typography.titleMedium)

            TabRow(selectedTabIndex = tab) {
                listOf(
                    R.string.skill_import_tab_url,
                    R.string.skill_import_tab_paste,
                    R.string.skill_import_tab_file,
                ).forEachIndexed { index, label ->
                    Tab(
                        selected = tab == index,
                        onClick = {
                            tab = index
                            run.error = null
                        },
                    ) {
                        Text(stringResource(label), modifier = Modifier.padding(12.dp))
                    }
                }
            }

            when (tab) {
                urlTab -> {
                    ImportInstruction(stringResource(R.string.skill_import_url_instruction))
                    SenkoField(
                        label = stringResource(R.string.skill_import_tab_url),
                        value = url,
                        onValueChange = {
                            url = it
                            run.error = null
                        },
                        placeholder = stringResource(R.string.skill_import_url_placeholder),
                        isError = run.error != null,
                        showsLabel = false,
                    )
                }
                pasteTab -> {
                    ImportInstruction(stringResource(R.string.skill_import_paste_instruction))
                    SenkoField(
                        label = stringResource(R.string.skill_import_tab_paste),
                        value = pasted,
                        onValueChange = {
                            pasted = it
                            run.error = null
                        },
                        modifier = Modifier.height(200.dp),
                        singleLine = false,
                        isError = run.error != null || pastedTooLarge,
                        textStyle = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
                        showsLabel = false,
                        fillsHeight = true,
                    )
                }
                else -> {
                    ImportInstruction(stringResource(R.string.skill_import_file_instruction))
                    SenkoActionButton(stringResource(R.string.skill_import_file_button), Icons.Outlined.UploadFile, onClick = { filePicker.launch("*/*") }, kind = SenkoActionKind.Secondary, enabled = !run.running, fillWidth = true, modifier = Modifier.fillMaxWidth())
                }
            }

            val sizeMessage = if (tab == pasteTab && pastedTooLarge) {
                stringResource(R.string.skill_import_error_too_large_text, megabytes(actions.maxBytes))
            } else {
                null
            }
            (run.error ?: sizeMessage)?.let { message ->
                Text(message, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
            }

            if (tab != fileTab) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End),
                ) {
                    SenkoActionButton(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = onDismiss, kind = SenkoActionKind.Secondary)
                    SenkoActionButton(stringResource(
                                if (run.running) R.string.skill_import_in_progress else R.string.skill_import_submit,
                            ), Icons.Outlined.Download, onClick = submit, enabled = !run.running && (if (tab == urlTab) url.isNotBlank() else pasted.isNotBlank() && !pastedTooLarge))
                }
            }
        }
    }

    replaceQuestion.asking?.let { name ->
        SenkoDialog(
            title = stringResource(R.string.skill_import_replace_title, name),
            text = stringResource(R.string.skill_import_replace_message),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = { replaceQuestion.answer(false) }),
                SenkoDialogAction(stringResource(R.string.skill_import_replace), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = { replaceQuestion.answer(true) }),
            ),
            onDismiss = { replaceQuestion.answer(false) },
        )
    }
}

@Composable
private fun ImportInstruction(text: String) {
    Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

/**
 * One import attempt of the URL or the Paste tab: what [attempt] returns, or the message for what it threw. A
 * download or a text over the size limit gets the limit's own message. A cancellation passes through.
 */
private suspend fun importAttempt(context: Context, attempt: suspend () -> String?): String? = try {
    attempt()
} catch (e: CancellationException) {
    throw e
} catch (_: SkillImportDeclined) {
    // The user chose to keep their skill: nothing to say.
    null
} catch (tooLarge: SkillDownloadTooLarge) {
    context.getString(R.string.skill_import_error_too_large_text, megabytes(tooLarge.limitBytes))
} catch (_: SkillNameReserved) {
    context.getString(R.string.skill_import_error_reserved)
} catch (e: Exception) {
    context.getString(R.string.skill_import_error_generic, e.message ?: context.getString(R.string.skill_error_unknown))
}

/**
 * Imports a picked file and returns an error message, or null on success
 * (after calling [onImported]). The bytes are sniffed for a ZIP header (PK\3\4,
 * PK\5\6 empty, PK\7\8 spanned) because providers often strip the extension;
 * anything else is read as SKILL.md text. The read and an archive's first look at
 * its document leave the main thread; the import itself, and a document's decode,
 * run on it (see [SkillFileImport]).
 */
private suspend fun importSkillFile(
    context: Context,
    uri: Uri,
    skillRepository: SkillRepository,
    onImported: () -> Unit,
    mayReplace: suspend (String) -> Boolean,
): String? = try {
    val bytes = withContext(Dispatchers.IO) {
        context.contentResolver.openInputStream(uri)?.use { it.readSkillBytes(MAX_SKILL_BYTES) }
    }
    if (bytes == null) {
        context.getString(R.string.skill_import_error_read_failed)
    } else {
        val isZip = SkillFileImport.isArchive(bytes)
        // An archive is asked about like a document: its name is read first, and the lock is taken only to import.
        val imported = SkillFileImport.of(skillRepository).import(bytes, mayReplace)
        when {
            imported -> { onImported(); null }
            isZip -> context.getString(R.string.skill_import_error_invalid_archive)
            else -> context.getString(R.string.skill_import_error_invalid_content)
        }
    }
} catch (e: CancellationException) {
    throw e
} catch (_: SkillImportDeclined) {
    null
} catch (taken: SkillNameTakenMeanwhile) {
    context.getString(R.string.skill_import_error_taken_meanwhile, taken.name)
} catch (_: SkillInputTooLarge) {
    context.getString(R.string.skill_import_error_too_large, MAX_SKILL_MEGABYTES)
} catch (_: SkillNameReserved) {
    context.getString(R.string.skill_import_error_reserved)
} catch (e: Exception) {
    context.getString(
        R.string.skill_import_error_read_failed_detail,
        e.message ?: context.getString(R.string.skill_error_unknown),
    )
}

internal class SkillInputTooLarge : java.io.IOException()

/** One bounded reader shared by the picker and catalog; callers own stream lifetime. */
internal fun InputStream.readSkillBytes(limit: Int): ByteArray {
    require(limit >= 0)
    val output = ByteArrayOutputStream()
    val buffer = ByteArray(8192)
    while (true) {
        val count = read(buffer)
        if (count < 0) return output.toByteArray()
        if (count > limit - output.size()) throw SkillInputTooLarge()
        output.write(buffer, 0, count)
    }
}

internal data class SkillFileDraft(val content: String, private val saved: String = content) {
    val isDirty: Boolean get() = content != saved
    fun save(writer: (String) -> Boolean): SkillFileDraft? =
        if (writer(content)) copy(saved = content) else null
}

internal fun projectSkills(
    userSkills: List<SkillRepository.Skill>, query: String, byModified: Boolean, ascending: Boolean,
): List<SkillRepository.Skill> {
    val term = query.trim().lowercase()
    val matches = userSkills.filter { term.isEmpty() || it.name.lowercase().contains(term) || it.description.lowercase().contains(term) }
    val sorted = if (byModified) matches.sortedBy { it.updatedAt } else matches.sortedBy { it.name.lowercase() }
    return if (ascending) sorted else sorted.reversed()
}

// ─── Skill detail ──────────────────────────────────────────────────────────────

/** Inline feedback for the update actions on [SkillDetailScreen]; terminal states clear after 3 s. */
private sealed class UpdateStatus {
    data object Idle : UpdateStatus()
    data class InProgress(val label: String) : UpdateStatus()
    data object Done : UpdateStatus()
    data class Failed(val reason: String) : UpdateStatus()
}

/**
 * One skill: metadata (rename from the name row), update actions with inline
 * status, a description preview, its files, export via the share sheet and
 * delete.
 */
@Composable
fun SkillDetailScreen(
    skillId: String,
    skillRepository: SkillRepository,
    onBack: () -> Unit,
    onFileClick: (String, String) -> Unit = { _, _ -> },
) {
    val skills by skillRepository.skills.collectAsState()
    val skill = skills.find { it.id == skillId }
    var deleted by remember { mutableStateOf(false) }

    // Leave when the skill is gone, unless this page's own delete already left.
    LaunchedEffect(skillId, skill == null) {
        if (skill == null && !deleted) onBack()
    }
    if (skill == null) return

    var showDeleteDialog by remember { mutableStateOf(false) }
    var showEditNameDialog by remember { mutableStateOf(false) }
    var updateStatus by remember { mutableStateOf<UpdateStatus>(UpdateStatus.Idle) }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current

    // A finished status stays for three seconds, then the row goes away.
    LaunchedEffect(updateStatus) {
        if (updateStatus is UpdateStatus.Done || updateStatus is UpdateStatus.Failed) {
            delay(3000)
            updateStatus = UpdateStatus.Idle
        }
    }

    val fileUpdateLauncher = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri: Uri? ->
        if (uri == null) return@rememberLauncherForActivityResult
        updateStatus = UpdateStatus.InProgress(context.getString(R.string.skill_detail_status_reading))
        scope.launch { updateStatus = updateSkillFromFile(context, uri, skill, skillRepository) }
    }

    SettingsPage(
        title = skill.name,
        onBack = onBack,
        actions = {
            SenkoIconButton(Icons.Outlined.IosShare, stringResource(R.string.skill_export_share), onClick = {
                    updateStatus = UpdateStatus.InProgress(context.getString(R.string.skill_export_share))
                    scope.launch {
                        try {
                            val zip = withContext(Dispatchers.IO) { skillRepository.exportSkillToZip(skill.id) }
                            updateStatus = if (zip != null && shareSkillZip(context, zip)) UpdateStatus.Done
                                else UpdateStatus.Failed(context.getString(R.string.skill_export_failed))
                        } catch (e: CancellationException) {
                            throw e
                        } catch (_: Exception) {
                            updateStatus = UpdateStatus.Failed(context.getString(R.string.skill_export_failed))
                        } finally {
                            if (updateStatus is UpdateStatus.InProgress) updateStatus = UpdateStatus.Idle
                        }
                    }
                }, selected = null, enabled = updateStatus !is UpdateStatus.InProgress)
        },
    ) {
        SettingsGroup {
            SettingsItem(
                title = stringResource(R.string.skill_detail_label_name),
                enabled = updateStatus !is UpdateStatus.InProgress,
                onClick = { showEditNameDialog = true },
                onClickLabel = stringResource(R.string.skill_detail_edit_name_cd),
                trailing = {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            skill.name,
                            style = MaterialTheme.typography.bodyMedium.withContentDirection(),
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                        Spacer(Modifier.width(6.dp))
                        Icon(
                            Icons.Outlined.Edit,
                            contentDescription = null,
                            modifier = Modifier.size(SenkoIconSize.control),
                            tint = MaterialTheme.colorScheme.primary,
                        )
                    }
                },
            )
            ValueRow(userContent = true, title = stringResource(R.string.skill_detail_label_version), value = skill.version)
            ValueRow(
                title = stringResource(R.string.skill_detail_label_modified),
                value = relativeTime(context, skill.updatedAt),
            )
            ValueRow(title = stringResource(R.string.skill_detail_label_source), value = sourceLabel(skill.importSource))
        }

        val isBusy = updateStatus is UpdateStatus.InProgress
        SettingsGroup {
            if (skill.importSource == SkillRepository.ImportSource.URL) {
                SettingsItem(
                    title = stringResource(R.string.skill_detail_update_url),
                    icon = Icons.Outlined.Sync,
                    enabled = !isBusy,
                    onClick = {
                        updateStatus = UpdateStatus.InProgress(context.getString(R.string.skill_detail_status_downloading))
                        scope.launch {
                            updateStatus = try {
                                when (val r = skillRepository.updateFromURL(skill.id)) {
                                    is SkillRepository.UpdateResult.Success -> UpdateStatus.Done
                                    // SKILL.md updated but sibling files didn't (e.g. a GitHub
                                    // 403); say so, since scripts/ may be incomplete.
                                    is SkillRepository.UpdateResult.PartialSuccess ->
                                        UpdateStatus.Failed(context.getString(R.string.skill_detail_partial_update, r.reason))
                                    is SkillRepository.UpdateResult.Failure -> UpdateStatus.Failed(updateFailureText(context, r))
                                }
                            } catch (e: CancellationException) {
                                throw e
                            } catch (tooLarge: SkillDownloadTooLarge) {
                                UpdateStatus.Failed(context.getString(R.string.skill_import_error_too_large_text, megabytes(tooLarge.limitBytes)))
                            } catch (e: Exception) {
                                UpdateStatus.Failed(e.message ?: context.getString(R.string.skill_error_unknown))
                            }
                        }
                    },
                    trailing = {
                        Text(
                            relativeTime(context, skill.updatedAt),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    },
                )
            }
            SettingsItem(
                title = stringResource(R.string.skill_detail_update_file),
                icon = Icons.Outlined.Description,
                enabled = !isBusy,
                onClick = { fileUpdateLauncher.launch("*/*") },
            )
            SettingsItem(
                title = stringResource(R.string.skill_detail_rescan),
                icon = Icons.Outlined.Refresh,
                enabled = !isBusy,
                onClick = {
                    updateStatus = UpdateStatus.InProgress(context.getString(R.string.skill_detail_status_rescanning))
                    scope.launch {
                        // Stays on the main thread with the repository; one frame lets the status draw.
                        withFrameNanos { }
                        updateStatus = try {
                            if (skillRepository.rescanFromDisk(skill.id) != null) {
                                UpdateStatus.Done
                            } else {
                                UpdateStatus.Failed(context.getString(R.string.skill_detail_error_missing))
                            }
                        } catch (e: CancellationException) {
                            throw e
                        } catch (e: Exception) {
                            UpdateStatus.Failed(e.message ?: context.getString(R.string.skill_error_unknown))
                        }
                    }
                },
            )
            UpdateStatusRow(updateStatus)
        }

        // A short look at the instructions: the first few lines that hold text, with their paragraphs kept.
        val preview = remember(skill.body) { skillPreview(skill.body) }
        if (preview.isNotEmpty()) {
            SettingsGroup(header = stringResource(R.string.skill_detail_section_description)) {
                SettingsBlock {
                    MarkdownText(
                        markdown = preview,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        style = MaterialTheme.typography.bodySmall,
                    )
                }
            }
        }

        // Re-list when the record changes: rescan/update bump updatedAt, so new
        // scripts appear without leaving the screen.
        val skillFiles = remember(skill.id, skill.updatedAt) {
            skillRepository.listSkillFiles(skill.id).ifEmpty { listOf("SKILL.md") }
        }
        SettingsGroup(header = stringResource(R.string.skill_detail_section_files)) {
            skillFiles.forEach { relativePath ->
                NavigationRow(
                    userContent = true,
                    title = relativePath,
                    icon = Icons.Outlined.Description,
                    onClick = { onFileClick(skill.id, relativePath) },
                )
            }
        }

        SettingsGroup {
            DestructiveRow(
                title = stringResource(R.string.skill_detail_delete),
                icon = Icons.Outlined.Delete,
                enabled = !isBusy,
                onClick = { showDeleteDialog = true },
            )
        }
    }

    if (showDeleteDialog) {
        SenkoDialog(
            title = stringResource(R.string.skill_delete_confirm_title, skill.name),
            text = stringResource(R.string.skill_delete_confirm_text),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = { showDeleteDialog = false }),
                SenkoDialogAction(stringResource(R.string.common_delete), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = {
                    deleted = true
                    skillRepository.delete(skill.id)
                    showDeleteDialog = false
                    onBack()
                }),
            ),
            onDismiss = { showDeleteDialog = false },
        )
    }

    if (showEditNameDialog) {
        RenameSkillPrompt(
            currentName = skill.name,
            onSave = { skillRepository.update(skill.id, name = it) },
            onDismiss = { showEditNameDialog = false },
        )
    }
}

/** Status row under the update actions; nothing while idle. */
@Composable
private fun UpdateStatusRow(status: UpdateStatus) {
    when (status) {
        is UpdateStatus.InProgress -> SettingsItem(
            title = status.label,
            titleColor = MaterialTheme.colorScheme.onSurfaceVariant,
            leading = { SenkoSpinner(size = SenkoControl.Spinner.small) },
        )
        UpdateStatus.Done -> StatusMessage(
            text = stringResource(R.string.done),
            icon = Icons.Outlined.CheckCircle,
            color = MaterialTheme.colorScheme.primary,
        )
        is UpdateStatus.Failed -> StatusMessage(
            text = status.reason,
            icon = Icons.Outlined.ErrorOutline,
            color = MaterialTheme.colorScheme.error,
        )
        UpdateStatus.Idle -> Unit
    }
}

@Composable
private fun StatusMessage(text: String, icon: ImageVector, color: Color) {
    SettingsItem(title = text, icon = icon, iconTint = color, titleColor = color)
}

/** Rename, in a [SenkoDialog]. Save is off while the name is blank or unchanged. */
@Composable
private fun RenameSkillPrompt(currentName: String, onSave: (String) -> Unit, onDismiss: () -> Unit) {
    var name by remember { mutableStateOf(currentName) }
    val trimmed = name.trim()
    val canSave = trimmed.isNotEmpty() && trimmed != currentName
    SenkoDialog(
        title = stringResource(R.string.skill_detail_edit_name_title),
        text = null,
        actions = listOf(
            SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = onDismiss),
            SenkoDialogAction(stringResource(R.string.skill_file_save), Icons.Outlined.Check, SenkoActionKind.Primary, enabled = canSave, onClick = {
                if (canSave) onSave(trimmed)
                onDismiss()
            }),
        ),
        onDismiss = onDismiss,
    ) {
        SenkoField(label = stringResource(R.string.skill_detail_edit_name_title), value = name, onValueChange = { name = it }, showsLabel = false)
    }
}

@Composable
private fun sourceLabel(source: SkillRepository.ImportSource): String = stringResource(
    when (source) {
        SkillRepository.ImportSource.URL -> R.string.skill_import_tab_url
        SkillRepository.ImportSource.FILE -> R.string.skill_detail_source_file
        SkillRepository.ImportSource.BUNDLED -> R.string.skill_detail_source_bundled
        SkillRepository.ImportSource.SESSION -> R.string.skill_detail_source_session
    },
)

/**
 * Re-parses a picked SKILL.md and pushes its name, description and body into
 * the existing skill (no new entry). Returns the resulting status.
 */
private suspend fun updateSkillFromFile(
    context: Context,
    uri: Uri,
    skill: SkillRepository.Skill,
    skillRepository: SkillRepository,
): UpdateStatus = try {
    val content = withContext(Dispatchers.IO) {
        context.contentResolver.openInputStream(uri)?.use { it.readSkillBytes(MAX_SKILL_BYTES).toString(Charsets.UTF_8) }
    }
    val parsed = content?.takeIf { it.isNotBlank() }?.let { skillRepository.parseSkillMdPublic(it) }
    when {
        content.isNullOrBlank() -> UpdateStatus.Failed(context.getString(R.string.skill_detail_error_empty))
        parsed == null -> UpdateStatus.Failed(context.getString(R.string.skill_detail_error_invalid))
        skillRepository.update(id = skill.id, name = parsed.name, description = parsed.description, body = parsed.body) ->
            UpdateStatus.Done
        else -> UpdateStatus.Failed(context.getString(R.string.skill_detail_error_update_failed))
    }
} catch (e: CancellationException) {
    throw e
} catch (_: SkillInputTooLarge) {
    UpdateStatus.Failed(context.getString(R.string.skill_import_error_too_large, MAX_SKILL_MEGABYTES))
} catch (e: Exception) {
    UpdateStatus.Failed(
        context.getString(
            R.string.skill_import_error_read_failed_detail,
            e.message ?: context.getString(R.string.skill_error_unknown),
        ),
    )
}

/** What "Update from URL" says when it fails, in the user's language. */
private fun updateFailureText(context: Context, failure: SkillRepository.UpdateResult.Failure): String {
    val detail = failure.detail?.takeIf { it.isNotBlank() }
    return when (failure.reason) {
        SkillRepository.UpdateFailure.GONE -> context.getString(R.string.skill_update_error_gone)
        SkillRepository.UpdateFailure.NO_ADDRESS -> context.getString(R.string.skill_update_error_no_address)
        SkillRepository.UpdateFailure.BAD_ADDRESS -> context.getString(R.string.skill_update_error_bad_address, detail.orEmpty())
        SkillRepository.UpdateFailure.NETWORK ->
            context.getString(R.string.skill_update_error_network, detail ?: context.getString(R.string.skill_update_error_unknown))
        SkillRepository.UpdateFailure.REFUSED -> context.getString(R.string.skill_update_error_refused, detail.orEmpty())
        SkillRepository.UpdateFailure.INVALID_DOCUMENT -> context.getString(R.string.skill_import_error_format)
        SkillRepository.UpdateFailure.WRITE_FAILED -> context.getString(R.string.skill_detail_error_update_failed)
    }
}

/** The repository owns the ZIP lifetime; a successful result means the chooser launched. */
internal fun shareSkillZip(
    context: Context,
    zip: File,
    uriBuilder: () -> Uri = { FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", zip) },
    launch: (Intent) -> Unit = { context.startActivity(it) },
): Boolean = try {
    val send = Intent(Intent.ACTION_SEND).apply {
        type = "application/zip"
        putExtra(Intent.EXTRA_STREAM, uriBuilder())
        putExtra(Intent.EXTRA_SUBJECT, zip.name)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    launch(Intent.createChooser(send, context.getString(R.string.skill_export_share))
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    true
} catch (e: CancellationException) {
    throw e
} catch (_: Exception) {
    false
}

/** Relative time like iOS: just now, minutes, hours, days, then a date. */
private fun relativeTime(context: Context, millis: Long): String {
    val diff = System.currentTimeMillis() - millis
    val minutes = diff / 60_000
    val hours = minutes / 60
    val days = hours / 24
    return when {
        minutes < 1 -> context.getString(R.string.skill_relative_just_now)
        minutes < 60 -> context.resources.getQuantityString(R.plurals.skill_relative_minutes, minutes.toInt(), minutes.toInt())
        hours < 24 -> context.resources.getQuantityString(R.plurals.skill_relative_hours, hours.toInt(), hours.toInt())
        days < 30 -> context.resources.getQuantityString(R.plurals.skill_relative_days, days.toInt(), days.toInt())
        else -> SimpleDateFormat("yyyy-MM-dd", Locale.getDefault()).format(Date(millis))
    }
}

// ─── File viewer ───────────────────────────────────────────────────────────────

/** Edits the actual file; the repository retains ownership of metadata refresh. */
@Composable
fun SkillFileViewerScreen(
    skillId: String,
    relativePath: String = "SKILL.md",
    skillRepository: SkillRepository,
    onBack: () -> Unit,
) {
    val skills by skillRepository.skills.collectAsState()
    val skill = skills.find { it.id == skillId }
    LaunchedEffect(skillId, skill == null) { if (skill == null) onBack() }
    if (skill == null) return
    val diskContent = remember(skillId, relativePath, skill.updatedAt) {
        skillRepository.readSkillFile(skillId, relativePath)
    }
    var draft by remember(skillId, relativePath) { mutableStateOf<SkillFileDraft?>(null) }
    var saveFailed by remember(skillId, relativePath) { mutableStateOf(false) }
    val monospace = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace)
    SettingsPage(
        title = relativePath.substringAfterLast('/'), onBack = onBack, scrollable = draft == null,
        actions = {
            val editing = draft
            SenkoActionButton(stringResource(if (editing != null) R.string.skill_file_save else R.string.skill_file_edit), if (editing != null) Icons.Outlined.Check else Icons.Outlined.Edit, onClick = {
                    if (editing == null) {
                        draft = diskContent?.let(::SkillFileDraft)
                    } else {
                        val saved = editing.save { skillRepository.writeSkillFile(skillId, relativePath, it) }
                        if (saved == null) saveFailed = true else { draft = saved; onBack() }
                    }
                }, kind = if (editing != null) SenkoActionKind.Primary else SenkoActionKind.Secondary, size = SenkoActionSize.Compact,
                enabled = if (editing != null) editing.isDirty else diskContent != null)
        },
    ) {
        if (saveFailed) Text(stringResource(R.string.skill_file_save_failed), color = MaterialTheme.colorScheme.error)
        val editing = draft
        if (editing != null) {
            SenkoField(
                label = relativePath.substringAfterLast('/'),
                value = editing.content,
                onValueChange = { draft = editing.copy(content = it); saveFailed = false },
                modifier = Modifier.weight(1f)
                    .padding(horizontal = SettingsMetrics.PageGutter, vertical = 8.dp),
                singleLine = false, textStyle = monospace, showsLabel = false, fillsHeight = true,
            )
        } else {
            SettingsGroup {
                SettingsBlock {
                    Text(diskContent ?: stringResource(R.string.skill_settings_read_failed),
                        style = monospace, color = MaterialTheme.colorScheme.onSurface)
                }
            }
        }
    }
}
