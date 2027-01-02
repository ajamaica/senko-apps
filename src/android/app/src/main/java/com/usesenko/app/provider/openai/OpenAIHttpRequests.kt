package com.usesenko.app.provider.openai

import com.usesenko.app.provider.applyUserAgentOverride
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody

/** HTTP construction shared by text, image and raw calls. Credentials are supplied per call. */
internal class OpenAIHttpRequests(
    private val azure: Boolean,
    private val headers: Map<String, String>,
    private val userAgent: String?,
) {
    fun post(
        url: String,
        body: RequestBody,
        token: String,
        overrides: Map<String, String>,
        json: Boolean,
    ): Request = finish(Request.Builder().url(url).post(body), token, overrides, json)

    fun finish(
        builder: Request.Builder,
        token: String,
        overrides: Map<String, String>,
        json: Boolean,
        brandedUserAgent: Boolean = true,
    ): Request {
        if (token.isNotEmpty()) {
            val name = if (azure) "api-key" else "Authorization"
            builder.header(name, if (azure) token else "Bearer $token")
        }
        if (json) builder.header("Content-Type", "application/json")
        // Case-insensitive replacement is delegated to OkHttp, in precedence order.
        for (layer in listOf(headers, overrides)) layer.forEach { (name, value) -> builder.header(name, value) }
        if (brandedUserAgent) builder.applyUserAgentOverride(userAgent)
        return builder.build()
    }

    fun codex(body: String, token: String, version: String, account: String?): Request = codex(jsonBody(body), token, version, account)

    fun codex(body: RequestBody, token: String, version: String, account: String?): Request =
        Request.Builder()
            .url("https://chatgpt.com/backend-api/codex/responses")
            .post(body)
            .apply {
                // Codex uses its client identity and intentionally ignores generic header overrides.
                mapOf(
                    "Authorization" to "Bearer $token",
                    "Version" to version,
                    "Openai-Beta" to "responses=experimental",
                    "User-Agent" to "codex_cli_rs/$version (Android; arm64)",
                    "Originator" to "codex_cli_rs",
                ).forEach { (name, value) -> header(name, value) }
                account?.let { header("Chatgpt-Account-Id", it) }
            }
            .applyUserAgentOverride(userAgent, defaultUserAgent = null)
            .build()

    companion object {
        private val jsonType = "application/json".toMediaType()

        // The byte-array overload preserves a bare media type and an exact UTF-8 length.
        fun jsonBody(serialized: String): RequestBody = serialized.toByteArray(Charsets.UTF_8).toRequestBody(jsonType)

        /** [body] written straight to the bytes the request sends (JsonBytes). */
        fun jsonBody(body: org.json.JSONObject): RequestBody = com.usesenko.app.provider.JsonBytes.of(body).toRequestBody(jsonType)
    }
}
