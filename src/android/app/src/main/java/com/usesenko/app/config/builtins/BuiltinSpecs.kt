package com.usesenko.app.config

import com.usesenko.app.config.fields.ClosureField
import com.usesenko.app.config.fields.ReadOnlyField

/** Public setting descriptions and schemas pinned by the catalogue observations. */
internal data class BuiltinSpec(
    val name: String, val description: String, val schema: ConfigSchema,
    val risk: ConfigRisk = ConfigRisk.NORMAL, val revertable: Boolean = true,
)
internal val builtinSpecs = mapOf(
    "appearance.language" to BuiltinSpec(
        "App language",
        "BCP-47 code (zh-Hans, en, ja, …) or empty for system.",
        ConfigSchema.Str(16), ConfigRisk.NORMAL, true,
    ),
    "appearance.show_chat_title" to BuiltinSpec(
        "Show chat title pill",
        "Show a sticky title pill at the top of the chat while scrolling through history.",
        ConfigSchema.Bool, ConfigRisk.NORMAL, true,
    ),
    "appearance.theme" to BuiltinSpec(
        "Theme",
        "Light / Dark / System color scheme.",
        ConfigSchema.StrEnum(listOf("system", "light", "dark")), ConfigRisk.NORMAL, true,
    ),
    "background.dynamicIsland" to BuiltinSpec(
        "Live Updates (dynamic island)",
        "Show agent progress in the Android 16 Live Updates status chip.",
        ConfigSchema.Bool, ConfigRisk.NORMAL, true,
    ),
    "background.enhanced" to BuiltinSpec(
        "Enhanced background execution",
        "Keep agent tasks running when the app is backgrounded.",
        ConfigSchema.Bool, ConfigRisk.SENSITIVE, true,
    ),
    "background.notifications" to BuiltinSpec(
        "Background notifications",
        "Post a system notification when long-running tasks complete.",
        ConfigSchema.Bool, ConfigRisk.NORMAL, true,
    ),
    "chat.autoFocusAfterReply" to BuiltinSpec(
        "Auto-focus input after reply",
        "When ON, the keyboard pops up automatically after the model finishes a reply so the input is ready for a follow-up. Turn OFF if you prefer to read the response without an unexpected keyboard.",
        ConfigSchema.Bool, ConfigRisk.NORMAL, true,
    ),
    "chat.inputFontSize" to BuiltinSpec(
        "Input font size",
        "Font size for the chat composer text editor.",
        ConfigSchema.StrEnum(listOf("xSmall", "small", "default", "medium", "large", "extraLarge")), ConfigRisk.NORMAL, true,
    ),
    "chat.keepScreenAwake" to BuiltinSpec(
        "Keep screen awake during tasks",
        "Prevents auto-lock while the agent is busy.",
        ConfigSchema.Bool, ConfigRisk.NORMAL, true,
    ),
    "chat.messageFontSize" to BuiltinSpec(
        "Message font size",
        "Base font size for assistant / user message bodies (markdown). Setting this invalidates rendered markdown caches.",
        ConfigSchema.StrEnum(listOf("xSmall", "small", "default", "medium", "large", "extraLarge")), ConfigRisk.NORMAL, true,
    ),
    "chat.returnKey" to BuiltinSpec(
        "Return key behavior",
        "What the on-screen Return key does in the chat box.",
        ConfigSchema.StrEnum(listOf("newline", "send")), ConfigRisk.NORMAL, true,
    ),
    "chat.toolPreview" to BuiltinSpec(
        "Tool preview",
        "Show live preview during agent tool execution.",
        ConfigSchema.Bool, ConfigRisk.NORMAL, true,
    ),
    "defaults.agentLoopEntries" to BuiltinSpec(
        "Agent loop model entries",
        "Model entries available via senko-model-use. Replace with full list to set; use .append/.remove for single-element ops.",
        ConfigSchema.Array(ConfigSchema.Str()), ConfigRisk.SENSITIVE, true,
    ),
    "defaults.agentLoopGroups" to BuiltinSpec(
        "Agent loop groups",
        "Whole groups exposed via senko-model-use.",
        ConfigSchema.Array(ConfigSchema.Str()), ConfigRisk.SENSITIVE, true,
    ),
    "defaults.primaryGroup" to BuiltinSpec(
        "Default primary group",
        "Group used by new sessions. Empty string clears the default.",
        ConfigSchema.Str(200), ConfigRisk.SENSITIVE, true,
    ),
    "defaults.subGroup" to BuiltinSpec(
        "Default sub group",
        "Secondary group for fallback. Empty string clears the default.",
        ConfigSchema.Str(200), ConfigRisk.SENSITIVE, true,
    ),
    "envvars" to BuiltinSpec(
        "Environment variables (summary)",
        "Read-only list of env var keys with note and createdAt. Values are never exposed.",
        ConfigSchema.Json, ConfigRisk.NORMAL, false,
    ),
    "envvars.privacyMode" to BuiltinSpec(
        "Privacy Mode",
        "When ON, env-var values that appear in shell-execute output are masked before reaching the model. Turning OFF lets the model see raw values — only do this if the user explicitly asked.",
        ConfigSchema.Bool, ConfigRisk.SENSITIVE, true,
    ),
    "groups" to BuiltinSpec(
        "Model groups (summary)",
        "Read-only list of model groups with entries expanded.",
        ConfigSchema.Json, ConfigRisk.NORMAL, false,
    ),
    "logs.enabled" to BuiltinSpec(
        "Logging enabled",
        "Capture stdout/stderr to daily log files for diagnostics.",
        ConfigSchema.Bool, ConfigRisk.NORMAL, true,
    ),
    "memory.enabled" to BuiltinSpec(
        "Memory enabled (global default)",
        "Default for whether NEW chat sessions start with memory on. When on, a new session auto-injects GLOBAL.md + recent daily logs into the system prompt and exposes the memory_get / memory_write tools. When off, new sessions get neither. Already-open sessions keep their own per-session setting (toggle in the session memory sheet) and are not changed by this.",
        ConfigSchema.Bool, ConfigRisk.NORMAL, true,
    ),
    "models" to BuiltinSpec(
        "Model entries (summary)",
        "Read-only list of every model entry (entry_id, display_name, model_id, provider).",
        ConfigSchema.Json, ConfigRisk.NORMAL, false,
    ),
    "permissions.senkoConfig.enabled" to BuiltinSpec(
        "Allow senko-config",
        "Master switch. Read-only here — toggle via Settings → Permissions.",
        ConfigSchema.Bool, ConfigRisk.DESTRUCTIVE, false,
    ),
    "providers" to BuiltinSpec(
        "LLM provider instances (summary)",
        "Read-only list of configured providers (id, label, type, credential type, enabled, base URL). Credentials are not included. Use `senko-config add providers <json>` to create a new provider (payload mirrors a provider-export `config` block, with optional `apiKey` as literal or `\$\$ENV_VAR`).",
        ConfigSchema.Json, ConfigRisk.NORMAL, false,
    ),
    "session.primaryModel" to BuiltinSpec(
        "Primary model (current session)",
        "Set as `entry:<uuid>` or `group:<id>` (use `models` / `groups` topics to discover ids). Empty clears the binding.",
        ConfigSchema.Str(200), ConfigRisk.SENSITIVE, true,
    ),
    "session.thinkingLevel" to BuiltinSpec(
        "Thinking level (current session)",
        "off / low / medium / high / xhigh. Applied to the active chat.",
        ConfigSchema.StrEnum(listOf("off", "low", "medium", "high", "xhigh")), ConfigRisk.NORMAL, true,
    ),
    "soul.body" to BuiltinSpec(
        "Soul personality prompt",
        "Personality / voice instructions injected as a block in the system prompt. Length cap is language-aware: Chinese ≤ 1600 chars OR English ≤ 1000 words (rule picked by the majority language). The writer also rejects prompt-injection patterns (\"ignore previous instructions\" etc.) — keep this to genuine character / tone guidance.",
        ConfigSchema.Str(), ConfigRisk.SENSITIVE, true,
    ),
    "soul.icon" to BuiltinSpec(
        "Soul icon",
        "The Soul's identity icon — also called its avatar, its persona image, or its character image (中文：角色形象 / 图标 / 头像). All of those refer to THIS one setting; there is no separate avatar field. Shown beside the assistant name in the chat header and on the Soul settings card.\n\nEMOJI\n  A single emoji, e.g. \"⚡\". An empty string \"\" restores the default sparkle.\n\nIMAGE — any of these forms:\n  • data URI: data:image/png;base64,iVBORw0KGgo...\n  • bare base64 (no data: prefix) — auto-detected\n  • senko:// resource, e.g. senko://attachments/icon.png\n  • a path inside the Senko directories, e.g. /var/senko/attachments/icon.png\n  Remote http(s) URLs are NOT supported on Android — download the file first, then pass its path.\n\nTRANSPARENCY — not required. Opaque images (a JPEG, a flattened PNG) are fine; the icon renders with rounded corners, so it still reads as a normal small avatar. Transparency is preserved when the source has it.\n\nPROCESSING — identical to picking an image in Settings → Soul: centre-cropped to a square, downscaled to 96×96, re-encoded as PNG and stored inline.\n\nREADING — `get soul.icon` returns \"<image>\" for an image, never the base64.\n\nEXAMPLES (the value is JSON, so the string needs its own quotes)\n  senko-config set soul.icon '\"⚡\"'\n  senko-config set soul.icon '\"senko://attachments/icon.png\"'\n  senko-config set soul.icon '\"\"'   # back to the default sparkle",
        ConfigSchema.Str(), ConfigRisk.SENSITIVE, false,
    ),
    "soul.lang" to BuiltinSpec(
        "Soul language",
        "Preferred response language: auto / zh / en. Older SOUL.md files missing the field are upgraded on first write.",
        ConfigSchema.StrEnum(listOf("auto", "zh", "en")), ConfigRisk.SENSITIVE, true,
    ),
    "soul.name" to BuiltinSpec(
        "Soul name",
        "The agent's name as shown in chat bubble headers and as the system-prompt identity. Trimmed; empty falls back to \"Senko\".",
        ConfigSchema.Str(64), ConfigRisk.SENSITIVE, true,
    ),
    "soul.style" to BuiltinSpec(
        "Soul style",
        "Short style descriptor used as a hint in the system prompt (e.g. \"Warm, direct, opinionated\").",
        ConfigSchema.Str(256), ConfigRisk.SENSITIVE, true,
    ),
 )

internal fun ConfigRegistry.bindBuiltin(path: String, read: () -> ConfigValue, write: (ConfigValue) -> Unit) {
    val spec = builtinSpecs.getValue(path)
    register(ClosureField(path, spec.name, spec.description, spec.schema, risk = spec.risk,
        revertable = spec.revertable, reader = read, writer = write))
}
internal fun ConfigRegistry.readBuiltin(path: String, read: () -> ConfigValue) {
    val spec = builtinSpecs.getValue(path)
    register(ReadOnlyField(path, spec.name, spec.description, spec.schema, spec.risk, read))
}
internal fun invalidBuiltin(reason: String): Nothing = throw ConfigError.InvalidValue(reason)
internal fun ConfigValue.stringValue(): String = (this as ConfigValue.Str).value
internal fun stringList(values: List<String>): ConfigValue = ConfigValue.Arr(values.map(ConfigValue::Str))
