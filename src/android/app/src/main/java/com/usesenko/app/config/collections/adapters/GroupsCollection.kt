package com.usesenko.app.config.collections

import com.usesenko.app.config.*
import com.usesenko.app.config.fields.*
import com.usesenko.app.data.model.*
import com.usesenko.app.data.repository.*

// Independently implemented from public contracts and frozen runtime observations.
class GroupsCollection(private val repo: ProviderRepository) : ConfigCollection {
    override val basePath = "groups"
    override val displayName = "Model groups"
    override val description = "Named bundles of models with fallback / load-balance routing."
    override val addable = true
    override val removable = true
    override val risk = ConfigRisk.SENSITIVE
    override val addPayloadSchema = ConfigSchema.Json

    override fun childIds(): List<String> = repo.config.value.modelGroups.map { it.id }

    override fun fields(forId: String): List<ConfigField> {
        if (!(repo.group(forId) != null)) return emptyList()
        return listOf(
            ClosureField(
                "$basePath.$forId.name", "Name",
                "User-visible label.",
                ConfigSchema.Str(maxLength = 200), risk = ConfigRisk.NORMAL,
                revertable = true,
                reader = { read(forId, "name") },
                writer = { write(forId, "name", it) },
            ),
            ClosureField(
                "$basePath.$forId.strategy", "Routing strategy",
                "fallback (try in order) / loadBalance (distribute).",
                ConfigSchema.StrEnum(listOf("fallback", "loadBalance")), risk = ConfigRisk.SENSITIVE,
                revertable = true,
                reader = { read(forId, "strategy") },
                writer = { write(forId, "strategy", it) },
            ),
            ClosureField(
                "$basePath.$forId.fallbackStrategy", "Fallback policy",
                "default (only on rate limiting / 5xx) / always (also on transient errors).",
                ConfigSchema.StrEnum(listOf("default", "always")), risk = ConfigRisk.SENSITIVE,
                revertable = true,
                reader = { read(forId, "fallbackStrategy") },
                writer = { write(forId, "fallbackStrategy", it) },
            ),
            ClosureField(
                "$basePath.$forId.defaultThinkingLevel", "Default thinking level",
                "Applied to new sessions bound to this group. Empty = off.",
                ConfigSchema.StrEnum(listOf("", "off", "low", "medium", "high", "xhigh")), risk = ConfigRisk.NORMAL,
                revertable = true,
                reader = { read(forId, "defaultThinkingLevel") },
                writer = { write(forId, "defaultThinkingLevel", it) },
            ),
            ClosureField(
                "$basePath.$forId.contextLimitTokens", "Context limit (tokens)",
                "0 = no limit (use model's native context window).",
                ConfigSchema.Int(0, 4000000), risk = ConfigRisk.SENSITIVE,
                revertable = true,
                reader = { read(forId, "contextLimitTokens") },
                writer = { write(forId, "contextLimitTokens", it) },
            ),
            ClosureField(
                "$basePath.$forId.entries", "Entries",
                "Ordered list of model entry UUIDs.",
                ConfigSchema.Array(ConfigSchema.Str()), risk = ConfigRisk.SENSITIVE,
                revertable = true,
                reader = { read(forId, "entries") },
                writer = { write(forId, "entries", it) },
            ),
        )
    }

    private fun read(id: String, key: String): ConfigValue {
        val group = repo.group(id) ?: return ConfigValue.Null
        return when (key) {
            "name" -> ConfigValue.Str(group.name)
            "strategy" -> ConfigValue.Str(group.strategy.name)
            "fallbackStrategy" -> ConfigValue.Str(group.fallbackStrategy.name)
            "defaultThinkingLevel" -> ConfigValue.Str(group.defaultThinkingLevel?.name?.lowercase().orEmpty())
            "contextLimitTokens" -> ConfigValue.Int(group.contextLimitTokens ?: 0)
            "entries" -> group.memberEntryIds.configArray()
            else -> error("Unknown group field: $key")
        }
    }

    private fun write(id: String, key: String, value: ConfigValue) {
        val group = repo.group(id) ?: throw ConfigError.UnknownPath("$basePath.$id")
        val next = when (key) {
            "name" -> group.copy(name = (value as ConfigValue.Str).value)
            "strategy" -> group.copy(strategy = RoutingStrategy.valueOf((value as ConfigValue.Str).value))
            "fallbackStrategy" -> group.copy(fallbackStrategy = FallbackStrategy.valueOf((value as ConfigValue.Str).value))
            "defaultThinkingLevel" -> group.copy(defaultThinkingLevel = thinking((value as ConfigValue.Str).value))
            "contextLimitTokens" -> group.copy(contextLimitTokens = (value as ConfigValue.Int).value.takeIf { it > 0 })
            "entries" -> {
                val members = (value as ConfigValue.Arr).value.map { (it as ConfigValue.Str).value }
                val known = repo.config.value.modelEntries.map { it.id }.toSet()
                members.firstOrNull { it !in known }?.let { throw ConfigError.InvalidValue("Unknown model entry uuid: $it") }
                group.copy(memberEntryIds = members.toMutableList())
            }
            else -> error("Unknown group field: $key")
        }
        repo.updateGroup(next)
    }

    private fun thinking(value: String?) = ThinkingLevel.entries.find { it.name.equals(value, ignoreCase = true) }

    override fun add(payload: ConfigValue): String {
        val values = payload.objectPayload()
        val name = values.string("name")?.takeIf { it.isNotEmpty() } ?: throw ConfigError.InvalidValue("`name` required")
        val members = ((values["entries"] ?: values["members"]) as? ConfigValue.Arr)?.value.orEmpty().mapNotNull { (it as? ConfigValue.Str)?.value }
        val group = ModelGroup(
            name = name, memberEntryIds = members.toMutableList(),
            strategy = RoutingStrategy.entries.find { it.name == values.string("strategy") } ?: RoutingStrategy.fallback,
            fallbackStrategy = FallbackStrategy.entries.find { it.name == values.string("fallback_strategy") } ?: FallbackStrategy.default,
            defaultThinkingLevel = thinking(values.string("default_thinking_level")),
            contextLimitTokens = values.positiveInt("context_limit_tokens"),
        )
        repo.addGroup(group)
        return group.id
    }

    override fun remove(id: String) {
        if (repo.group(id) == null) throw ConfigError.UnknownPath("$basePath.$id")
        repo.removeGroup(id)
    }
}
