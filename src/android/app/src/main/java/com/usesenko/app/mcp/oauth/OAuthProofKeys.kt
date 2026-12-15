package com.usesenko.app.mcp.oauth

import java.net.URI
import java.net.URLDecoder
import java.net.URLEncoder
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64

/** Request correlation and proof keys for the native authorization flow. */
object McpPkce {
    data class PkceParams(val verifier: String, val challenge: String, val state: String)

    private val entropy = SecureRandom()
    private const val alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"

    fun randomUrlSafe(length: Int): String =
        String(CharArray(length) { alphabet[entropy.nextInt(alphabet.length)] })

    fun codeChallengeS256(verifier: String): String = Base64.getUrlEncoder().withoutPadding()
        .encodeToString(MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray(Charsets.UTF_8)))

    fun newPkce(): PkceParams {
        val verifier = randomUrlSafe(64)
        return PkceParams(verifier, codeChallengeS256(verifier), randomUrlSafe(24))
    }

    fun canonicalResourceUri(raw: String?): String? {
        val candidate = raw?.trim()?.takeIf { it.isNotEmpty() } ?: return null
        return try {
            val parsed = URI(candidate)
            if (parsed.scheme.isNullOrEmpty() || parsed.host.isNullOrEmpty()) null
            else candidate.substringBefore('#').let {
                if (parsed.rawQuery == null) it.trimEnd('/') else it
            }
        } catch (_: Exception) {
            null
        }
    }

    fun buildAuthorizationUrl(
        authorizationEndpoint: String,
        clientId: String,
        redirectUri: String,
        pkce: PkceParams,
        resource: String?,
        scopes: String?,
    ): String {
        val fragmentAt = authorizationEndpoint.indexOf('#')
        val fragment = if (fragmentAt < 0) "" else authorizationEndpoint.substring(fragmentAt)
        val address = authorizationEndpoint.substringBefore('#')
        val queryAt = address.indexOf('?')
        val base = address.substringBefore('?')
        val existing = if (queryAt < 0) emptyList() else address.substring(queryAt + 1).split('&')
        fun key(part: String): String = try {
            URLDecoder.decode(part.substringBefore('='), "UTF-8")
        } catch (_: IllegalArgumentException) { part.substringBefore('=') }
        val generated = linkedMapOf(
            "response_type" to "code", "client_id" to clientId, "redirect_uri" to redirectUri,
            "state" to pkce.state, "code_challenge" to pkce.challenge, "code_challenge_method" to "S256",
        )
        val names = existing.map(::key).toSet()
        if ("access_type" !in names) generated["access_type"] = "offline"
        if ("prompt" !in names) generated["prompt"] = "consent"
        if (!resource.isNullOrEmpty()) generated["resource"] = resource
        scopes?.trim()?.takeIf { it.isNotEmpty() }?.let { generated["scope"] = it }
        val retained = existing.filter { key(it) !in generated }.joinToString("&")
        val query = generated.entries.joinToString("&") { (name, value) ->
            "$name=${URLEncoder.encode(value, "UTF-8").replace("+", "%20")}"
        }
        return base + "?" + (if (retained.isEmpty()) "" else "$retained&") + query + fragment
    }
}
