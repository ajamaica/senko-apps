package com.usesenko.app.debug

import android.content.Context
import com.usesenko.app.SenkoApp
import com.usesenko.app.data.model.*
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.ui.components.QuickTestKind
import com.usesenko.app.ui.components.QuickTestState
import com.usesenko.app.ui.components.applicableKinds
import com.usesenko.app.ui.components.performTest
import org.json.JSONArray
import org.json.JSONObject

/** Provider inspection and probe endpoints used by the debug RPC dispatcher. */
object ProviderDebugMethods {
    fun types(): JSONObject {
        val rows = ProviderType.entries.map { type ->
            val oauth = when (type) {
                ProviderType.anthropic -> "claude"
                ProviderType.openAI -> "codex"
                else -> null
            }
            val baseURL = when (type) {
                ProviderType.anthropic -> "https://api.anthropic.com"
                ProviderType.gemini -> "https://generativelanguage.googleapis.com"
                ProviderType.openAI, ProviderType.openAIResponses -> "https://api.openai.com"
                ProviderType.openRouter -> "https://openrouter.ai/api/v1"
                ProviderType.xAI -> "https://api.x.ai/v1"
                ProviderType.kimiCode -> "https://api.kimi.com/coding/v1"
                else -> ""
            }
            JSONObject().put("id", type.name).put("displayName", type.displayName)
                .put("supportedCredentials", JSONArray(if (oauth == null) listOf("apiKey") else listOf("apiKey", "oauth")))
                .put("oauthFlow", oauth ?: JSONObject.NULL)
                .put("customBaseURLSupported", oauth != null)
                .put("appendV1SuffixConfigurable", oauth != null)
                .put("defaultBaseURL", baseURL)
                .put("builtInModelIds", JSONArray(type.builtInModels.map { it.id }))
        }
        return JSONObject().put("types", JSONArray(rows))
    }

    fun instancesList(context: Context, params: JSONObject): JSONObject {
        val repository = ProviderRPCValues.repository(context)
        val rows = repository.instances.filter { params.optBoolean("includeDisabled", true) || it.isEnabled }
            .map { ProviderRPCValues.instance(repository, it, includeImageEndpoints = true) }
        return JSONObject().put("count", rows.size).put("instances", JSONArray(rows))
    }

    fun modelsList(context: Context, params: JSONObject): JSONObject {
        val repository = ProviderRPCValues.repository(context)
        val instance = ProviderRPCValues.instance(repository, ProviderRPCValues.required(params, "instanceId"))
        val rows = repository.entriesFor(instance.id).filter { params.optBoolean("includeHidden", false) || !it.isHidden }
            .map { ProviderRPCValues.entry(it) }
        return JSONObject().put("instanceId", instance.id).put("instanceLabel", instance.label)
            .put("count", rows.size).put("entries", JSONArray(rows))
    }

    fun export(context: Context, params: JSONObject): JSONObject {
        val repository = ProviderRPCValues.repository(context)
        val instance = ProviderRPCValues.instance(repository, ProviderRPCValues.required(params, "instanceId"))
        val serialized = repository.exportInstanceJSON(instance.id)
            ?: throw RPCException(-32000, "Export failed for instance ${instance.id}")
        return JSONObject().put("version", 1).put("platform", "android")
            .put("exportedAt", System.currentTimeMillis()).put("instanceId", instance.id)
            .put("instanceLabel", instance.label).put("config", JSONObject(serialized))
    }

    fun `import`(context: Context, params: JSONObject): JSONObject {
        val repository = ProviderRPCValues.repository(context)
        val text = ProviderRPCValues.required(params, "configJson")
        val document = try { JSONObject(text) } catch (error: Exception) {
            throw RPCException(-32602, "Invalid configJson: ${error.message}")
        }
        val config = document.optJSONObject("config") ?: document
        val label = repository.importInstanceJSON(config.toString())
            ?: throw RPCException(-32000, "Import failed — invalid or unsupported configJson")
        val instance = repository.instances.lastOrNull { it.label == label }
            ?: throw RPCException(-32603, "Imported instance not found")
        return JSONObject().put("success", true).put("instanceId", instance.id)
            .put("instanceLabel", instance.label).put("modelEntryCount", repository.entriesFor(instance.id).size)
    }

    fun groupsList(context: Context, params: JSONObject): JSONObject {
        val repository = ProviderRPCValues.repository(context)
        val rows = repository.config.value.modelGroups.map { group ->
            ProviderRPCValues.group(repository, group).also { row ->
                if (params.optBoolean("includeMembers", true)) {
                    val members = group.memberEntryIds.mapNotNull { id ->
                        (repository.config.value.modelEntries.firstOrNull { it.id == id } ?: SystemVoiceEntries.resolve(id))?.let { entry ->
                            JSONObject().put("entryId", entry.id).put("modelId", entry.model.id)
                                .put("displayName", entry.model.displayName)
                                .put("providerLabel", repository.instance(entry.providerInstanceId)?.label ?: "")
                        }
                    }
                    row.put("members", JSONArray(members))
                }
            }
        }
        return JSONObject().put("count", rows.size).put("defaultGroupId", repository.defaultPrimaryGroupId ?: JSONObject.NULL)
            .put("groups", JSONArray(rows))
    }

    suspend fun quickTest(context: Context, params: JSONObject): JSONObject {
        val repository = ProviderRPCValues.repository(context)
        val id = params.optString("entryId", "")
        if (id.isEmpty()) throw RPCException(-32602, "Invalid params: 'entryId' is required")
        val entry = repository.config.value.modelEntries.firstOrNull { it.id == id }
            ?: SystemVoiceEntries.resolve(id)
            ?: throw RPCException(-32602, "Model entry not found: $id")
        val instance = repository.instance(entry.providerInstanceId)
        val supplied = params.optJSONArray("kinds")
        val kinds = if (supplied == null) applicableKinds(entry) else (0 until supplied.length()).mapNotNull { index ->
            when (supplied.optString(index).lowercase()) {
                "text" -> QuickTestKind.TEXT
                "transcription", "asr" -> QuickTestKind.TRANSCRIPTION
                "speechout", "speech_out", "tts" -> QuickTestKind.SPEECH_OUT
                "imagegen", "image_gen", "image" -> QuickTestKind.IMAGE_GEN
                else -> null
            }
        }
        if (kinds.isEmpty()) throw RPCException(-32602, "No applicable test kinds")
        val results = kinds.map { kind ->
            val started = System.nanoTime()
            val state = try { performTest(kind, entry, repository, context) }
                catch (error: Exception) { QuickTestState.Failure(error.message ?: error.toString()) }
            val row = JSONObject().put("kind", kind.name.lowercase())
                .put("elapsedMs", (System.nanoTime() - started) / 1_000_000)
            when (state) {
                is QuickTestState.TextReply -> row.put("status", "ok").put("detail", state.text)
                is QuickTestState.AudioReply -> row.put("status", "ok").put("detail", "audio ${state.data.size} bytes").put("bytes", state.data.size)
                is QuickTestState.ImageReply -> row.put("status", "ok").put("detail", "image ${state.data.size} bytes").put("bytes", state.data.size)
                is QuickTestState.Failure -> row.put("status", "failed").put("detail", state.message)
                else -> row.put("status", "unknown").put("detail", state.toString())
            }
            row
        }
        return JSONObject().put("entryId", id).put("modelId", entry.model.id)
            .put("displayName", entry.model.displayName).put("providerLabel", instance?.label ?: "")
            .put("results", JSONArray(results))
    }
}

/** Shared wire representations; optional values are explicit JSON nulls. */
internal object ProviderRPCValues {
    fun repository(context: Context): ProviderRepository {
        val application = context.applicationContext as? SenkoApp
            ?: throw RPCException(-32000, "SenkoApp not initialized")
        return application.providerRepository.also { it.ensureConfigLoaded() }
    }

    fun required(params: JSONObject, key: String): String = params.optString(key, "").takeIf { it.isNotEmpty() }
        ?: throw RPCException(-32602, "Missing '$key' param")

    fun instance(repository: ProviderRepository, id: String): ProviderInstance = repository.instance(id)
        ?: throw RPCException(-32602, "Instance not found: $id")

    fun entry(repository: ProviderRepository, id: String): ModelEntry = repository.config.value.modelEntries.firstOrNull { it.id == id }
        ?: throw RPCException(-32602, "Entry not found: $id")

    fun group(repository: ProviderRepository, id: String): ModelGroup = repository.group(id)
        ?: throw RPCException(-32602, "Group not found: $id")

    fun instance(repository: ProviderRepository, value: ProviderInstance, includeImageEndpoints: Boolean = false): JSONObject =
        JSONObject().put("id", value.id).put("label", value.label).put("providerType", value.providerType.name)
            .put("credentialType", value.credentialType.name).put("isEnabled", value.isEnabled).put("createdAt", value.createdAt)
            .put("customBaseURL", value.customBaseURL ?: JSONObject.NULL).put("appendV1Suffix", value.appendV1Suffix)
            .put("customUserAgent", value.customUserAgent ?: JSONObject.NULL).put("useResponsesAPI", value.useResponsesAPI)
            .put("hasCredential", repository.hasAnyCredential(value)).put("modelEntryCount", repository.entriesFor(value.id).size)
            .also { row -> if (includeImageEndpoints) row.put("imageEndpointMode", value.imageEndpointMode.name)
                .put("imageEndpointResolved", value.imageEndpointResolved?.name ?: JSONObject.NULL) }

    fun entry(value: ModelEntry): JSONObject {
        val effective = value.model
        return JSONObject().put("id", value.id).put("modelId", effective.id).put("displayName", effective.displayName)
            .put("baseModelDisplayName", value.baseModel.displayName).put("isCustom", value.isCustom).put("isHidden", value.isHidden)
            .put("contextWindow", effective.contextWindow ?: JSONObject.NULL).put("maxOutputTokens", effective.maxOutputTokens ?: JSONObject.NULL)
            .put("supportsReasoning", effective.supportsReasoning ?: JSONObject.NULL).put("userModifiedAt", value.userModifiedAt ?: JSONObject.NULL)
            .put("overrides", JSONObject().put("displayName", value.overrides.displayName ?: JSONObject.NULL)
                .put("contextWindow", value.overrides.contextWindow ?: JSONObject.NULL).put("maxOutputTokens", value.overrides.maxOutputTokens ?: JSONObject.NULL))
    }

    fun group(repository: ProviderRepository, value: ModelGroup): JSONObject = JSONObject()
        .put("id", value.id).put("name", value.name).put("memberEntryIds", JSONArray(value.memberEntryIds))
        .put("strategy", value.strategy.name).put("fallbackStrategy", value.fallbackStrategy.name)
        .put("isDefault", repository.defaultPrimaryGroupId == value.id)
        .put("inAgentLoop", value.id in repository.config.value.agentLoopGroupIds)
}
