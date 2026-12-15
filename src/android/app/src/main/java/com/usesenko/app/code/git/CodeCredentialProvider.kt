package com.usesenko.app.code.git

import android.content.Context
import com.usesenko.app.SenkoApp
import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.code.run.CodeDeviceKey
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/**
 * The engine's credential provider (`se_set_credential_provider` through code_jni.c's trampoline, senko_code.h): the one
 * way a secret reaches the engine. The core calls [credential] on one of its job threads (attached to the JVM by the
 * shim; for SE_SSH_PUBLIC_KEY on the caller's, which is why hosts make that call off the main thread), so it touches
 * no UI state: the token is read from the integration's encrypted store at the moment of use ([stored], the GitHub
 * integration's keys, GH_TOKEN first), never kept, and given only for https on github.com's default port. The returned
 * array is wiped by the shim once copied; no other copy is kept here. The SSH seed (`SE_CRED_SSH_SEED`, request
 * `{"kind":"sshSeed","purpose":"ssh",…}` only) is decrypted from [CodeDeviceKey] at the moment of use and handed over the
 * same way; with no device key it is "none" (the engine answers `auth`). Nothing here logs. Registered once by [com.usesenko.app.code.core.CodeCoordinator] with SE_CONFIGURE.
 * iOS twin: Code/Git/CodeCredentialProvider.swift.
 */
class CodeCredentialProvider(
    /** The device key the seed request reads ([CodeDeviceKey.app] for the app); null: no SSH key, the seed is none. */
    private val deviceKey: () -> CodeDeviceKey? = { null },
    private val stored: (String) -> String?,
) : CodeNative.CredentialProvider {
    override fun credential(kind: Int, request: ByteArray): ByteArray? {
        if (request.isEmpty() || request.size > MAX_REQUEST_BYTES) return null
        if (kind != CodeNative.CRED_GITHUB_TOKEN && kind != CodeNative.CRED_SSH_SEED) return null
        val body = runCatching { Json.parseToJsonElement(request.toString(Charsets.UTF_8)) }.getOrNull() as? JsonObject ?: return null
        fun field(name: String) = (body[name] as? JsonPrimitive)?.takeIf { it.isString }?.content
        if (kind == CodeNative.CRED_SSH_SEED) {
            if (field("kind") != "sshSeed" || field("purpose") != "ssh") return null
            // Decrypted here, on the engine's thread, into an array withSeed zeroes; the engine gets a copy, which the
            // shim (code_jni.c) zeroes once copied into the engine's buffer. Nothing is kept, made or logged here.
            return deviceKey()?.withSeed { seed -> seed.copyOf() }
        }
        if (field("kind") != "githubToken" || field("purpose") !in PURPOSES) return null
        val url = field("url") ?: return null
        val host = field("host") ?: return null
        if (!allowsToken(url, host)) return null
        val token = token(stored) ?: return null
        if (token.length > CREDENTIAL_OUT_BYTES || token.any { it.code !in 33..126 }) return null
        return token.toByteArray(Charsets.US_ASCII)
    }

    companion object {
        /** The GitHub integration's credential keys, in the order the integration uses them (catalog.json). */
        val TOKEN_KEYS = listOf("GH_TOKEN", "GITHUB_TOKEN")
        const val GITHUB_HOST = "github.com"
        /** A request is a short JSON object; anything longer is refused unread. */
        const val MAX_REQUEST_BYTES = 8192
        /** The engine's out buffer (senko_code.h). */
        const val CREDENTIAL_OUT_BYTES = 4096
        val PURPOSES = setOf("clone", "fetch", "pull", "push")

        /** Registers the app's provider with the core (again is fine): the token from the app's [EnvVarRepository], the seed from [deviceKey]. */
        fun register(context: Context, deviceKey: CodeDeviceKey? = CodeDeviceKey.app(context)): Boolean {
            val app = context.applicationContext as? SenkoApp
            return CodeNative.setCredentialProvider(CodeCredentialProvider(deviceKey = { deviceKey }) { key -> app?.envVarRepositoryOrNull?.getValue(key) })
        }

        /** The first non-blank value of [TOKEN_KEYS], trimmed (the integration's rule, `effectiveKey`). */
        fun token(stored: (String) -> String?): String? =
            TOKEN_KEYS.firstNotNullOfOrNull { key -> stored(key)?.trim()?.takeIf { it.isNotEmpty() } }

        /**
         * Whether a token may go with [url]: `https://`, no user name or password, query, fragment, space, backslash,
         * percent, control or non-ASCII character, an authority that is exactly github.com (any case, one final dot
         * dropped) on the default port (none or 443), and [host] naming the same.
         */
        fun allowsToken(url: String, host: String): Boolean {
            if (url.length > 2048 || url.any { it.code !in 33..126 } || url.any { it in "?#\\%" }) return false
            if (!url.lowercase().startsWith("https://") || normalized(host) != GITHUB_HOST) return false
            val rest = url.substring("https://".length)
            val authority = rest.substringBefore('/')
            if ('@' in authority || '[' in authority || rest.length == authority.length) return false
            val colon = authority.lastIndexOf(':')
            val name = if (colon >= 0) {
                if (authority.substring(colon + 1) != "443") return false
                authority.substring(0, colon)
            } else {
                authority
            }
            return normalized(name) == GITHUB_HOST
        }

        /** Lowercase ASCII without one final dot; null for anything else (non-ASCII, empty labels). */
        fun normalized(host: String): String? {
            if (host.any { it.code !in 33..126 }) return null
            val name = host.lowercase().removeSuffix(".")
            if (name.isEmpty() || name.startsWith(".") || name.endsWith(".") || ".." in name) return null
            return name
        }
    }
}

/** The app's store once startup made it (lateinit). */
private val SenkoApp.envVarRepositoryOrNull get() = runCatching { envVarRepository }.getOrNull()
