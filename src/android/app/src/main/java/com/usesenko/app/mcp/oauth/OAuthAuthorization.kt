package com.usesenko.app.mcp.oauth

import android.content.Context
import android.net.Uri
import androidx.browser.customtabs.CustomTabsIntent
import java.io.IOException
import java.net.URLEncoder
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import okhttp3.Call
import okhttp3.Callback
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import org.json.JSONObject

class MCPOAuthController(private val context: Context) {
    sealed class Result {
        object Success : Result()
        object Cancelled : Result()
        data class Failed(val message: String) : Result()
    }

    suspend fun authorize(server: String, serverUrl: String?, oauth: MCPOAuthConfig): Result {
        currentCoroutineContext().ensureActive()
        if (!oauth.isConfigured) return Result.Failed("OAuth is not fully configured (client id + endpoints required).")
        val proof = McpPkce.newPkce()
        val redirect = oauth.redirectUri ?: DEFAULT_REDIRECT_URI
        val resource = McpPkce.canonicalResourceUri(serverUrl)
        return withContext(Dispatchers.IO) {
            val listener = try { OAuthCallbackListener(LOOPBACK_PORT) } catch (error: IOException) {
                return@withContext Result.Failed("Could not start the OAuth callback listener.")
            }
            listener.use {
                try {
                    withContext(Dispatchers.Main) {
                        CustomTabsIntent.Builder().build().launchUrl(context, Uri.parse(McpPkce.buildAuthorizationUrl(
                            oauth.authorizationEndpoint, oauth.clientId, redirect, proof, resource, oauth.scopes,
                        )))
                    }
                } catch (error: CancellationException) {
                    throw error
                } catch (_: Exception) {
                    return@withContext Result.Failed("Could not open the browser for OAuth authorization.")
                }
                val parameters = try { listener.receive() } catch (error: CancellationException) {
                    throw error
                } catch (_: Exception) {
                    return@withContext Result.Failed("Could not read the OAuth callback.")
                }
                if (parameters["state"] != listOf(proof.state)) {
                    return@withContext Result.Failed("State mismatch in the OAuth callback.")
                }
                if (listOf("code", "error").any { (parameters[it]?.size ?: 0) > 1 }) {
                    return@withContext Result.Failed("Duplicate parameters in the OAuth callback.")
                }
                parameters["error"]?.firstOrNull()?.let { error ->
                    return@withContext if (error == "access_denied") Result.Cancelled
                    else Result.Failed("OAuth authorization failed: $error")
                }
                val code = parameters["code"]?.singleOrNull()?.takeIf { it.isNotEmpty() }
                    ?: return@withContext Result.Failed("The OAuth callback returned no authorization code.")
                exchange(server, oauth, code, redirect, proof.verifier, resource)
            }
        }
    }

    private suspend fun exchange(
        server: String, oauth: MCPOAuthConfig, code: String, redirect: String, verifier: String, resource: String?,
    ): Result = try {
        val body = buildTokenExchangeBody(code, redirect, oauth.clientId, verifier,
            MCPOAuthStore.clientSecret(context, server), resource)
        val request = Request.Builder().url(oauth.tokenEndpoint)
            .post(body.toRequestBody("application/x-www-form-urlencoded; charset=utf-8".toMediaType())).build()
        val (status, content) = tokenResponse(request)
        val document = if (status in 200..299) runCatching { JSONObject(content) }.getOrNull() else null
        if (status !in 200..299) Result.Failed(tokenFailure(status, content))
        else if (document == null) Result.Failed(unreadableTokenAnswer(content))
        else {
            val access = document.opt("access_token") as? String
            if (access.isNullOrEmpty()) Result.Failed("Token endpoint returned no access_token.")
            else {
                val refreshValue = document.opt("refresh_token")
                if (refreshValue != null && refreshValue !== JSONObject.NULL && refreshValue !is String) {
                    Result.Failed("Token endpoint returned an invalid refresh_token.")
                } else {
                    val seconds = document.optLong("expires_in", 0)
                    val now = System.currentTimeMillis()
                    val expires = when {
                        seconds <= 0 -> 0L
                        seconds > (Long.MAX_VALUE - now) / 1000L -> Long.MAX_VALUE
                        else -> now + seconds * 1000L
                    }
                    currentCoroutineContext().ensureActive()
                    MCPOAuthStore.setTokens(context, server, MCPOAuthStore.StoredTokens(access, refreshValue as? String, expires))
                    Result.Success
                }
            }
        }
    } catch (error: CancellationException) { throw error }
    catch (error: Exception) { Result.Failed("Token exchange failed: ${error.message}") }

    private suspend fun tokenResponse(request: Request): Pair<Int, String> = suspendCancellableCoroutine { pending ->
        val call = transport.newCall(request)
        pending.invokeOnCancellation { call.cancel() }
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) { pending.resumeWithException(e) }
            override fun onResponse(call: Call, response: Response) {
                try { response.use { pending.resume(it.code to (if (it.isSuccessful) it.body?.string().orEmpty() else com.usesenko.app.provider.FailureText.read(it))) } }
                catch (error: Exception) { pending.resumeWithException(error) }
            }
        })
    }

    companion object {
        const val LOOPBACK_PORT: Int = 54546
        const val DEFAULT_REDIRECT_URI: String = "http://localhost:54546/callback"
        internal val transport = OkHttpClient.Builder().connectTimeout(30, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS).addNetworkInterceptor(com.usesenko.app.network.CredentialRedirects.Guard).build()

        /** The status and the endpoint's OAuth error (RFC 6749), masked; the answer itself is never shown. */
        internal fun tokenFailure(status: Int, content: String): String =
            com.usesenko.app.provider.FailureText.message(content, com.usesenko.app.provider.FailureText.Shape.OAUTH)
                ?.let { "Token exchange failed ($status): $it" } ?: "Token exchange failed ($status)"

        /** A 2xx answer that is not JSON. Android's parser quotes the text in its message, so its message is not used. */
        internal fun unreadableTokenAnswer(content: String): String =
            "Token exchange failed: the answer was not JSON (${content.length} characters)."

        internal fun buildTokenExchangeBody(
            code: String, redirect: String, clientId: String, verifier: String, clientSecret: String?, resource: String?,
        ): String {
            val fields = linkedMapOf("grant_type" to "authorization_code", "code" to code,
                "redirect_uri" to redirect, "client_id" to clientId, "code_verifier" to verifier)
            if (!clientSecret.isNullOrEmpty()) fields["client_secret"] = clientSecret
            if (!resource.isNullOrEmpty()) fields["resource"] = resource
            return fields.entries.joinToString("&") { (key, value) -> "$key=${URLEncoder.encode(value, "UTF-8")}" }
        }
    }
}
