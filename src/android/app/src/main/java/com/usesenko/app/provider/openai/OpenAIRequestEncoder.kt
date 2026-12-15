package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.data.model.hasImageInput
import com.usesenko.app.provider.thinking.ThinkingRequestPolicy
import java.security.MessageDigest
import java.util.UUID
import org.json.JSONArray
import org.json.JSONObject

/** Options captured for one request, independent of credentials and HTTP transport. */
internal data class OpenAIRequestPolicy(
    val model: LLMModel,
    val auth: Auth,
    val openRouter: Boolean,
    val mistral: Boolean,
    val fastMode: Boolean,
    val priorityCapable: Boolean,
    val offEffort: String?,
    val extraBody: Map<String, Any?>,
) {
    enum class Auth { API_KEY, CODEX, OAUTH_COMPAT, MANAGED }

    val oauth get() = auth != Auth.API_KEY
    val managed get() = auth == Auth.MANAGED
    val lowerModel = model.id.lowercase()

    fun reasoning(level: ThinkingLevel): JSONObject? {
        if (mistral) return null
        val effort = level.takeIf { it.isEnabled }?.let(ThinkingRequestPolicy::wireEffort)
        if (effort != null || oauth) {
            return JSONObject()
                .put("effort", ThinkingRequestPolicy.clampForModel(effort ?: "low", lowerModel))
                .put("summary", "auto")
        }
        // Only known off tiers are sent. MiMo/Agnes retain their default behavior.
        return offEffort?.takeIf {
            model.supportsReasoning == true && !lowerModel.contains("mimo") && !lowerModel.contains("agnes")
        }?.let { JSONObject().put("effort", it) }
    }

    fun serviceTier(responses: Boolean): String? =
        if (fastMode && (priorityCapable || (responses && lowerModel.contains("gpt")))) "priority" else null

    fun finish(body: JSONObject): JSONObject {
        if (auth == Auth.CODEX || extraBody.isEmpty()) return body
        extraBody.forEach { (key, value) -> body.put(key, value ?: JSONObject.NULL) }
        // Overrides are verbatim, but may never redirect a request to another model.
        return body.put("model", model.id)
    }
}

internal data class OpenAIRequestInput(
    val messages: List<LLMMessage>,
    val systemPrompt: String?,
    val maxTokens: Int,
    val stream: Boolean,
    val images: List<LLMMessage.ImagePart>,
    val tools: List<AgentToolDefinition>,
    val thinking: ThinkingLevel,
)

/** Endpoint envelopes share policy; each endpoint retains its own history and tool shape. */
internal class OpenAIRequestEncoder(
    private val policy: OpenAIRequestPolicy,
    private val chatImageURL: (ByteArray, String) -> String,
    private val responsesImage: (ByteArray, String, String?) -> JSONObject,
    private val applyChatThinking: (JSONObject, ThinkingLevel, Int) -> Unit,
    private val reportRenamedIds: (Int) -> Unit,
) {
    fun chat(input: OpenAIRequestInput, temperature: Double?): JSONObject {
        val tokens = if (policy.managed) {
            input.maxTokens.coerceIn(1, policy.model.maxOutputTokens ?: 4096)
        } else input.maxTokens
        val body = envelope(input, responses = false)
            .put(if (policy.openRouter) "max_tokens" else "max_completion_tokens", tokens)
        temperature?.let { body.put("temperature", it) }
        if (input.stream && !policy.openRouter) {
            body.put("stream_options", JSONObject().put("include_usage", true))
        }
        if (!policy.mistral && !policy.managed) {
            applyChatThinking(body, input.thinking, input.maxTokens)
        }
        if (policy.openRouter && policy.lowerModel.startsWith("anthropic/")) {
            body.put("cache_control", JSONObject().put("type", "ephemeral"))
        }
        attachTools(body, input.tools, AgentToolDefinition::toOpenAIJson)
        val reasoning = policy.model.supportsReasoning
        val history = ChatHistoryEncoder(
            supportsImages = policy.model.hasImageInput,
            echoReasoning = !policy.mistral && reasoning != false && (input.thinking.isEnabled || reasoning == true),
            capToolId = ChatToolCallIds::cap,
            imageURL = chatImageURL,
        ).encode(input.messages, input.systemPrompt, input.images)
        val renamed = ChatToolCallIds.deduplicate(history)
        if (renamed > 0) reportRenamedIds(renamed)
        return policy.finish(body.put("messages", history))
    }

    fun responses(input: OpenAIRequestInput): JSONObject {
        val body = envelope(input, responses = true)
            .put("store", false)
            .put("parallel_tool_calls", true)
            .put("prompt_cache_key", promptCacheKey(input.messages))
        if (policy.oauth) body.put("include", JSONArray().put("reasoning.encrypted_content"))
        policy.reasoning(input.thinking)?.let { body.put("reasoning", it) }
        if (!policy.oauth && input.maxTokens > 0) body.put("max_output_tokens", input.maxTokens)
        input.systemPrompt?.let { body.put("instructions", it) }
        attachTools(body, input.tools, AgentToolDefinition::toResponsesJson)
        val history = ResponsesHistoryEncoder(policy.model.hasImageInput, responsesImage)
            .encode(input.messages, input.images)
        return policy.finish(body.put("input", history))
    }

    private fun envelope(input: OpenAIRequestInput, responses: Boolean): JSONObject =
        JSONObject().put("model", policy.model.id).put("stream", input.stream).also { body ->
            policy.serviceTier(responses)?.let { body.put("service_tier", it) }
        }

    private fun attachTools(
        body: JSONObject,
        tools: List<AgentToolDefinition>,
        encode: (AgentToolDefinition) -> JSONObject,
    ) {
        if (tools.isEmpty()) return
        body.put("tools", JSONArray(tools.map(encode))).put("tool_choice", "auto")
    }

    private fun promptCacheKey(messages: List<LLMMessage>): String {
        val firstText = messages.asSequence().filter { it.role == LLMMessage.Role.USER }
            .map { message ->
                message.contentParts.filterIsInstance<AgentContentPart.Text>().joinToString("") { it.text }
                    .ifEmpty { message.content }
            }.firstOrNull { it.isNotEmpty() }
        val key = if (firstText == null) UUID.randomUUID().toString().lowercase()
        else MessageDigest.getInstance("SHA-256").digest(firstText.toByteArray(Charsets.UTF_8))
            .take(16).joinToString("") { "%02x".format(it) }
        return "senko-$key"
    }
}
