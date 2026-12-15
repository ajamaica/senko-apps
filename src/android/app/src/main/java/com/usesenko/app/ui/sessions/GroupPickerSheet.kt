package com.usesenko.app.ui.sessions

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CreateNewFolder
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.FolderOff
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.data.db.FolderEntity
import androidx.compose.ui.res.vectorResource
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace

/** Outcomes handled by the session view model; IDs and payloads are unchanged. */
sealed interface GroupChoice {
    data class Existing(val folderId: String) : GroupChoice
    data class Create(val name: String, val description: String?) : GroupChoice
    data object RemoveFromGroup : GroupChoice
}

/** Native editor and destinations; the caller owns requests and persistence. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun GroupPickerSheet(
    folders: List<FolderEntity>,
    memberCounts: Map<String, Int>,
    sessionCount: Int,
    anyFiled: Boolean,
    onChoose: (GroupChoice) -> Unit,
    onDismiss: () -> Unit,
    suggesting: Boolean,
    suggestFailed: Boolean,
    suggestion: SessionListViewModel.GroupSuggestion?,
    onSuggest: (() -> Unit)?,
    applyFailed: Boolean = false,
) {
    var name by remember { mutableStateOf(TextFieldValue()) }
    var description by remember { mutableStateOf(TextFieldValue()) }
    val proposal = suggestion as? SessionListViewModel.GroupSuggestion.Create
    LaunchedEffect(proposal) {
        proposal?.let {
            name = TextFieldValue(it.name, TextRange(it.name.length))
            it.description?.take(FolderEntity.DESC_MAX_CHARS)?.let { text ->
                description = TextFieldValue(text, TextRange(text.length))
            }
        }
    }
    val submittedName = name.text.trim()
    val existing = folders.firstOrNull {
        submittedName.isNotEmpty() && it.name.trim().equals(submittedName, ignoreCase = true)
    }
    val titleId = if (sessionCount > 1) {
        if (anyFiled) R.string.group_picker_title_change_n else R.string.group_picker_title_move_n
    } else {
        if (anyFiled) R.string.group_picker_title_change else R.string.group_picker_title_move
    }
    val failedMessage = stringResource(R.string.group_apply_failed)
    val view = LocalView.current
    // Said aloud when it appears, whatever has focus; the line itself is pinned above the list, so it is on screen.
    LaunchedEffect(applyFailed) { if (applyFailed) view.announceForAccessibility(failedMessage) }
    ModalBottomSheet(onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        if (applyFailed) {
            Text(failedMessage, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.error,
                modifier = Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp)
                    .semantics { liveRegion = LiveRegionMode.Polite }.testTag("group-picker-apply-failed"))
        }
        LazyColumn(
            modifier = Modifier.fillMaxWidth().heightIn(max = 640.dp).imePadding().testTag("group-picker-list"),
            contentPadding = PaddingValues(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            editorItems(titleId, sessionCount, name, { name = it }, description, { description = it })
            proposalItems(existing, suggestion as? SessionListViewModel.GroupSuggestion.Merge, onChoose,
                suggest = onSuggest, suggesting = suggesting, suggestFailed = suggestFailed,
                canCreate = submittedName.isNotEmpty() && existing == null,
                create = { onChoose(GroupChoice.Create(submittedName, description.text.trim().ifEmpty { null })) })
            destinationItems(folders, memberCounts, anyFiled, onChoose)
        }
    }
}

private fun LazyListScope.editorItems(
    titleId: Int,
    sessionCount: Int,
    name: TextFieldValue,
    onName: (TextFieldValue) -> Unit,
    description: TextFieldValue,
    onDescription: (TextFieldValue) -> Unit,
) {
    item("title") {
        Text(stringResource(titleId, sessionCount), style = MaterialTheme.typography.titleLarge,
            modifier = Modifier.padding(horizontal = 20.dp).semantics { heading() }.testTag("group-picker-title"))
    }
    item("name") {
        SenkoField(stringResource(R.string.group_new_name_hint), name, onName,
            modifier = Modifier.padding(horizontal = SenkoSpace.s20).testTag("group-picker-name"))
    }
    item("description") {
        SenkoField(stringResource(R.string.group_desc_hint), description,
            { onDescription(it.copy(text = it.text.take(FolderEntity.DESC_MAX_CHARS))) },
            modifier = Modifier.padding(horizontal = SenkoSpace.s20).testTag("group-picker-description"))
    }
}

private fun LazyListScope.proposalItems(
    duplicate: FolderEntity?,
    merge: SessionListViewModel.GroupSuggestion.Merge?,
    onChoose: (GroupChoice) -> Unit,
    suggest: (() -> Unit)?,
    suggesting: Boolean,
    suggestFailed: Boolean,
    canCreate: Boolean,
    create: () -> Unit,
) {
    duplicate?.let { folder ->
        item("duplicate") {
            GroupDestination(stringResource(R.string.group_duplicate_exists, folder.name),
                stringResource(R.string.group_duplicate_hint), "group-picker-duplicate",
                { DestinationIcon(Icons.Outlined.WarningAmber) }) { onChoose(GroupChoice.Existing(folder.id)) }
        }
    }
    merge?.let { target ->
        item("proposal") {
            GroupDestination(stringResource(R.string.group_suggest_merge, target.folderName), null, "group-picker-merge",
                { SenkoMark(Modifier.size(SenkoIconSize.large)) }) { onChoose(GroupChoice.Existing(target.folderId)) }
        }
    }
    item("actions") {
        FlowRow(Modifier.fillMaxWidth().padding(horizontal = 20.dp),
            horizontalArrangement = Arrangement.SpaceBetween) {
            // Senko's own suggestion, so it carries the ember mark; the spinner replaces it while busy.
            suggest?.let { request ->
                SenkoActionButton(stringResource(if (suggestFailed) R.string.group_suggest_failed else R.string.group_suggest),
                    ImageVector.vectorResource(R.drawable.senko_mark), request, kind = SenkoActionKind.Secondary,
                    loading = suggesting, emberIcon = true,
                    modifier = Modifier.testTag("group-picker-suggest"))
            }
            SenkoActionButton(stringResource(R.string.group_create), Icons.Outlined.CreateNewFolder, create, enabled = canCreate,
                modifier = Modifier.testTag("group-picker-create"))
        }
    }
}

private fun LazyListScope.destinationItems(
    folders: List<FolderEntity>,
    memberCounts: Map<String, Int>,
    anyFiled: Boolean,
    onChoose: (GroupChoice) -> Unit,
) {
    if (anyFiled || folders.isNotEmpty()) {
        item("destinations") {
            Text(stringResource(R.string.group_section_header), style = MaterialTheme.typography.titleSmall,
                modifier = Modifier.padding(horizontal = 20.dp).semantics { heading() })
        }
    }
    if (anyFiled) item("remove") {
        GroupDestination(stringResource(R.string.group_none), stringResource(R.string.group_none_subtitle), "group-picker-remove",
            { DestinationIcon(Icons.Outlined.FolderOff) }) { onChoose(GroupChoice.RemoveFromGroup) }
    }
    items(folders, key = { "folder:${it.id}" }) { folder ->
        val count = memberCounts[folder.id] ?: 0
        val detail = folder.description?.takeIf(String::isNotBlank) ?: stringResource(
            if (count > 0) R.string.group_n_chats else R.string.group_empty, count)
        GroupDestination(folder.name, detail, "group-picker-folder:${folder.id}", { DestinationIcon(Icons.Outlined.Folder) }) {
            onChoose(GroupChoice.Existing(folder.id))
        }
    }
}

@Composable
private fun SenkoMark(modifier: Modifier) {
    Icon(painterResource(R.drawable.senko_mark), contentDescription = null, modifier = modifier,
        tint = MaterialTheme.colorScheme.primary)
}

@Composable
private fun DestinationIcon(icon: ImageVector) = Icon(icon, contentDescription = null)

@Composable
private fun GroupDestination(title: String, detail: String?, tag: String, leading: @Composable () -> Unit, choose: () -> Unit) {
    ListItem(
        headlineContent = { Text(title) },
        supportingContent = detail?.let { { Text(it) } },
        leadingContent = leading,
        modifier = Modifier.clickable(role = Role.Button, onClick = choose).testTag(tag),
    )
}
