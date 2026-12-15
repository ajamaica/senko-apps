package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ModelOverrides
import com.usesenko.app.data.model.ThinkingLevel
import org.junit.Assert.*
import org.junit.Test

class ModelEditorAdapterTest {
    private fun entry() = ModelEntry("instance", LLMModel(id = "sample", displayName = "Catalog", provider = "Sample",
        contextWindow = 8192, maxOutputTokens = 1024, supportsReasoning = true,
        inputModalities = listOf("image"), outputModalities = listOf("audio")),
        overrides = ModelOverrides(maxThinkingLevel = ThinkingLevel.HIGH), isCustom = true,
        uuid = "stable", userModifiedAt = 123)

    @Test fun savePreservesCatalogAndUneditedCeiling() {
        val entry = entry()
        val snapshot = ModelEditorAdapter.snapshot(entry)
        val draft = ModelEditorPolicy.evaluate("seed", snapshot).draft.copy(modelId = "renamed",
            displayName = "  User  ", contextWindowText = "20000", thinking = false, hidden = true)
        val result = ModelEditorAdapter.apply(ModelEditorPolicy.evaluate("save", snapshot, draft).patch!!, entry)
        assertEquals(entry.baseModel.copy(id = "renamed"), result.baseModel)
        assertEquals(entry.uuid, result.uuid)
        assertEquals(entry.providerInstanceId, result.providerInstanceId)
        assertEquals(entry.userModifiedAt, result.userModifiedAt)
        assertEquals(ThinkingLevel.HIGH, result.overrides.maxThinkingLevel)
        assertEquals("User", result.model.displayName)
        assertEquals(20000, result.model.contextWindow)
        assertEquals(false, result.model.supportsReasoning)
        assertTrue(result.isHidden)
    }

    @Test fun resetClearsAllOverridesAndUnhidesWithoutChangingBaseOrIdentity() {
        val entry = entry().copy(isHidden = true)
        val snapshot = ModelEditorAdapter.snapshot(entry)
        val draft = ModelEditorPolicy.evaluate("seed", snapshot).draft.copy(modelId = "unsaved")
        val result = ModelEditorAdapter.apply(ModelEditorPolicy.evaluate("reset", snapshot, draft).patch!!, entry)
        assertEquals(entry.copy(overrides = ModelOverrides(), isHidden = false), result)
    }

    @Test fun aBuiltinIdStaysFixedAndInvalidNumbersClearOverrides() {
        val entry = entry().copy(isCustom = false)
        val snapshot = ModelEditorAdapter.snapshot(entry)
        val draft = ModelEditorPolicy.evaluate("seed", snapshot).draft.copy(modelId = "ignored",
            contextWindowText = "2147483648", maxTokensText = "-1")
        val result = ModelEditorAdapter.apply(ModelEditorPolicy.evaluate("save", snapshot, draft).patch!!, entry)
        assertEquals("sample", result.baseModel.id)
        assertNull(result.overrides.contextWindow)
        assertNull(result.overrides.maxOutputTokens)
    }
}
