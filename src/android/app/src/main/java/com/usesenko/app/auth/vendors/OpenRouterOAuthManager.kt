package com.usesenko.app.auth

import android.content.Context
import android.net.Uri
import com.usesenko.app.data.repository.ProviderRepository
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.Request
import org.json.JSONObject

object OpenRouterOAuthManager {
    suspend fun login(context: Context, instanceId: String, providerRepository: ProviderRepository): String {
        val bytes = ByteArray(96).also { SecureRandom().nextBytes(it) }
        val encoder = Base64.getUrlEncoder().withoutPadding()
        val verifier = encoder.encodeToString(bytes)
        val challenge = encoder.encodeToString(MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray(Charsets.US_ASCII)))
        val url: (Int) -> String = { port -> Uri.parse("https://openrouter.ai/auth").buildUpon()
            .appendQueryParameter("callback_url", "http://localhost:$port/callback")
            .appendQueryParameter("code_challenge", challenge).appendQueryParameter("code_challenge_method", "S256")
            .appendQueryParameter("_nc", System.currentTimeMillis().toString()).build().toString() }
        val (code, _) = VendorOAuth.callback(context, 3000, url, fallback = listOf(3001, 3002), newTask = true)
        return withContext(Dispatchers.IO) {
            val body = JSONObject().put("code", code).put("code_verifier", verifier).put("code_challenge_method", "S256")
            val request = Request.Builder().url("https://openrouter.ai/api/v1/auth/keys")
                .header("Content-Type", "application/json").header("HTTP-Referer", "https://senko.computer").header("X-Title", "Senko App")
                .post(VendorOAuth.json(body)).build()
            OAuthManager.httpClient.newCall(request).execute().use { response ->
                if (!response.isSuccessful) throw OAuthManager.tokenExchangeFailure(response.code, com.usesenko.app.provider.FailureText.read(response))
                val raw = response.body?.string().orEmpty()
                JSONObject(raw).getString("key").also { providerRepository.saveApiKey(instanceId, it) }
            }
        }
    }
    fun isAuthenticated(instanceId: String, providerRepository: ProviderRepository): Boolean = providerRepository.loadApiKey(instanceId) != null
    fun logout(instanceId: String, providerRepository: ProviderRepository) { providerRepository.deleteApiKey(instanceId) }
}
