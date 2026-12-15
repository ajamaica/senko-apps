package com.usesenko.app.data

import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.MediaType.Companion.toMediaType
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.TimeUnit

data class ServiceIntegration(
    val id: String,
    val name: String,
    val summary: String,
    val credentialKeys: List<String>,
    val tokenURL: String,
    val manageURL: String,
    val permissionsHelp: String,
    val skillID: String,
    val skillPath: String,
    val serverURLKey: String? = null,
) {
    val environmentKeys get() = credentialKeys + listOfNotNull(serverURLKey)
    fun effectiveKey(values: Map<String, String>): String? =
        credentialKeys.firstOrNull { !values[it].isNullOrBlank() }

    companion object {
        fun catalog(context: Context): List<ServiceIntegration> =
            context.assets.open("integrations/catalog.json").bufferedReader().use { parseCatalog(it.readText()) }

        fun parseCatalog(content: String): List<ServiceIntegration> {
            val array = JSONArray(content)
            return (0 until array.length()).map { index ->
                val item = array.getJSONObject(index)
                val keys = item.getJSONArray("credentialKeys")
                ServiceIntegration(
                    id = item.getString("id"), name = item.getString("name"), summary = item.getString("summary"),
                    credentialKeys = (0 until keys.length()).map { keys.getString(it) },
                    tokenURL = item.getString("tokenURL"), manageURL = item.getString("manageURL"),
                    permissionsHelp = item.getString("permissionsHelp"), skillID = item.getString("skillID"),
                    skillPath = item.getString("skillPath"),
                    serverURLKey = item.optString("serverURLKey").takeIf { it.isNotBlank() },
                )
            }
        }

        fun cleanToken(input: String): String {
            val token = input.trim()
            require(token.isNotEmpty() && token.length <= 1024 && token.all { it.code in 33..126 }) {
                "Paste a valid access token without spaces or line breaks."
            }
            return token
        }
    }
}

/** No shared interceptors, logging, cookies, cache, or redirects on credential requests. */
class IntegrationConnectionClient {
    private val client = OkHttpClient.Builder()
        .followRedirects(false).followSslRedirects(false)
        .callTimeout(25, TimeUnit.SECONDS).connectTimeout(15, TimeUnit.SECONDS)
        .build()

    suspend fun check(integration: ServiceIntegration, token: String, server: String = "", allowHTTP: Boolean = false): String = withContext(Dispatchers.IO) {
        val request = request(integration, token, server, allowHTTP)
        val response = try { client.newCall(request).execute() }
        catch (_: java.io.IOException) { throw IllegalStateException("Couldn’t reach ${integration.name}. Check your connection and server address, then try again.") }
        response.use { account(it.body?.string().orEmpty(), it.code, integration) }
    }

    companion object {
        fun serverURL(input: String, allowHTTP: Boolean): String {
            val clean = input.trim()
            val uri = runCatching { java.net.URI(clean) }.getOrNull()
            require(uri != null && !uri.host.isNullOrBlank() && uri.rawUserInfo == null &&
                uri.rawQuery == null && uri.rawFragment == null && uri.rawPath in listOf("", "/") &&
                (uri.port == -1 || uri.port in 1..65535) &&
                (uri.scheme == "https" || (uri.scheme == "http" && allowHTTP))) {
                "Enter a server address such as https://home.example.com or http://homeassistant.local:8123, without a path or login details. Enable local HTTP only if you trust the network."
            }
            return clean.trimEnd('/')
        }

        fun request(integration: ServiceIntegration, token: String, server: String = "", allowHTTP: Boolean = false): Request {
            val clean = ServiceIntegration.cleanToken(token)
            val url = when (integration.id) {
                "github" -> "https://api.github.com/user"
                "notion" -> "https://api.notion.com/v1/users/me"
                "todoist" -> "https://api.todoist.com/api/v1/user"
                "linear" -> "https://api.linear.app/graphql"
                "airtable" -> "https://api.airtable.com/v0/meta/whoami"
                "gitlab" -> "https://gitlab.com/api/v4/user"
                "home_assistant" -> serverURL(server, allowHTTP) + "/api/"
                else -> error("This integration is not supported yet.")
            }
            return Request.Builder().url(url)
                .header("Accept", "application/json").header("User-Agent", "Senko")
                .apply {
                    if (integration.id == "gitlab") header("PRIVATE-TOKEN", clean)
                    else header("Authorization", if (integration.id == "linear") clean else "Bearer $clean")
                    if (integration.id == "linear") post("""{"query":"query SenkoConnection { viewer { id name } }"}""".toRequestBody("application/json".toMediaType()))
                    if (integration.id == "github") header("X-GitHub-Api-Version", "2026-03-10")
                    if (integration.id == "notion") header("Notion-Version", "2026-03-11")
                }.build()
        }

        fun checkStatus(status: Int, name: String = "GitHub") {
            when (status) {
                200 -> Unit
                401 -> error("$name didn’t accept this token. It may have expired or been revoked.")
                403, 429 -> error("$name restricted this check. Check access permissions or try again after the rate limit resets.")
                in 300..399 -> error("This address redirects elsewhere. Use the final server address; your token was not forwarded.")
                else -> error("$name couldn’t verify the connection. Check the address and try again.")
            }
        }

        fun account(body: String, status: Int, integration: ServiceIntegration): String {
            checkStatus(status, integration.name)
            val json = runCatching { JSONObject(body) }.getOrNull()
            if (integration.id == "linear" && (json?.optJSONArray("errors")?.length() ?: 0) > 0) {
                error("Linear couldn’t verify this key. Check its permissions and try again. Rate limits may also apply.")
            }
            fun JSONObject.text(key: String): String? = (opt(key) as? String)?.takeIf { it.isNotBlank() }
            val account = when (integration.id) {
                "linear" -> json?.optJSONObject("data")?.optJSONObject("viewer")?.let { viewer ->
                    if (viewer.text("id") != null) viewer.text("name") else null
                }
                "todoist" -> if (json?.text("id") != null) json.text("full_name") else null
                "airtable" -> json?.text("id")?.takeIf { it.startsWith("usr") && it.length > 3 }
                "gitlab" -> if (json?.opt("id") is Number) json.text("username")?.let { "@$it" } else null
                "github" -> json?.optString("login")?.takeIf { it.isNotBlank() }?.let { "@$it" }
                "notion" -> if (json?.optString("object") == "user" && !json.optString("id").isNullOrBlank())
                    json.optString("name").takeIf { it.isNotBlank() && it != "null" } ?: "Notion" else null
                "home_assistant" -> if (json?.optString("message") == "API running.") "Home Assistant" else null
                else -> null
            }
            return account?.take(100) ?: error("${integration.name} returned an unexpected response.")
        }
    }
}
