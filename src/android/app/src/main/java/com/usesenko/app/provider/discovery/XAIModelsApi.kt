package com.usesenko.app.provider.xai

import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.provider.ModelsDevApi

object XAIModelsApi {
    fun fetchModelsOAuth(): List<LLMModel> {
        val models = LLMModel.allXAI
        AppLogger.info("XAIModelsApi", "xAI OAuth model list (${models.size} models): ${models.joinToString(", ") { it.id }}")
        return ModelsDevApi.enrichModels(models)
    }
}
