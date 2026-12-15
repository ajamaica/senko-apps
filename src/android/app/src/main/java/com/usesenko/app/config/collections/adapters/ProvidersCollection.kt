package com.usesenko.app.config.collections

import com.usesenko.app.config.*
import com.usesenko.app.config.fields.*
import com.usesenko.app.data.model.*
import com.usesenko.app.data.repository.*

// Independently implemented from public contracts and frozen runtime observations.
class ProvidersCollection(private val repo: ProviderRepository, private val envVars: EnvVarRepository) : ConfigCollection {
    override val basePath = "providers"
    override val displayName = "LLM provider instances"
    override val description = "Configured provider accounts (Anthropic, OpenAI, …). API keys may be written (literal or \$\$ENV_VAR), but never read back."
    override val addable = true
    override val removable = false
    override val risk = ConfigRisk.SENSITIVE
    override val addPayloadSchema = ConfigSchema.Json

    override fun childIds(): List<String> = repo.instances.map { it.id }

    override fun fields(forId: String): List<ConfigField> {
        if (!(repo.instance(forId) != null)) return emptyList()
        return listOf(
            ReadOnlyField(
                "$basePath.$forId.providerType", "Provider type",
                "Anthropic / OpenAI / Gemini / OpenRouter.",
                ConfigSchema.Str(), risk = ConfigRisk.NORMAL,
                reader = { read(forId, "providerType") },
            ),
            ReadOnlyField(
                "$basePath.$forId.credentialType", "Credential type",
                "API key vs OAuth.",
                ConfigSchema.Str(), risk = ConfigRisk.NORMAL,
                reader = { read(forId, "credentialType") },
            ),
            ClosureField(
                "$basePath.$forId.label", "Label",
                "User-facing nickname for this instance.",
                ConfigSchema.Str(maxLength = 200), risk = ConfigRisk.NORMAL,
                revertable = true,
                reader = { read(forId, "label") },
                writer = { write(forId, "label", it) },
            ),
            ClosureField(
                "$basePath.$forId.isEnabled", "Enabled",
                "When false, the instance is excluded from agent calls.",
                ConfigSchema.Bool, risk = ConfigRisk.SENSITIVE,
                revertable = true,
                reader = { read(forId, "isEnabled") },
                writer = { write(forId, "isEnabled", it) },
            ),
            ClosureField(
                "$basePath.$forId.customBaseURL", "Custom base URL",
                "Override the default API endpoint. Empty string = use default.",
                ConfigSchema.Str(maxLength = 1000), risk = ConfigRisk.SENSITIVE,
                revertable = true,
                reader = { read(forId, "customBaseURL") },
                writer = { write(forId, "customBaseURL", it) },
            ),
            ClosureField(
                "$basePath.$forId.appendV1Suffix", "Append /v1 suffix",
                "When false, the custom base URL is treated as already-versioned.",
                ConfigSchema.Bool, risk = ConfigRisk.NORMAL,
                revertable = true,
                reader = { read(forId, "appendV1Suffix") },
                writer = { write(forId, "appendV1Suffix", it) },
            ),
            ClosureField(
                "$basePath.$forId.useResponsesAPI", "Use OpenAI Responses API",
                "OpenAI-only: when true, traffic goes through /v1/responses instead of /v1/chat/completions.",
                ConfigSchema.Bool, risk = ConfigRisk.NORMAL,
                revertable = true,
                reader = { read(forId, "useResponsesAPI") },
                writer = { write(forId, "useResponsesAPI", it) },
            ),
            ClosureField(
                "$basePath.$forId.azureMode", "Azure OpenAI mode",
                "OpenAI API-key only: when true, auth uses the api-key header and the custom base URL is treated as an Azure endpoint ({endpoint}/openai/deployments/{model}/…?api-version=…).",
                ConfigSchema.Bool, risk = ConfigRisk.NORMAL,
                revertable = true,
                reader = { read(forId, "azureMode") },
                writer = { write(forId, "azureMode", it) },
            ),
            ClosureField(
                "$basePath.$forId.customUserAgent", "Custom User-Agent",
                "Override the outbound User-Agent header. Empty string = use default.",
                ConfigSchema.Str(maxLength = 256), risk = ConfigRisk.NORMAL,
                revertable = true,
                reader = { read(forId, "customUserAgent") },
                writer = { write(forId, "customUserAgent", it) },
            ),
            ClosureField(
                "$basePath.$forId.apiKey", "API Key",
                "Write-only. Pass a literal value (sk-…) or `\$\$ENV_NAME` to copy from an env var. Reads are blocked.",
                ConfigSchema.Str(maxLength = 10000), risk = ConfigRisk.DESTRUCTIVE,
                revertable = false,
                reader = { read(forId, "apiKey") },
                writer = { write(forId, "apiKey", it) },
            ),
            HiddenField(
                "$basePath.$forId.oauthToken", "OAuth Token",
                "Hidden — completed via the in-app OAuth flow.",
                "OAuth tokens cannot be set via senko-config — use Settings UI",
            ),
        )
    }

    private fun read(id: String, key: String): ConfigValue {
        if (key == "apiKey") throw ConfigError.PermissionDenied(
            "API keys are never read back via senko-config. To change one, write a new value."
        )
        val instance = repo.instance(id) ?: return ConfigValue.Null
        return when (key) {
            "providerType" -> ConfigValue.Str(instance.providerType.name)
            "credentialType" -> ConfigValue.Str(instance.credentialType.name)
            "label" -> ConfigValue.Str(instance.label)
            "isEnabled" -> ConfigValue.Bool(instance.isEnabled)
            "customBaseURL" -> ConfigValue.Str(instance.customBaseURL.orEmpty())
            "appendV1Suffix" -> ConfigValue.Bool(instance.appendV1Suffix)
            "useResponsesAPI" -> ConfigValue.Bool(instance.useResponsesAPI)
            "azureMode" -> ConfigValue.Bool(instance.azureMode)
            "customUserAgent" -> ConfigValue.Str(instance.customUserAgent.orEmpty())
            else -> error("Unknown provider field: $key")
        }
    }

    private fun write(id: String, key: String, value: ConfigValue) {
        val instance = repo.instance(id) ?: throw if (key == "customUserAgent")
            ConfigError.InvalidValue("Provider not found") else ConfigError.UnknownPath("$basePath.$id")
        if (key == "customUserAgent" && instance.credentialType != ProviderCredential.apiKey) {
            throw ConfigError.InvalidValue("Custom User-Agent is only supported for third-party API-key providers. OAuth providers (Anthropic/Codex) use their own authentication UA and cannot be overridden.")
        }
        if (key == "apiKey") {
            val secret = resolveSecret((value as ConfigValue.Str).value)
            if (secret.isEmpty()) repo.deleteApiKey(id) else repo.saveApiKey(id, secret)
            return
        }
        val next = when (key) {
            "label" -> instance.copy(label = (value as ConfigValue.Str).value)
            "isEnabled" -> instance.copy(isEnabled = (value as ConfigValue.Bool).value)
            "customBaseURL" -> instance.copy(customBaseURL = (value as ConfigValue.Str).value.takeIf { it.isNotEmpty() })
            "appendV1Suffix" -> instance.copy(appendV1Suffix = (value as ConfigValue.Bool).value)
            "useResponsesAPI" -> instance.copy(useResponsesAPI = (value as ConfigValue.Bool).value)
            "azureMode" -> instance.copy(azureMode = (value as ConfigValue.Bool).value)
            "customUserAgent" -> instance.copy(customUserAgent = (value as ConfigValue.Str).value.takeIf { it.isNotEmpty() })
            else -> error("Unknown provider field: $key")
        }
        repo.updateInstance(next)
    }

    private fun resolveSecret(value: String): String {
        if (!value.startsWith("\$\$")) return value
        val name = value.drop(2)
        if (!Regex("[A-Za-z_][A-Za-z0-9_]*").matches(name)) return value
        val resolved = envVars.getValue(name) ?: throw ConfigError.InvalidValue(
            "apiKey references env var \$\$$name, but no such env var exists. Create it first via [Set $name](senko://settings/environments?create_key=$name&create_value=)."
        )
        if (resolved.isEmpty()) throw ConfigError.InvalidValue("apiKey references env var \$\$$name but its value is empty.")
        return resolved
    }

    override fun add(payload: ConfigValue): String {
        val values = payload.objectPayload()
        val typeName = values.string("providerType") ?: throw ConfigError.InvalidValue(
            "`providerType` required (one of: ${ProviderType.entries.joinToString(", ") { it.name }})"
        )
        val type = ProviderType.entries.find { it.name == typeName }
            ?: throw ConfigError.InvalidValue("Unknown providerType '$typeName'")
        val credentialName = values.string("credentialType") ?: "apiKey"
        val credential = ProviderCredential.entries.find { it.name == credentialName }
            ?: throw ConfigError.InvalidValue("Unknown credentialType '$credentialName' (allowed: apiKey, oauth)")
        val label = values.string("label")?.trim()?.takeIf { it.isNotEmpty() }
            ?: throw ConfigError.InvalidValue("`label` required (non-empty)")
        if (repo.instances.any { it.label.equals(label, ignoreCase = true) }) {
            throw ConfigError.InvalidValue("A provider with label '$label' already exists")
        }
        // Resolve before adding the row: a bad reference must not leave a partial provider.
        val secret = values.string("apiKey")?.let(::resolveSecret)
        val instance = ProviderInstance(
            id = java.util.UUID.randomUUID().toString(), label = label,
            providerType = type, credentialType = credential,
            customBaseURL = values.string("customBaseURL")?.takeIf { it.isNotBlank() },
            appendV1Suffix = values.boolean("appendV1Suffix") ?: true,
            useResponsesAPI = values.boolean("useResponsesAPI") ?: false,
            azureMode = values.boolean("azureMode") ?: false,
        )
        repo.addInstance(instance)
        if (!secret.isNullOrEmpty()) repo.saveApiKey(instance.id, secret)
        return instance.id
    }

    override fun remove(id: String): Unit = throw ConfigError.PermissionDenied(
        "Removing a provider may break later tool calls — disable it instead (`providers.$id.isEnabled = false`) or use the Settings UI"
    )
}
