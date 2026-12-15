package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.LLMError
import okhttp3.Call
import okhttp3.Request
import org.json.JSONObject

/** A default-format probe may fall back once. Explicit caller formats are never probed. */
internal class OpenAIImageExchange(
    private val calls: Call.Factory,
    private val mapError: (Int, String) -> Throwable,
    private val info: (String) -> Unit,
    private val warn: (String) -> Unit,
) {
    fun execute(endpoint: String, explicitFormat: Boolean, request: (Boolean) -> Request): JSONObject {
        val first = attempt(request(!explicitFormat))
        val reply = if (!explicitFormat && first.rejectsDefaultFormat()) {
            info("[ModelUseRoute] $endpoint rejected b64_json — retrying without response_format")
            attempt(request(false))
        } else first
        if (reply.status !in 200..299) {
            warn("[ModelUseRoute] $endpoint HTTP ${reply.status} bodyLen=${reply.body.length}")
            throw mapError(reply.status, reply.body)
        }
        return try { JSONObject(reply.body) } catch (error: Exception) {
            // A JSON parser's message quotes the text it was given; the error names the failure's class and position only.
            throw LLMError.ProviderError("$endpoint returned non-JSON body: ${com.usesenko.app.util.SecretRedaction.parseFailure(error)} (${reply.body.length} chars)")
        }
    }

    private fun attempt(request: Request): Reply = com.usesenko.app.network.CredentialRedirects.mapped { calls.newCall(request).execute() }.use {
        Reply(it.code, it.body?.string().orEmpty())
    }

    private data class Reply(val status: Int, val body: String) {
        fun rejectsDefaultFormat(): Boolean = status == 400 &&
            (body.lowercase().contains("response_format") || body.contains("b64_json"))
    }
}
