package com.usesenko.app.config.collections

import com.usesenko.app.config.*
import com.usesenko.app.config.fields.*
import com.usesenko.app.data.model.*
import com.usesenko.app.data.repository.*
import com.usesenko.app.provider.thinking.*

// Independently implemented from public contracts and frozen runtime observations.
class ThinkingRulesCollection(private val repo: ProviderRepository) : ConfigCollection {
    override val basePath = "thinkingrules"
    override val displayName = "Thinking rules"
    override val description = "User-authored rules that decide which thinking parameters an OpenAI-compatible provider sends."
    override val addable = true
    override val removable = true
    override val risk = ConfigRisk.SENSITIVE
    override val addPayloadSchema = ConfigSchema.Json

    override fun childIds(): List<String> = repo.instances.flatMap { instance -> repo.thinkingRulesForSettings(instance.id).map { "${instance.id}:${it.id}" } }

    override fun fields(forId: String): List<ConfigField> {
        if (!(rule(forId) != null)) return emptyList()
        return listOf(
            ClosureField(
                "$basePath.$forId.label", "Label",
                "Human-readable name shown in the rule list and the resolution trace.",
                ConfigSchema.Str(), risk = ConfigRisk.NORMAL,
                revertable = true,
                reader = { read(forId, "label") },
                writer = { write(forId, "label", it) },
            ),
            ClosureField(
                "$basePath.$forId.scope", "Scope",
                "\"all\" for every model, or a glob pattern like \"deepseek-v4*\".",
                ConfigSchema.Str(), risk = ConfigRisk.SENSITIVE,
                revertable = true,
                reader = { read(forId, "scope") },
                writer = { write(forId, "scope", it) },
            ),
            ClosureField(
                "$basePath.$forId.wireFormat", "Wire format",
                "JSON {\"type\":\"reasoning_effort\",\"offValue\":\"none\"} etc. — how the thinking control appears on the wire.",
                ConfigSchema.Json, risk = ConfigRisk.SENSITIVE,
                revertable = true,
                reader = { read(forId, "wireFormat") },
                writer = { write(forId, "wireFormat", it) },
            ),
            ReadOnlyField(
                "$basePath.$forId.provider", "Provider",
                "The provider instance this rule belongs to.",
                ConfigSchema.Str(), risk = ConfigRisk.NORMAL,
                reader = { read(forId, "provider") },
            ),
        )
    }

    private fun address(id: String): Pair<String, String>? {
        val colon = id.indexOf(':')
        return if (colon <= 0 || colon == id.lastIndex) null else id.substring(0, colon) to id.substring(colon + 1)
    }

    private fun rule(id: String): ThinkingRule? {
        val (provider, rule) = address(id) ?: return null
        return repo.thinkingRulesForSettings(provider).find { it.id == rule }
    }

    private fun scope(value: String?): ThinkingRule.Scope = if (value.isNullOrBlank() || value.equals("all", ignoreCase = true))
        ThinkingRule.Scope.AllModels else ThinkingRule.Scope.ModelPattern(value)

    private fun read(id: String, key: String): ConfigValue {
        val rule = rule(id)
        return when (key) {
            "label" -> ConfigValue.Str(rule?.label.orEmpty())
            "scope" -> ConfigValue.Str((rule?.scope as? ThinkingRule.Scope.ModelPattern)?.pattern ?: "all")
            "wireFormat" -> ThinkingRuleCoding.encodeWireFormat(rule?.wireFormat)?.let { ConfigValue.decode(it) } ?: ConfigValue.Str("")
            "provider" -> {
                val provider = address(id)!!.first
                ConfigValue.Str("${repo.instance(provider)?.label ?: provider} ($provider)")
            }
            else -> error("Unknown thinking-rule field: $key")
        }
    }

    private fun write(id: String, key: String, value: ConfigValue) {
        val rule = rule(id) ?: throw ConfigError.InvalidValue("rule no longer exists")
        val next = when (key) {
            "label" -> rule.copy(label = (value as ConfigValue.Str).value)
            "scope" -> rule.copy(scope = scope((value as ConfigValue.Str).value))
            "wireFormat" -> rule.copy(wireFormat = ThinkingRuleCoding.decodeWireFormat(value.jsonString())
                ?: throw ConfigError.InvalidValue("unrecognized wire format JSON"))
            else -> error("Unknown thinking-rule field: $key")
        }
        val (provider, ruleId) = address(id)!!
        repo.saveThinkingRule(provider, next, ruleId)
    }

    override fun add(payload: ConfigValue): String {
        val values = payload.objectPayload()
        val provider = values.string("provider") ?: throw ConfigError.InvalidValue("`provider` (instance id) required")
        if (repo.instance(provider) == null) throw ConfigError.InvalidValue("provider instance not found: $provider")
        val label = values.string("label") ?: throw ConfigError.InvalidValue("`label` required")
        val wire = when (val value = values["wire_format"]) {
            is ConfigValue.Obj -> value.jsonString()
            is ConfigValue.Str -> value.value
            else -> throw ConfigError.InvalidValue("`wire_format` required (JSON object)")
        }
        val format = ThinkingRuleCoding.decodeWireFormat(wire) ?: throw ConfigError.InvalidValue("unrecognized wire_format")
        val rule = ThinkingRule(ThinkingRule.Kind.CUSTOM, scope(values.string("scope")), format, label = label)
        return "$provider:${repo.saveThinkingRule(provider, rule)}"
    }

    override fun remove(id: String) {
        if (id.startsWith("builtin:")) throw ConfigError.PermissionDenied(
            "Built-in rules are part of the app and cannot be removed. Add a rule above one to override it.",
        )
        val (provider, rule) = address(id) ?: throw ConfigError.InvalidValue("bad rule id: $id")
        repo.deleteThinkingRule(provider, rule)
    }
}
