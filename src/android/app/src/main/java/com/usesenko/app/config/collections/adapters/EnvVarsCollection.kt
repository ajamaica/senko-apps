package com.usesenko.app.config.collections

import com.usesenko.app.config.*
import com.usesenko.app.config.fields.*
import com.usesenko.app.data.model.*
import com.usesenko.app.data.repository.*

// Independently implemented from public contracts and frozen runtime observations.
class EnvVarsCollection(private val repo: EnvVarRepository) : ConfigCollection {
    override val basePath = "envvars"
    override val displayName = "Environment variables"
    override val description = "Metadata only — values are stored in encrypted prefs and never exposed."
    override val addable = false
    override val removable = true
    override val risk = ConfigRisk.SENSITIVE
    override val addPayloadSchema = ConfigSchema.Json

    override fun childIds(): List<String> = repo.entries.value.map { it.key }

    override fun fields(forId: String): List<ConfigField> {
        if (!(entry(forId) != null)) return emptyList()
        return listOf(
            ReadOnlyField(
                "$basePath.$forId.createdAt", "Created at",
                "ISO-8601 timestamp.",
                ConfigSchema.Str(), risk = ConfigRisk.NORMAL,
                reader = { read(forId, "createdAt") },
            ),
            ClosureField(
                "$basePath.$forId.note", "Note",
                "Free-form description (not secret). Empty string clears it.",
                ConfigSchema.Str(maxLength = 500), risk = ConfigRisk.NORMAL,
                revertable = true,
                reader = { read(forId, "note") },
                writer = { write(forId, "note", it) },
            ),
            HiddenField(
                "$basePath.$forId.value", "Value",
                "Hidden — manage via Settings → Environment Variables.",
                "Env var values are stored in encrypted prefs and never exposed to senko-config",
            ),
        )
    }

    private fun entry(key: String) = repo.entries.value.find { it.key == key }

    private fun read(id: String, key: String): ConfigValue {
        val entry = entry(id) ?: return ConfigValue.Null
        return when (key) {
            "note" -> ConfigValue.Str(entry.note)
            "createdAt" -> ConfigValue.Str(java.text.SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", java.util.Locale.US).apply {
                timeZone = java.util.TimeZone.getTimeZone("UTC")
            }.format(java.util.Date(entry.createdAt)))
            else -> error("Unknown environment field: $key")
        }
    }

    private fun write(id: String, key: String, value: ConfigValue) {
        check(key == "note")
        val entry = entry(id) ?: throw ConfigError.UnknownPath("$basePath.$id")
        repo.update(entry.id, entry.key, repo.getValue(entry.key).orEmpty(), (value as ConfigValue.Str).value)
    }

    override fun add(payload: ConfigValue): String = throw ConfigError.PermissionDenied(
        "Use the deep link `senko://settings/environments?create_key=…` so the user enters the value directly"
    )

    override fun remove(id: String) {
        val entry = entry(id) ?: throw ConfigError.UnknownPath("$basePath.$id")
        repo.delete(entry.id)
    }
}
