package com.usesenko.app.config.collections

import com.usesenko.app.config.*
import com.usesenko.app.config.fields.*
import com.usesenko.app.data.model.*
import com.usesenko.app.data.repository.*

// Independently implemented from public contracts and frozen runtime observations.
class ModelsCollection(private val repo: ProviderRepository) : ConfigCollection {
    override val basePath = "models"
    override val displayName = "LLM models"
    override val description = "Per-model overrides (display name, max output tokens, hidden flag, modalities, context window) and custom-model add/remove."
    override val addable = true
    override val removable = true
    override val risk = ConfigRisk.SENSITIVE
    override val addPayloadSchema = ConfigSchema.Json

    override fun childIds(): List<String> = repo.config.value.modelEntries.map { it.id }

    override fun fields(forId: String): List<ConfigField> {
        if (!(entry(forId) != null)) return emptyList()
        return listOf(
            ReadOnlyField(
                "$basePath.$forId.providerInstanceId", "Provider instance",
                "Owning provider instance (read-only).",
                ConfigSchema.Str(), risk = ConfigRisk.NORMAL,
                reader = { read(forId, "providerInstanceId") },
            ),
            ReadOnlyField(
                "$basePath.$forId.modelId", "Model id",
                "API model identifier (read-only).",
                ConfigSchema.Str(), risk = ConfigRisk.NORMAL,
                reader = { read(forId, "modelId") },
            ),
            ReadOnlyField(
                "$basePath.$forId.isCustom", "Is custom",
                "True for entries created via `models add`; false for API-reported.",
                ConfigSchema.Bool, risk = ConfigRisk.NORMAL,
                reader = { read(forId, "isCustom") },
            ),
            ClosureField(
                "$basePath.$forId.displayName", "Display name",
                "User-visible label override. Empty restores the API default.",
                ConfigSchema.Str(maxLength = 200), risk = ConfigRisk.NORMAL,
                revertable = true,
                reader = { read(forId, "displayName") },
                writer = { write(forId, "displayName", it) },
            ),
            ClosureField(
                "$basePath.$forId.maxOutputTokens", "Max output tokens",
                "Override the API-reported max. 0 restores the default.",
                ConfigSchema.Int(0, 1000000), risk = ConfigRisk.SENSITIVE,
                revertable = true,
                reader = { read(forId, "maxOutputTokens") },
                writer = { write(forId, "maxOutputTokens", it) },
            ),
            ClosureField(
                "$basePath.$forId.isHidden", "Hidden",
                "When true, the model is excluded from pickers and agent loop.",
                ConfigSchema.Bool, risk = ConfigRisk.SENSITIVE,
                revertable = true,
                reader = { read(forId, "isHidden") },
                writer = { write(forId, "isHidden", it) },
            ),
            ReadOnlyField(
                "$basePath.$forId.modalities", "Modalities",
                "Effective modality list (override applied if set, otherwise inferred from provider / models.dev).",
                ConfigSchema.Array(ConfigSchema.Str()), risk = ConfigRisk.NORMAL,
                reader = { read(forId, "modalities") },
            ),
            ClosureField(
                "$basePath.$forId.modalitiesOverride", "Modalities override",
                "User override list. Pass [] or null to clear and fall back to inferred. Allowed: text_input, text_output, image_input, pdf_input, audio_input, video_input, image_output, audio_output, video_output.",
                ConfigSchema.Array(ConfigSchema.Str()), risk = ConfigRisk.SENSITIVE,
                revertable = true,
                reader = { read(forId, "modalitiesOverride") },
                writer = { write(forId, "modalitiesOverride", it) },
            ),
            ReadOnlyField(
                "$basePath.$forId.contextWindow", "Context window (tokens)",
                "Effective context window in tokens (override applied if set, otherwise from models.dev / provider API).",
                ConfigSchema.Int(), risk = ConfigRisk.NORMAL,
                reader = { read(forId, "contextWindow") },
            ),
            ClosureField(
                "$basePath.$forId.contextWindowOverride", "Context window override (tokens)",
                "User override in tokens. 0 clears the override and restores the API value.",
                ConfigSchema.Int(0, 10000000), risk = ConfigRisk.SENSITIVE,
                revertable = true,
                reader = { read(forId, "contextWindowOverride") },
                writer = { write(forId, "contextWindowOverride", it) },
            ),
            ReadOnlyField(
                "$basePath.$forId.supportsTools", "Supports tools",
                "Derived. True when the model can produce text output.",
                ConfigSchema.Bool, risk = ConfigRisk.NORMAL,
                reader = { read(forId, "supportsTools") },
            ),
            ReadOnlyField(
                "$basePath.$forId.supportsVision", "Supports vision",
                "Derived. True when the model accepts image input.",
                ConfigSchema.Bool, risk = ConfigRisk.NORMAL,
                reader = { read(forId, "supportsVision") },
            ),
        )
    }

    private fun entry(id: String) = repo.config.value.modelEntries.find { it.id == id }
    private val modalityOrder = listOf("text_input", "text_output", "image_input", "pdf_input", "audio_input", "video_input", "image_output", "audio_output", "video_output")

    private fun modalities(inputs: List<String>?, outputs: List<String>?): List<String> = modalityOrder.filter { name ->
        if (name.endsWith("_input")) name.removeSuffix("_input") in inputs.normalizeModalities().orEmpty()
        else name.removeSuffix("_output") in outputs.normalizeModalities().orEmpty()
    }

    private fun read(id: String, key: String): ConfigValue {
        val entry = entry(id) ?: return ConfigValue.Null
        val model = entry.model
        return when (key) {
            "providerInstanceId" -> ConfigValue.Str(entry.providerInstanceId)
            "modelId" -> ConfigValue.Str(model.id)
            "isCustom" -> ConfigValue.Bool(entry.isCustom)
            "displayName" -> ConfigValue.Str(model.displayName)
            "maxOutputTokens" -> ConfigValue.Int(model.maxOutputTokens ?: 0)
            "isHidden" -> ConfigValue.Bool(entry.isHidden)
            "modalities" -> modalities(model.inputModalities, model.outputModalities).configArray()
            "modalitiesOverride" -> modalities(entry.overrides.inputModalities, entry.overrides.outputModalities).configArray()
            "contextWindow" -> ConfigValue.Int(model.contextWindow ?: 0)
            "contextWindowOverride" -> ConfigValue.Int(entry.overrides.contextWindow ?: 0)
            "supportsTools" -> ConfigValue.Bool("text_output" in modalities(model.inputModalities, model.outputModalities))
            "supportsVision" -> ConfigValue.Bool("image_input" in modalities(model.inputModalities, model.outputModalities))
            else -> error("Unknown model field: $key")
        }
    }

    private fun write(id: String, key: String, value: ConfigValue) {
        val entry = entry(id) ?: throw ConfigError.UnknownPath("$basePath.$id")
        if (key == "isHidden") {
            repo.updateEntry(entry.copy(isHidden = (value as ConfigValue.Bool).value))
            return
        }
        val overrides = when (key) {
            "displayName" -> entry.overrides.copy(displayName = (value as ConfigValue.Str).value.takeIf { it.isNotEmpty() })
            "maxOutputTokens" -> entry.overrides.copy(maxOutputTokens = (value as ConfigValue.Int).value.takeIf { it > 0 })
            "contextWindowOverride" -> entry.overrides.copy(contextWindow = (value as ConfigValue.Int).value.takeIf { it > 0 })
            "modalitiesOverride" -> {
                val names = (value as ConfigValue.Arr).value.map { (it as ConfigValue.Str).value }
                names.firstOrNull { it !in modalityOrder }?.let {
                    throw ConfigError.InvalidValue("Unknown modality '$it'. Allowed: ${modalityOrder.joinToString(", ")}")
                }
                entry.overrides.copy(
                    inputModalities = names.filter { it.endsWith("_input") }.map { it.removeSuffix("_input") }.takeIf { it.isNotEmpty() },
                    outputModalities = names.filter { it.endsWith("_output") }.map { it.removeSuffix("_output") }.takeIf { it.isNotEmpty() },
                )
            }
            else -> error("Unknown model field: $key")
        }
        repo.updateEntry(entry.copy(overrides = overrides))
    }

    override fun add(payload: ConfigValue): String {
        val values = payload.objectPayload()
        val provider = (values.string("instance_id") ?: values.string("provider_id"))?.takeIf { it.isNotEmpty() }
            ?: throw ConfigError.InvalidValue("`instance_id` (or `provider_id`) required")
        if (repo.instance(provider) == null) throw ConfigError.InvalidValue("No provider instance with id $provider")
        val model = values.string("model_id")?.takeIf { it.isNotEmpty() }
            ?: throw ConfigError.InvalidValue("`model_id` required")
        repo.entriesFor(provider).find { it.baseModel.id == model }?.let {
            throw ConfigError.AlreadyExists("Model '$model' already exists on provider '$provider' (entry id ${it.id}).")
        }
        val name = values.string("display_name")?.takeIf { it.isNotEmpty() } ?: model
        val entry = ModelEntry(
            providerInstanceId = provider,
            baseModel = LLMModel(model, name, provider,
                contextWindow = values.positiveInt("context_window"),
                maxOutputTokens = values.positiveInt("max_output_tokens"),
                supportsReasoning = values.boolean("supports_reasoning")),
            isCustom = true, userModifiedAt = System.currentTimeMillis(),
        )
        repo.addEntry(entry)
        return entry.id
    }

    override fun remove(id: String) {
        val entry = entry(id) ?: throw ConfigError.UnknownPath("$basePath.$id")
        if (!entry.isCustom) throw ConfigError.PermissionDenied(
            "Only custom-added models can be removed; use `set models.$id.isHidden true` for API-reported models"
        )
        repo.removeEntry(id)
    }
}
