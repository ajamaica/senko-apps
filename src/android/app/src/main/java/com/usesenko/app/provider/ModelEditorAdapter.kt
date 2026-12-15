package com.usesenko.app.provider

import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ModelOverrides

internal object ModelEditorAdapter {
    fun snapshot(entry: ModelEntry): ModelEditorPolicy.Entry {
        val base = entry.baseModel
        val edits = entry.overrides
        return ModelEditorPolicy.Entry(
            ModelEditorPolicy.Model(base.id, base.displayName, base.contextWindow, base.maxOutputTokens,
                base.supportsReasoning, base.inputModalities.orEmpty(), base.outputModalities.orEmpty()),
            ModelEditorPolicy.Overrides(edits.displayName, edits.contextWindow, edits.maxOutputTokens,
                edits.supportsReasoning, edits.inputModalities, edits.outputModalities), entry.isCustom, entry.isHidden)
    }

    fun apply(patch: ModelEditorPolicy.Patch, entry: ModelEntry): ModelEntry {
        val changes = patch.overrides
        val overrides = if (patch.reset) ModelOverrides() else entry.overrides.copy(
            displayName = changes.displayName, contextWindow = changes.contextWindow,
            maxOutputTokens = changes.maxOutputTokens, supportsReasoning = changes.supportsReasoning,
            inputModalities = changes.inputs, outputModalities = changes.outputs,
        )
        return entry.copy(baseModel = entry.baseModel.copy(id = patch.modelId), overrides = overrides, isHidden = patch.hidden)
    }
}
