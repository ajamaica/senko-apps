package com.usesenko.app.ui.settings

import androidx.compose.runtime.key
import com.usesenko.app.ui.components.SenkoConfirmationState
import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoIconButton
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.data.EnvVarPrivacyStore
import com.usesenko.app.data.repository.EnvVarRepository
import com.usesenko.app.deeplink.DeepLinkCoordinator
import com.usesenko.app.ui.components.rememberSenkoConfirmation
import com.usesenko.app.ui.settings.kit.SecretFieldRow
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.SwitchRow
import com.usesenko.app.ui.settings.kit.TextFieldRow
import com.usesenko.app.ui.settings.kit.copySensitive
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionButton

/** Shown in place of a hidden value. */
private const val MASKED_VALUE = "••••••••"

internal data class EnvVarDraft(
    val entryId: String? = null,
    val key: String = "",
    val value: String = "",
    val note: String = "",
) {
    fun save(
        add: (String, String, String) -> Boolean,
        update: (String, String, String, String) -> Boolean,
    ): Boolean = if (entryId == null) add(key, value, note) else update(entryId, key, value, note)
}

private sealed interface EnvVarPresentation {
    data class Form(val draft: EnvVarDraft) : EnvVarPresentation
    data class Delete(val id: String) : EnvVarPresentation
}

/** An icon-only action in a variable row; ember, or error when destructive. */
@Composable
private fun RowAction(
    icon: ImageVector,
    label: String,
    onClick: () -> Unit,
    destructive: Boolean = false,
    confirmation: SenkoConfirmationState? = null,
) {
    SenkoIconButton(icon, label, onClick, selected = null, tone = if (destructive) SenkoIconTone.Error else SenkoIconTone.Ember,
        confirmation = confirmation)
}

/** Page-owned transient state. Reveals deliberately follow names, including reused names. */
private class EnvironmentPageState {
    var dialog by mutableStateOf<EnvVarPresentation?>(null)
    private var revealedNames by mutableStateOf(emptySet<String>())

    fun isRevealed(name: String): Boolean = name in revealedNames

    fun toggleReveal(name: String) {
        revealedNames = if (isRevealed(name)) revealedNames - name else revealedNames + name
    }

    fun openEditor(draft: EnvVarDraft = EnvVarDraft()) {
        dialog = EnvVarPresentation.Form(draft)
    }

    fun requestDeletion(id: String) {
        dialog = EnvVarPresentation.Delete(id)
    }

    fun dismiss() {
        dialog = null
    }
}

@Composable
fun EnvironmentVariablesScreen(envVarRepository: EnvVarRepository, onBack: () -> Unit) {
    val page = remember { EnvironmentPageState() }
    val storedEntries = envVarRepository.entries.collectAsState().value
    val privacyEnabled = EnvVarPrivacyStore.enabled.collectAsState().value
    val context = LocalContext.current

    // A pending link is consumed when this screen mounts, not when its flow changes.
    LaunchedEffect(Unit) {
        val pending = DeepLinkCoordinator.consumePendingEnvVarCreate()
        if (pending != null) page.openEditor(EnvVarDraft(key = pending.key, value = pending.value, note = pending.note))
    }

    SettingsPage(title = stringResource(R.string.env_var_title), onBack = onBack, actions = {
        SenkoIconButton(Icons.Outlined.Add, stringResource(R.string.env_var_add), onClick = { page.openEditor() }, selected = null)
    }) {
        EnvironmentPrivacySection(privacyEnabled)
        SettingsGroup(header = stringResource(R.string.env_var_section_header), footer = stringResource(R.string.env_var_section_footer)) {
            if (storedEntries.isEmpty()) {
                SenkoSectionEmpty(
                    icon = Icons.Outlined.Key,
                    message = stringResource(R.string.env_var_empty_action),
                    title = stringResource(R.string.env_var_empty_title),
                )
            }
            storedEntries.forEach { entry ->
                // What a row shows for a moment stays with it when a row above it is deleted.
                key(entry.id) {
                    val revealed = page.isRevealed(entry.key)
                    // Hidden rows never load their secret; entry changes refresh visible rows.
                    val displayedValue = if (revealed) envVarRepository.getValue(entry.key).orEmpty() else ""
                    EnvironmentEntryRow(
                        entry = entry,
                        value = displayedValue,
                        revealed = revealed,
                        edit = {
                            page.openEditor(EnvVarDraft(entry.id, entry.key,
                                envVarRepository.getValue(entry.key).orEmpty(), entry.note))
                        },
                        reveal = { page.toggleReveal(entry.key) },
                        // The clip holds the value, so the system is told not to preview it.
                        copy = { context.copySensitive("${entry.key}=${envVarRepository.getValue(entry.key).orEmpty()}") },
                        delete = { page.requestDeletion(entry.id) },
                    )
                }
            }
        }
    }
    EnvironmentPagePrompt(page, envVarRepository, storedEntries)
}

@Composable
private fun EnvironmentPrivacySection(enabled: Boolean) {
    SettingsGroup(header = stringResource(R.string.env_var_privacy_header), footer = stringResource(R.string.env_var_privacy_footer)) {
        SwitchRow(
            checked = enabled,
            onCheckedChange = EnvVarPrivacyStore::setEnabled,
            title = stringResource(R.string.env_var_privacy_toggle),
        )
    }
}

@Composable
private fun EnvironmentEntryRow(
    entry: EnvVarRepository.EnvVarEntry,
    value: String,
    revealed: Boolean,
    edit: () -> Unit,
    reveal: () -> Unit,
    copy: () -> Boolean,
    delete: () -> Unit,
) {
    val copied = rememberSenkoConfirmation(stringResource(R.string.image_copied_toast))
    val displayedValue = if (revealed) value else MASKED_VALUE
    val description = if (entry.note.isBlank()) displayedValue else "$displayedValue\n${entry.note}"
    SettingsItem(userContent = true, title = entry.key, subtitle = description, onClick = edit, trailing = {
        Row {
            RowAction(
                onClick = reveal,
                label = stringResource(if (revealed) R.string.env_var_hide_value else R.string.env_var_show_value),
                icon = if (revealed) Icons.Outlined.Visibility else Icons.Outlined.VisibilityOff,
            )
            RowAction(Icons.Outlined.ContentCopy, stringResource(R.string.common_copy), { if (copy()) copied.confirm() },
                confirmation = copied)
            RowAction(Icons.Outlined.Delete, stringResource(R.string.common_delete), delete, destructive = true)
        }
    })
}

@Composable
private fun EnvironmentPagePrompt(
    page: EnvironmentPageState,
    repository: EnvVarRepository,
    entries: List<EnvVarRepository.EnvVarEntry>,
) {
    val active = page.dialog
    if (active is EnvVarPresentation.Form) {
        EnvVarFormSheet(
            initial = active.draft,
            onDismiss = page::dismiss,
            validKey = repository::isValidKey,
            duplicateKey = repository::isDuplicateKey,
            save = { draft -> draft.save(repository::add, repository::update) },
        )
    } else if (active is EnvVarPresentation.Delete) {
        val name = entries.firstOrNull { entry -> entry.id == active.id }?.key
            ?: stringResource(R.string.env_var_generic_name)
        SenkoDialog(
            title = stringResource(R.string.env_var_delete_confirm_title, name),
            text = stringResource(R.string.env_var_delete_confirm_text),
            actions = listOf(
                SenkoDialogAction(stringResource(android.R.string.cancel), Icons.Outlined.Close, onClick = page::dismiss),
                SenkoDialogAction(stringResource(R.string.common_delete), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = {
                    repository.delete(active.id)
                    page.dismiss()
                }),
            ),
            onDismiss = page::dismiss,
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun EnvVarFormSheet(
    initial: EnvVarDraft,
    validKey: (String) -> Boolean,
    duplicateKey: (String, String?) -> Boolean,
    save: (EnvVarDraft) -> Boolean,
    onDismiss: () -> Unit,
) {
    var draft by remember(initial) { mutableStateOf(initial) }
    val isNew = initial.entryId == null
    // A refused save says so; a save that went through is not made a second time by a quick second tap.
    var saveFailed by remember(initial) { mutableStateOf(false) }
    var saved by remember(initial) { mutableStateOf(false) }
    // The value is stored as printable ASCII and tabs: what else it holds would be lost without a word.
    val valueKept = envVarValueIsStoredWhole(draft.value)

    // Both checks run for every non-empty name; neither runs for an empty one.
    val name = draft.key.trim()
    val invalid = name.isNotEmpty() && !validKey(name)
    val taken = name.isNotEmpty() && duplicateKey(name, initial.entryId)
    val note = EnvVarNameNote.of(name, invalid, taken)
    val message = when (note) {
        EnvVarNameNote.INVALID -> stringResource(R.string.env_var_error_invalid_key)
        EnvVarNameNote.TAKEN -> stringResource(R.string.env_var_error_duplicate)
        EnvVarNameNote.MANAGED -> stringResource(R.string.env_var_note_managed)
        null -> null
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(bottom = 32.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            // A senko://settings/environments link can open this sheet filled in: an overlay must not save it.
            com.usesenko.app.ui.components.ObscuredTouchGuard.Guard()
            Text(
                text = stringResource(if (isNew) R.string.env_var_form_add_title else R.string.env_var_form_edit_title),
                style = MaterialTheme.typography.titleMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
            )
            TextFieldRow(
                value = draft.key,
                // A name has no white space: it is dropped as it is typed, so the field shows what is saved.
                onValueChange = { draft = draft.copy(key = envVarNameAsTyped(it)); saveFailed = false },
                label = stringResource(R.string.env_var_field_name),
                supportingText = message,
                // A name the app sets is allowed (on purpose), only explained.
                isError = note == EnvVarNameNote.INVALID || note == EnvVarNameNote.TAKEN,
                monospace = true,
            )
            // Masked until its eye is tapped: a stored value is not readable on opening, a typed one not while typing.
            SecretFieldRow(
                value = draft.value,
                onValueChange = { draft = draft.copy(value = it); saveFailed = false },
                label = stringResource(R.string.env_var_field_value),
                singleLine = false,
                maxLines = 3,
                identity = initial,
                showLabel = stringResource(R.string.env_var_show_value),
                hideLabel = stringResource(R.string.env_var_hide_value),
            )
            if (!valueKept) {
                Text(
                    stringResource(R.string.env_var_error_value_chars),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.error,
                    modifier = Modifier.padding(horizontal = 16.dp),
                )
            }
            TextFieldRow(
                value = draft.note,
                onValueChange = { draft = draft.copy(note = it); saveFailed = false },
                label = stringResource(R.string.env_var_field_note),
                placeholder = stringResource(R.string.env_var_field_note_placeholder),
                singleLine = true,
            )
            if (saveFailed) {
                Text(
                    stringResource(R.string.env_var_save_failed),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.error,
                    modifier = Modifier.padding(horizontal = 16.dp),
                )
            }
            Row(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End),
            ) {
                SenkoActionButton(stringResource(R.string.common_cancel), Icons.Outlined.Close, onDismiss, kind = SenkoActionKind.Secondary)
                SenkoActionButton(
                    stringResource(if (isNew) R.string.env_var_add else R.string.common_save),
                    if (isNew) Icons.Outlined.Add else Icons.Outlined.Check,
                    onClick = {
                        if (!saved) {
                            saved = save(draft)
                            saveFailed = !saved
                            if (saved) onDismiss()
                        }
                    },
                    enabled = name.isNotEmpty() && !invalid && !taken && valueKept,
                )
            }
        }
    }
}


/** What the editor says under a variable's name: an error, or that the app sets this name itself. */
internal enum class EnvVarNameNote {
    INVALID, TAKEN, MANAGED;

    companion object {
        fun of(name: String, invalid: Boolean, taken: Boolean): EnvVarNameNote? = when {
            invalid -> INVALID
            taken -> TAKEN
            name.isNotEmpty() && com.usesenko.app.sandbox.GuestEnvironment.isManagedName(name) -> MANAGED
            else -> null
        }
    }
}
