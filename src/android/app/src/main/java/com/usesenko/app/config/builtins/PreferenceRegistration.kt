package com.usesenko.app.config

import android.content.Context
import android.content.SharedPreferences
import com.usesenko.app.config.fields.*
import com.usesenko.app.data.EnvVarPrivacyStore
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.service.DynamicIslandSupport
import com.usesenko.app.ui.settings.PREF_APPEARANCE
import com.usesenko.app.ui.settings.KEY_THEME_MODE
import com.usesenko.app.ui.settings.KEY_LANGUAGE
import com.usesenko.app.ui.settings.KEY_SHOW_CHAT_TITLE
import com.usesenko.app.ui.settings.KEY_RETURN_KEY_BEHAVIOR
import com.usesenko.app.ui.settings.KEY_TOOL_PREVIEW
import com.usesenko.app.ui.settings.KEY_KEEP_SCREEN_AWAKE
import com.usesenko.app.ui.settings.KEY_AUTO_FOCUS_AFTER_REPLY
import com.usesenko.app.ui.settings.KEY_FONT_CHAT_INPUT
import com.usesenko.app.ui.settings.KEY_FONT_MESSAGE


internal fun registerPreferenceBuiltins(r: ConfigRegistry, context: Context) {
    fun bool(path: String, prefs: SharedPreferences, key: String, default: Boolean) {
        val s = builtinSpecs.getValue(path)
        r.register(PrefsBoolField(path, s.name, s.description, prefs, key, default, s.risk))
    }
    fun enum(path: String, prefs: SharedPreferences, key: String) {
        val s = builtinSpecs.getValue(path)
        r.register(PrefsIntCodedEnumField(path, s.name, s.description, prefs, key,
            (s.schema as ConfigSchema.StrEnum).cases, 0, s.risk))
    }
    val appearance = context.getSharedPreferences(PREF_APPEARANCE, Context.MODE_PRIVATE)
    enum("appearance.theme", appearance, KEY_THEME_MODE)
    val language = builtinSpecs.getValue("appearance.language")
    r.register(PrefsStringField("appearance.language", language.name, language.description, appearance, KEY_LANGUAGE, "", 16))
    bool("appearance.show_chat_title", appearance, KEY_SHOW_CHAT_TITLE, true)

    context.getSharedPreferences("senko_settings", Context.MODE_PRIVATE)
    val chat = context.getSharedPreferences(PREF_APPEARANCE, Context.MODE_PRIVATE)
    enum("chat.returnKey", chat, KEY_RETURN_KEY_BEHAVIOR)
    bool("chat.toolPreview", chat, KEY_TOOL_PREVIEW, true)
    bool("chat.keepScreenAwake", chat, KEY_KEEP_SCREEN_AWAKE, false)
    bool("chat.autoFocusAfterReply", chat, KEY_AUTO_FOCUS_AFTER_REPLY, true)
    for ((path, key) in listOf("chat.inputFontSize" to KEY_FONT_CHAT_INPUT, "chat.messageFontSize" to KEY_FONT_MESSAGE)) {
        val cases = (builtinSpecs.getValue(path).schema as ConfigSchema.StrEnum).cases
        r.bindBuiltin(path, {
            val offset = chat.getInt(key, 0)
            ConfigValue.Str(if (offset in -2..3) cases[offset + 2] else "default")
        }, { chat.edit().putInt(key, cases.indexOf(it.stringValue()) - 2).apply() })
    }
    val background = context.getSharedPreferences("background_settings", Context.MODE_PRIVATE)
    bool("background.enhanced", background, "enhanced_background_execution", false)
    bool("background.notifications", background, "background_notifications_enabled", true)
    bool("background.dynamicIsland", background, "dynamicIslandEnabled", false)
    if (!DynamicIslandSupport.isDynamicIslandCapable(context)) {
        r.register(UnavailableField(checkNotNull(r.resolveField("background.dynamicIsland")),
            "Live Updates requires Android 16 or newer plus the per-app Live Updates permission; this device doesn't support it."))
    }
    val memory = context.getSharedPreferences("senko_memory_prefs", Context.MODE_PRIVATE)
    bool("memory.enabled", memory, "memory.global.enabled", true)
    r.bindBuiltin("logs.enabled", { ConfigValue.Bool(AppLogger.isEnabled(context)) }, { AppLogger.setEnabled(context, (it as ConfigValue.Bool).value) })
    r.bindBuiltin("envvars.privacyMode", { ConfigValue.Bool(EnvVarPrivacyStore.isEnabled) }, { EnvVarPrivacyStore.setEnabled((it as ConfigValue.Bool).value) })
    val permission = builtinSpecs.getValue("permissions.senkoConfig.enabled")
    r.register(ClosureField("permissions.senkoConfig.enabled", permission.name, permission.description, permission.schema,
        access = ConfigAccess.READONLY, risk = permission.risk, revertable = false,
        reader = { ConfigValue.Bool(SenkoConfigPermissionStore.isEnabled) },
        writer = { throw ConfigError.PermissionDenied("Master switch — toggle via Settings → Permissions only") }))
}
