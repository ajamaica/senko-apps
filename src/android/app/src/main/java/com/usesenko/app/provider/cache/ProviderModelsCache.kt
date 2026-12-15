package com.usesenko.app.provider

import android.content.Context
import com.usesenko.app.data.model.LLMModel

internal class ProviderModelsCache(private val namespace: String, private val ttlMs: Long = DEFAULT_TTL_MS) {
    private val disk = ModelDiskCache("models-cache/$namespace", ttlMs)
    fun load(context: Context, cacheKey: String): List<LLMModel>? = disk.load(context, cacheKey)
    fun save(context: Context, cacheKey: String, models: List<LLMModel>) = disk.save(context, cacheKey, models)
    fun invalidate(context: Context, cacheKey: String) = disk.invalidate(context, cacheKey)

    companion object {
        const val DEFAULT_TTL_MS = 604800000L
    }
}
