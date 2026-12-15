package com.usesenko.app.debug

import android.content.Context
import com.usesenko.app.data.model.*
import com.usesenko.app.data.repository.ProviderRepository
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import com.usesenko.app.provider.gemini.GeminiRequests.geminiKey
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import java.util.concurrent.TimeUnit
import java.util.UUID

/** Provider changes retain the repository's persistence and refresh behavior. */
object ProviderMutationMethods {
    fun instancesCreate(context: Context, params: JSONObject): JSONObject {
        val repository = ProviderRPCValues.repository(context)
        val typeName = ProviderRPCValues.required(params, "providerType")
        val type = ProviderType.entries.firstOrNull { it.name == typeName }
            ?: throw RPCException(-32602, "Unknown providerType: $typeName")
        val label = ProviderRPCValues.required(params, "label")
        val credentialName = params.optString("credentialType", "apiKey").ifEmpty { "apiKey" }
        val credential = ProviderCredential.entries.firstOrNull { it.name == credentialName }
            ?: throw RPCException(-32602, "Unknown credentialType: $credentialName")
        val userAgent = nonEmptyString(params, "customUserAgent")
        if (credential == ProviderCredential.oauth && userAgent != null) rejectOAuthUserAgent()
        val instance = ProviderInstance(
            id = UUID.randomUUID().toString(), label = label, providerType = type, credentialType = credential,
            isEnabled = params.optBoolean("isEnabled", true),
            customBaseURL = nonEmptyString(params, "customBaseURL"),
            appendV1Suffix = params.optBoolean("appendV1Suffix", true),
            customUserAgent = userAgent,
            useResponsesAPI = params.optBoolean("useResponsesAPI", false)
        )
        repository.addInstance(instance)
        if (!params.optBoolean("seedBuiltInModels", true)) {
            repository.entriesFor(instance.id).toList().forEach { repository.removeEntry(it.id) }
        }
        (nonEmptyString(params, "apiKey") ?: nonEmptyString(params, "oauthToken"))
            ?.let { repository.saveApiKey(instance.id, it) }
        return JSONObject().put("instance", ProviderRPCValues.instance(repository, instance))
    }

    fun instancesUpdate(context: Context, params: JSONObject): JSONObject {
        val repository = ProviderRPCValues.repository(context)
        val current = ProviderRPCValues.instance(repository, ProviderRPCValues.required(params, "instanceId"))
        if (current.credentialType == ProviderCredential.oauth && params.has("customUserAgent")) rejectOAuthUserAgent()
        val mode = if (params.has("imageEndpointMode")) {
            when (val name = params.optString("imageEndpointMode", "")) {
                "auto" -> ImageEndpointMode.auto
                "images_generations", "imagesGenerations" -> ImageEndpointMode.imagesGenerations
                "chat_completions", "chatCompletions" -> ImageEndpointMode.chatCompletions
                else -> throw RPCException(-32602, "imageEndpointMode must be auto | images_generations | chat_completions (got '$name')")
            }
        } else current.imageEndpointMode
        val changed = current.copy(
            label = params.optString("label", current.label),
            isEnabled = params.optBoolean("isEnabled", current.isEnabled),
            customBaseURL = if (params.has("customBaseURL")) nullableString(params, "customBaseURL") else current.customBaseURL,
            customUserAgent = if (params.has("customUserAgent")) nullableString(params, "customUserAgent") else current.customUserAgent,
            appendV1Suffix = params.optBoolean("appendV1Suffix", current.appendV1Suffix),
            useResponsesAPI = params.optBoolean("useResponsesAPI", current.useResponsesAPI),
            imageEndpointMode = mode,
            imageEndpointResolved = if (params.has("imageEndpointMode") && mode != ImageEndpointMode.auto) null else current.imageEndpointResolved
        )
        repository.updateInstance(changed)
        for (key in listOf("apiKey", "oauthToken")) {
            if (params.has(key)) {
                val secret = nonEmptyString(params, key)
                if (secret == null) repository.deleteApiKey(changed.id) else repository.saveApiKey(changed.id, secret)
            }
        }
        return JSONObject().put("instance", ProviderRPCValues.instance(repository, changed))
    }

    fun instancesDelete(context: Context, params: JSONObject): JSONObject {
        val repository = ProviderRPCValues.repository(context)
        val id = ProviderRPCValues.required(params, "instanceId")
        confirm(params, "an instance")
        ProviderRPCValues.instance(repository, id)
        val count = repository.entriesFor(id).size
        repository.removeInstance(id)
        return JSONObject().put("instanceId", id).put("deleted", true).put("deletedModelEntries", count)
    }

    suspend fun instancesTest(context: Context, params: JSONObject): JSONObject {
        val repository = ProviderRPCValues.repository(context)
        val instance = ProviderRPCValues.instance(repository, ProviderRPCValues.required(params, "instanceId"))
        return withContext(Dispatchers.IO) {
            val started = System.nanoTime()
            val key = repository.usableApiKey(instance)
            val request = connectionTestRequest(instance.providerType, instance.customBaseURL, key)
            val timeout = params.optLong("timeoutMs", 10_000).coerceIn(1_000, 30_000)
            val client = connectionTestClient(timeout)
            try {
                client.newCall(request).execute().use { response ->
                    val result = JSONObject().put("ok", response.isSuccessful).put("httpStatus", response.code)
                        .put("latencyMs", (System.nanoTime() - started) / 1_000_000).put("error", JSONObject.NULL)
                    if (response.isSuccessful) {
                        val body = response.body?.string().orEmpty()
                        val data = runCatching { JSONObject(body).let { it.optJSONArray("data") ?: it.optJSONArray("models") } }.getOrNull()
                        if (data != null) result.put("reachableModelCount", data.length())
                    }
                    result
                }
            } catch (error: Exception) {
                JSONObject().put("ok", false).put("httpStatus", JSONObject.NULL)
                    .put("latencyMs", (System.nanoTime() - started) / 1_000_000)
                    .put("error", JSONObject().put("code", "network").put("message", error.message ?: JSONObject.NULL))
            }
        }
    }

    internal fun connectionTestClient(timeoutMs: Long): OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(timeoutMs, TimeUnit.MILLISECONDS).readTimeout(timeoutMs, TimeUnit.MILLISECONDS)
        .addNetworkInterceptor(com.usesenko.app.network.CredentialRedirects.Guard).build()

    /** The request `provider.instances.test` sends: the instance's model list, with its key. */
    internal fun connectionTestRequest(type: ProviderType, customBaseURL: String?, key: String?): Request {
        val base = (customBaseURL ?: when (type) {
            ProviderType.anthropic -> "https://api.anthropic.com"
            ProviderType.gemini -> "https://generativelanguage.googleapis.com"
            ProviderType.openRouter -> "https://openrouter.ai/api/v1"
            ProviderType.xAI -> "https://api.x.ai"
            ProviderType.kimiCode -> "https://api.kimi.com/coding"
            ProviderType.openAI, ProviderType.openAIResponses -> "https://api.openai.com"
            else -> ""
        }).trimEnd('/')
        val path = when (type) {
            // A base that already names the version (a relay's `/v1beta`) is not given it twice.
            ProviderType.gemini -> if (base.endsWith("/v1beta")) "/models" else "/v1beta/models"
            ProviderType.openRouter -> "/models"
            ProviderType.anthropic, ProviderType.openAI, ProviderType.openAIResponses,
            ProviderType.xAI, ProviderType.kimiCode -> if (base.endsWith("/v1")) "/models" else "/v1/models"
            else -> ""
        }
        val request = Request.Builder().url(base + path)
        when (type) {
            ProviderType.anthropic -> {
                if (!key.isNullOrEmpty()) request.header("x-api-key", key)
                request.header("anthropic-version", "2023-06-01")
            }
            ProviderType.openAI, ProviderType.openAIResponses, ProviderType.openRouter,
            ProviderType.xAI, ProviderType.kimiCode -> if (!key.isNullOrEmpty()) request.header("Authorization", "Bearer $key")
            ProviderType.gemini -> request.geminiKey(key)
            else -> Unit
        }
        return request.build()
    }

    fun modelsAdd(context: Context, params: JSONObject): JSONObject {
        val repository = ProviderRPCValues.repository(context)
        val instance = ProviderRPCValues.instance(repository, ProviderRPCValues.required(params, "instanceId"))
        val id = ProviderRPCValues.required(params, "modelId")
        val input = listOf("image" to "supportsImageInput", "audio" to "supportsAudioInput",
            "video" to "supportsVideoInput", "pdf" to "supportsPDFInput")
            .filter { params.optBoolean(it.second, false) }.map { it.first }.takeIf { it.isNotEmpty() }
        val output = listOf("image").takeIf { params.optBoolean("supportsImageOutput", false) }
        val model = LLMModel(
            id = id, displayName = params.optString("displayName", "").ifEmpty { id.replace(Regex("[-_/]"), " ").split(' ').joinToString(" ") { word -> word.replaceFirstChar { it.titlecase() } } },
            provider = instance.providerType.displayName,
            contextWindow = optionalInt(params, "contextWindow"), maxOutputTokens = optionalInt(params, "maxOutputTokens"),
            supportsReasoning = if (params.isNull("supportsReasoning")) null else params.optBoolean("supportsReasoning"),
            inputModalities = input, outputModalities = output
        )
        val entry = ModelEntry(providerInstanceId = instance.id, baseModel = model, isCustom = true)
        repository.addEntry(entry)
        return ProviderRPCValues.entry(entry)
    }

    fun modelsUpdate(context: Context, params: JSONObject): JSONObject {
        val repository = ProviderRPCValues.repository(context)
        val entry = ProviderRPCValues.entry(repository, ProviderRPCValues.required(params, "entryId"))
        if (params.has("modelId") && !entry.isCustom) throw RPCException(-32602, "built-in model ID is immutable")
        val overrides = entry.overrides.copy(
            displayName = if (params.has("displayName")) nullableString(params, "displayName") else entry.overrides.displayName,
            contextWindow = if (params.has("contextWindow")) optionalInt(params, "contextWindow")?.takeIf { it > 0 } else entry.overrides.contextWindow,
            maxOutputTokens = if (params.has("maxOutputTokens")) optionalInt(params, "maxOutputTokens")?.takeIf { it > 0 } else entry.overrides.maxOutputTokens
        )
        val updated = entry.copy(
            baseModel = if (params.has("modelId")) entry.baseModel.copy(id = params.optString("modelId", "")) else entry.baseModel,
            overrides = overrides, isHidden = params.optBoolean("isHidden", entry.isHidden)
        )
        repository.updateEntry(updated)
        return ProviderRPCValues.entry(updated)
    }

    fun modelsDelete(context: Context, params: JSONObject): JSONObject {
        val repository = ProviderRPCValues.repository(context)
        val id = ProviderRPCValues.required(params, "entryId")
        confirm(params, "an entry")
        val entry = ProviderRPCValues.entry(repository, id)
        if (!entry.isCustom) throw RPCException(-32602, "Built-in entries can't be deleted — set isHidden=true via provider.models.update instead")
        repository.removeEntry(id)
        return JSONObject().put("entryId", id).put("deleted", true)
    }

    suspend fun modelsRefresh(context: Context, params: JSONObject): JSONObject {
        val repository = ProviderRPCValues.repository(context)
        val instance = ProviderRPCValues.instance(repository, ProviderRPCValues.required(params, "instanceId"))
        val previous = repository.entriesFor(instance.id).map { it.model.id }.toSet()
        val started = System.nanoTime()
        try { repository.refreshModels(instance) } catch (error: Exception) {
            throw RPCException(-32000, "refreshModels failed: ${error.message}")
        }
        val current = repository.entriesFor(instance.id)
        val ids = current.map { it.model.id }.toSet()
        return JSONObject().put("instanceId", instance.id).put("added", (ids - previous).size)
            .put("disappeared", (previous - ids).size).put("total", current.size)
            .put("durationMs", (System.nanoTime() - started) / 1_000_000)
    }

    fun modelsSetAgentLoop(context: Context, params: JSONObject): JSONObject {
        val repository = ProviderRPCValues.repository(context)
        val id = ProviderRPCValues.required(params, "entryId")
        requireLoopFlag(params)
        ProviderRPCValues.entry(repository, id)
        val included = params.optBoolean("inLoop", false)
        val entries = repository.config.value.agentLoopModelEntryIds
        repository.setAgentLoopEntryIds(if (included) (entries + id).distinct() else entries.filter { it != id })
        return JSONObject().put("entryId", id).put("inLoop", included)
    }

    fun groupsCreate(context: Context, params: JSONObject): JSONObject {
        val repository = ProviderRPCValues.repository(context)
        val group = ModelGroup(
            name = ProviderRPCValues.required(params, "name"), memberEntryIds = members(repository, params),
            strategy = RoutingStrategy.entries.firstOrNull { it.name == params.optString("strategy") } ?: RoutingStrategy.fallback,
            fallbackStrategy = FallbackStrategy.entries.firstOrNull { it.name == params.optString("fallbackStrategy") } ?: FallbackStrategy.default
        )
        repository.addGroup(group)
        return JSONObject().put("group", ProviderRPCValues.group(repository, group))
    }

    fun groupsUpdate(context: Context, params: JSONObject): JSONObject {
        val repository = ProviderRPCValues.repository(context)
        val group = ProviderRPCValues.group(repository, ProviderRPCValues.required(params, "groupId"))
        val name = if (params.has("name")) params.optString("name", "") else group.name
        if (name.isEmpty()) throw RPCException(-32602, "Group name must be non-empty")
        val updated = group.copy(
            name = name,
            memberEntryIds = if (params.has("memberEntryIds")) members(repository, params) else group.memberEntryIds,
            strategy = if (params.has("strategy")) RoutingStrategy.entries.firstOrNull { it.name == params.optString("strategy") } ?: RoutingStrategy.fallback else group.strategy,
            fallbackStrategy = if (params.has("fallbackStrategy")) FallbackStrategy.entries.firstOrNull { it.name == params.optString("fallbackStrategy") } ?: FallbackStrategy.default else group.fallbackStrategy
        )
        repository.updateGroup(updated)
        return JSONObject().put("group", ProviderRPCValues.group(repository, updated))
    }

    fun groupsDelete(context: Context, params: JSONObject): JSONObject {
        val repository = ProviderRPCValues.repository(context)
        val id = ProviderRPCValues.required(params, "groupId")
        confirm(params, "a group")
        ProviderRPCValues.group(repository, id)
        val wasDefault = repository.defaultPrimaryGroupId == id
        repository.removeGroup(id)
        return JSONObject().put("groupId", id).put("deleted", true).put("wasDefault", wasDefault)
    }

    fun groupsSetDefault(context: Context, params: JSONObject): JSONObject {
        val repository = ProviderRPCValues.repository(context)
        if (!params.has("groupId")) throw RPCException(-32602, "Missing 'groupId' param")
        val id = nullableString(params, "groupId")
        if (id != null) ProviderRPCValues.group(repository, id)
        repository.defaultPrimaryGroupId = id
        return JSONObject().put("defaultGroupId", id ?: JSONObject.NULL)
    }

    fun groupsSetAgentLoop(context: Context, params: JSONObject): JSONObject {
        val repository = ProviderRPCValues.repository(context)
        val id = ProviderRPCValues.required(params, "groupId")
        requireLoopFlag(params)
        ProviderRPCValues.group(repository, id)
        val included = params.optBoolean("inLoop", false)
        val groups = repository.config.value.agentLoopGroupIds
        repository.setAgentLoopGroupIds(if (included) (groups + id).distinct() else groups.filter { it != id })
        return JSONObject().put("groupId", id).put("inLoop", included)
    }

    private fun nullableString(params: JSONObject, key: String): String? = if (params.isNull(key)) null else nonEmptyString(params, key)
    private fun nonEmptyString(params: JSONObject, key: String): String? = params.optString(key, "").takeIf { it.isNotEmpty() }
    private fun rejectOAuthUserAgent(): Nothing = throw RPCException(-32602,
        "Custom User-Agent is only supported for third-party API-key providers. OAuth providers (Anthropic/Codex) use their own authentication UA and cannot be overridden.")
    private fun optionalInt(params: JSONObject, key: String): Int? = if (params.isNull(key)) null else params.optInt(key)
    private fun confirm(params: JSONObject, what: String) {
        if (!params.optBoolean("confirm", false)) throw RPCException(-32602, "Pass confirm=true to delete $what")
    }
    private fun requireLoopFlag(params: JSONObject) {
        if (!params.has("inLoop")) throw RPCException(-32602, "Missing 'inLoop' param")
    }
    private fun members(repository: ProviderRepository, params: JSONObject): MutableList<String> {
        val array = params.optJSONArray("memberEntryIds") ?: return mutableListOf()
        val known = repository.config.value.modelEntries.map { it.id }.toSet()
        return (0 until array.length()).map { array.optString(it) }.filter { it in known }.toMutableList()
    }
}
