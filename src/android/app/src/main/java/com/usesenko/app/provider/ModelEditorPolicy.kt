package com.usesenko.app.provider

/** Native form state and edit decisions. Persistence remains with the repository. */
internal object ModelEditorPolicy {
    data class Model(
        val id: String, val displayName: String,
        val contextWindow: Int? = null, val maxOutputTokens: Int? = null,
        val supportsReasoning: Boolean? = null,
        val inputs: List<String> = emptyList(), val outputs: List<String> = emptyList(),
    )
    data class Overrides(
        val displayName: String? = null, val contextWindow: Int? = null,
        val maxOutputTokens: Int? = null, val supportsReasoning: Boolean? = null,
        val inputs: List<String>? = null, val outputs: List<String>? = null,
    )
    data class Entry(val base: Model, val overrides: Overrides, val custom: Boolean, val hidden: Boolean)
    data class Draft(
        val modelId: String, val displayName: String, val contextWindowText: String,
        val maxTokensText: String, val thinking: Boolean, val hidden: Boolean,
        val modalities: List<Boolean>,
    )
    data class Patch(val modelId: String, val hidden: Boolean, val reset: Boolean, val overrides: Overrides)
    data class Reply(val draft: Draft, val exceedsLimit: Boolean, val patch: Patch?)
    private val inputNames = listOf("image", "pdf", "audio", "video")
    private val outputNames = listOf("image", "audio")

    fun evaluate(operation: String, entry: Entry, draft: Draft? = null): Reply {
        if (operation == "seed") return initial(entry).let { Reply(it, exceedsLimit(it, entry), null) }
        requireNotNull(draft)
        require(draft.modalities.size == 6)
        return when (operation) {
            "review" -> Reply(draft, exceedsLimit(draft, entry), null)
            "reset" -> Reply(initial(entry.copy(overrides = Overrides(), hidden = false)), false,
                Patch(entry.base.id, false, true, Overrides()))
            "save" -> Reply(draft, exceedsLimit(draft, entry), changes(draft, entry))
            else -> throw IllegalArgumentException("Unknown editor action")
        }
    }

    private fun initial(entry: Entry): Draft {
        fun toggles(names: List<String>, values: List<String>): List<Boolean> {
            val enabled = values.map { it.lowercase().removeSuffix("_input").removeSuffix("_output") }.toSet()
            return names.map { it in enabled }
        }
        val base = entry.base
        val edits = entry.overrides
        return Draft(base.id, edits.displayName ?: base.displayName, edits.contextWindow?.toString() ?: "",
            edits.maxOutputTokens?.toString() ?: "", edits.supportsReasoning ?: base.supportsReasoning ?: false,
            entry.hidden, toggles(inputNames, edits.inputs ?: base.inputs) + toggles(outputNames, edits.outputs ?: base.outputs))
    }

    private fun exceedsLimit(draft: Draft, entry: Entry): Boolean {
        val limit = entry.base.maxOutputTokens ?: return false
        return draft.maxTokensText.trim().toIntOrNull()?.let { it > limit } ?: false
    }

    private fun changes(draft: Draft, entry: Entry): Patch {
        fun number(text: String): Int? = text.trim().toIntOrNull()?.takeIf { it > 0 }
        val inputs = inputNames.filterIndexed { index, _ -> draft.modalities[index] }
        val outputs = outputNames.filterIndexed { index, _ -> draft.modalities[index + 4] }
        val name = draft.displayName.trim()
        return Patch(if (entry.custom) draft.modelId else entry.base.id, draft.hidden, false,
            Overrides(displayName = name.takeUnless { it.isEmpty() || it == entry.base.displayName },
                contextWindow = number(draft.contextWindowText), maxOutputTokens = number(draft.maxTokensText),
                supportsReasoning = draft.thinking.takeUnless { it == (entry.base.supportsReasoning ?: false) },
                inputs = inputs.takeUnless { it.toSet() == entry.base.inputs.toSet() },
                outputs = outputs.takeUnless { it.toSet() == entry.base.outputs.toSet() }))
    }
}
