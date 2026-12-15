package com.usesenko.app.provider

import android.content.Context
import android.util.Log
import com.usesenko.app.data.model.LLMModel
import java.io.File
import java.util.concurrent.TimeUnit
import okhttp3.OkHttpClient

/** Android context and scheduling boundary for the shared model registry. */
object ModelsDevApi {
    @Volatile private var context: Context? = null
    private val source = ModelCatalogSource(
        cacheFile = { context?.let { File(it.cacheDir, "models-dev-cache/api.json") } },
        bundle = { context?.assets?.open("models-dev-api.json") },
        client = OkHttpClient.Builder().connectTimeout(15, TimeUnit.SECONDS).readTimeout(15, TimeUnit.SECONDS).build(),
        endpoint = "https://models.dev/api.json",
    )
    private val store = ModelCatalogStore(
        source = source,
        enqueue = { work -> Thread(work).apply { isDaemon = true }.start() },
        onFailure = { operation, error -> Log.w("ModelsDevApi", "$operation failed: ${error.message}") },
    )

    fun init(context: Context) { this.context = context.applicationContext }
    fun fetchModels(forBaseURL: String): List<LLMModel> = store.snapshot()?.modelsForBaseURL(forBaseURL).orEmpty()
    fun enrichModel(model: LLMModel): LLMModel = store.enrich(model)
    fun enrichModels(models: List<LLMModel>): List<LLMModel> = store.enrich(models)
    fun registrySnapshot(): Map<String, ProviderEntry> = store.snapshot()?.registry.orEmpty()

    data class ProviderEntry(val id: String, val name: String?, val api: String?, val models: Map<String, ModelDevEntry>)
    data class ModelDevEntry(
        val id: String,
        val name: String?,
        val family: String?,
        val contextWindow: Int?,
        val maxOutputTokens: Int?,
        val reasoning: Boolean?,
        val interleavedField: String?,
        val inputModalities: List<String>?,
        val outputModalities: List<String>?,
        val reasoningEffortValues: List<String>?,
        val declaresNoEffortTiers: Boolean = false,
        val releaseDate: String?,
        val outputCost: Double?,
    )
}
