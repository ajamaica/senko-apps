package com.usesenko.app.ui.settings

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Save
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.TextFieldRow
import com.usesenko.app.ui.settings.kit.settingsGutter
import com.usesenko.app.ui.components.SenkoActionButton

/**
 * Add a model the provider's catalogue doesn't list: its literal id and an
 * optional display name (the id is used when the name is blank). Saving adds a
 * custom [ModelEntry] to [instanceId] and returns.
 */
@Composable
fun AddCustomModelScreen(instanceId: String, providerRepository: ProviderRepository, onBack: () -> Unit) {
    val instance = providerRepository.instance(instanceId)
    if (instance == null) {
        // The provider is gone: leave once, draw nothing.
        LaunchedEffect(Unit) { onBack() }
        return
    }
    // Kept over a rotation or a theme switch, so a half-typed form is not lost.
    var modelId by rememberSaveable { mutableStateOf("") }
    var displayName by rememberSaveable { mutableStateOf("") }
    val existingIds = providerRepository.entriesFor(instanceId).map { it.baseModel.id }
    val idProblem = customModelIdProblem(modelId, existingIds)
    // Save adds the model and leaves: a second tap before the page has gone adds nothing.
    val saveOnce = remember { OnceAction() }
    fun save() = saveOnce.run {
        val model = LLMModel(
            id = modelId.trim(),
            displayName = displayName.ifBlank { modelId }.trim(),
            provider = instance.providerType.displayName,
        )
        providerRepository.addEntry(
            ModelEntry(providerInstanceId = instanceId, baseModel = model, isCustom = true),
        )
        onBack()
    }

    SettingsPage(title = stringResource(R.string.provider_detail_add_custom_model), onBack = onBack) {
        SettingsGroup(
            header = stringResource(R.string.add_provider_identity),
            footer = stringResource(R.string.add_custom_model_id_footer, instance.providerType.displayName),
        ) {
            TextFieldRow(
                value = modelId,
                onValueChange = { modelId = it },
                label = stringResource(R.string.add_custom_model_model_id),
                placeholder = stringResource(R.string.add_custom_model_eg_id_placeholder),
                supportingText = idProblem?.let { stringResource(it) },
                isError = idProblem != null,
                monospace = true,
            )
            TextFieldRow(
                value = displayName,
                onValueChange = { displayName = it },
                label = stringResource(R.string.add_custom_model_display_name_optional),
            )
        }

        SenkoActionButton(stringResource(R.string.common_save), Icons.Outlined.Save, onClick = ::save, enabled = modelId.isNotBlank() && idProblem == null, fillWidth = true, modifier = Modifier
                .settingsGutter()
                .padding(top = 20.dp)
                .fillMaxWidth())
    }
}

/**
 * Why the custom-model form cannot save [modelId] as typed, or null: an id with white space inside it (its ends are
 * trimmed on Save), or one the provider already has among its models ([existingIds]). A blank id has no message;
 * Save is simply off.
 */
internal fun customModelIdProblem(modelId: String, existingIds: Collection<String>): Int? {
    val id = modelId.trim()
    return when {
        id.any { it.isWhitespace() } -> R.string.add_custom_model_error_spaces
        id.isNotEmpty() && id in existingIds -> R.string.add_custom_model_error_duplicate
        else -> null
    }
}
