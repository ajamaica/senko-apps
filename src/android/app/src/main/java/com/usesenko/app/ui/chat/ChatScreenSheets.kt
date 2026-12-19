package com.usesenko.app.ui.chat

// [T-android-split-chat] Model picker sheet host plus the small sheets / badges ChatScreen shows.
// Moved verbatim out of ChatScreen(); state the block writes, or reads from
// a long-lived lambda, is passed as MutableState so those reads stay live.

import kotlinx.coroutines.launch
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.CameraAlt
import androidx.compose.material.icons.filled.PhotoLibrary
import com.usesenko.app.R
import com.usesenko.app.ui.components.ModelPickerSelection
import androidx.compose.material.icons.filled.Check
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.theme.SenkoRadius
import androidx.compose.material3.Surface
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.rememberScrollState
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.theme.SenkoIconSize

@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
internal fun ChatModelPickerHost(
    /** The picker's Model Groups "Edit"; null hides it (no route to the groups screen, as in an editor's panel). */
    onModelGroupsClick: (() -> Unit)?,
    providerRepository: ProviderRepository,
    showModelPickerState: androidx.compose.runtime.MutableState<Boolean>,
    viewModel: ChatViewModel,
) {
    val availableGroups by viewModel.availableGroups.collectAsState()
    val selectedGroupId by viewModel.selectedGroupId.collectAsState()
    var showModelPicker by showModelPickerState
    if (!showModelPicker) return

    val config by providerRepository.config.collectAsState()
    val activeEntryId by viewModel.activeEntryId.collectAsState()
    var pending by remember { mutableStateOf<PendingNonTextSelection?>(null) }

    val imageLabel = stringResource(R.string.model_picker_modality_image)
    val audioLabel = stringResource(R.string.model_picker_modality_audio)
    val videoLabel = stringResource(R.string.model_picker_modality_video)

    /** The output kind that makes [model] a poor agent driver, or null for a text model. */
    fun nonTextLabel(model: LLMModel): String? {
        val outputs = model.outputModalities?.map { it.lowercase() } ?: return null
        return when {
            "image" in outputs -> imageLabel
            "audio" in outputs -> audioLabel
            "video" in outputs -> videoLabel
            else -> null
        }
    }

    fun entryFor(id: String): ModelEntry? = config.modelEntries.firstOrNull { it.id == id }

    val excludedSlots = setOfNotNull(config.voiceInputGroupId, config.voiceOutputGroupId, config.visionGroupId)
    val groups = availableGroups.filter { ModelPickerSelection.isSelectableChatGroup(it, excludedSlots) }
    val chatConfig = config.copy(modelEntries = config.modelEntries.filter { ModelPickerSelection.isChatCapable(it) }.toMutableList())
    val effectiveSelectedGroupId = ModelPickerSelection.effectiveGroupId(selectedGroupId, config.modelGroups)
    val effectiveDefaultGroupId = ModelPickerSelection.effectiveGroupId(config.defaultPrimaryGroupId, config.modelGroups)
    val defaultEntryId = if (effectiveDefaultGroupId == null) {
        config.modelGroups.firstOrNull { it.id == config.defaultPrimaryGroupId }?.memberEntryIds?.firstOrNull()
    } else null
    val effectiveActiveEntryId = activeEntryId
        ?: config.modelGroups.firstOrNull { it.id == (selectedGroupId ?: config.defaultPrimaryGroupId) }?.memberEntryIds?.firstOrNull()

    ModelPickerSheet(
        groups = groups,
        recommendedLayout = false,
        selectedGroupId = effectiveSelectedGroupId,
        activeEntryId = effectiveActiveEntryId,
        defaultPrimaryGroupId = effectiveDefaultGroupId,
        defaultEntryId = defaultEntryId,
        headerNote = stringResource(R.string.model_picker_chat_scope_note),
        config = chatConfig,
        providerRepository = providerRepository,
        onSelectGroup = { groupId ->
            val first = availableGroups.firstOrNull { it.id == groupId }
                ?.memberEntryIds
                ?.firstNotNullOfOrNull(::entryFor)
            val label = first?.let { nonTextLabel(it.model) }
            if (first != null && label != null) {
                pending = PendingNonTextSelection.Group(groupId, modelDisplayName = first.model.displayName, modalityLabel = label)
            } else {
                viewModel.selectGroup(groupId)
                showModelPicker = false
            }
        },
        onSelectGroupEntry = { groupId, entryId ->
            val entry = entryFor(entryId)
            val label = entry?.let { nonTextLabel(it.model) }
            if (entry != null && label != null) {
                pending = PendingNonTextSelection.GroupEntry(
                    groupId,
                    entryId,
                    modelDisplayName = entry.model.displayName,
                    modalityLabel = label,
                )
            } else {
                viewModel.selectGroupEntry(groupId, entryId)
                showModelPicker = false
            }
        },
        onSelectEntry = { entryId ->
            val entry = entryFor(entryId)
            val label = entry?.let { nonTextLabel(it.model) }
            if (entry != null && label != null) {
                pending = PendingNonTextSelection.Entry(entryId, modelDisplayName = entry.model.displayName, modalityLabel = label)
            } else {
                val managedGroup = config.modelGroups.firstOrNull { it.id == ModelPickerSelection.MANAGED_DEFAULT_GROUP_ID }
                if (entry?.providerInstanceId == ModelPickerSelection.MANAGED_INSTANCE_ID &&
                    managedGroup?.memberEntryIds == listOf(entryId)) {
                    viewModel.selectGroup(managedGroup.id)
                } else {
                    viewModel.selectEntry(entryId)
                }
                showModelPicker = false
            }
        },
        onDismiss = { showModelPicker = false },
        onEditGroups = onModelGroupsClick?.let { open ->
            {
                // Close first so the sheet does not linger behind the pushed screen.
                showModelPicker = false
                open()
            }
        },
    )

    pending?.let { choice ->
        // Warns that a model with image, audio or video output usually cannot drive an Agent task.
        // "Choose another" only drops the warning; the picker stays open.
        SenkoDialog(
            title = stringResource(R.string.model_picker_non_text_warning_title),
            text = stringResource(R.string.model_picker_non_text_warning_body, choice.modelDisplayName, choice.modalityLabel, choice.modalityLabel),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.model_picker_non_text_warning_choose_other), Icons.Default.Close) { pending = null },
                SenkoDialogAction(stringResource(R.string.model_picker_non_text_warning_use_anyway), Icons.Default.Check, SenkoActionKind.Primary) {
                    viewModel.applyPendingChoice(choice)
                    pending = null
                    showModelPicker = false
                },
            ),
            onDismiss = { pending = null },
        )
    }
}



/** Applies the selection the non-text warning held back. */
private fun ChatViewModel.applyPendingChoice(choice: PendingNonTextSelection) = when (choice) {
    is PendingNonTextSelection.Group -> selectGroup(choice.groupId)
    is PendingNonTextSelection.GroupEntry -> selectGroupEntry(choice.groupId, choice.entryId)
    is PendingNonTextSelection.Entry -> selectEntry(choice.entryId)
}

@Composable
internal fun ChatMenuHeading(title: String) {
    Text(title, Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
        style = MaterialTheme.typography.labelMedium, color = ChatColors.secondaryText)
}

/** Native attachment choices; close the sheet before opening a system picker. */
@OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
internal fun AttachmentSourceSheet(
    onDismiss: () -> Unit,
    onCamera: () -> Unit,
    onPhotos: () -> Unit,
    onFiles: () -> Unit,
) {
    val state = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    var selecting by remember { mutableStateOf(false) }
    fun choose(action: () -> Unit) {
        if (selecting) return
        selecting = true
        scope.launch {
            state.hide()
            onDismiss()
            action()
        }
    }
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = state,
        modifier = Modifier.windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal)),
        containerColor = MaterialTheme.colorScheme.background,
    ) {
        Column(
            Modifier.widthIn(max = 520.dp).fillMaxWidth().align(Alignment.CenterHorizontally)
                .verticalScroll(rememberScrollState()).padding(horizontal = 24.dp).padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(stringResource(R.string.chat_attach_sheet_title), style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(bottom = 4.dp))
            listOf(
                Triple(stringResource(R.string.chat_attach_take_photo), Icons.Default.CameraAlt, onCamera),
                Triple(stringResource(R.string.chat_attach_choose_photos_videos), Icons.Default.PhotoLibrary, onPhotos),
                Triple(stringResource(R.string.chat_attach_add_file), Icons.Default.Description, onFiles),
            ).forEach { (title, icon, action) ->
                Surface(onClick = { choose(action) }, enabled = !selecting,
                    shape = RoundedCornerShape(SenkoRadius.lg), color = MaterialTheme.colorScheme.surfaceContainer,
                    modifier = Modifier.fillMaxWidth()) {
                    Row(Modifier.heightIn(min = 56.dp).padding(horizontal = 16.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Icon(icon, null, Modifier.size(SenkoIconSize.large), tint = MaterialTheme.colorScheme.primary)
                        Text(title, style = MaterialTheme.typography.bodyLarge)
                    }
                }
            }
        }
    }
}
