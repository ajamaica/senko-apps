package com.usesenko.app.config.fields

import android.content.SharedPreferences
import com.usesenko.app.config.*

/** Common validation for preference-backed settings; each adapter preserves its storage type. */
abstract class PreferenceField(
    final override val path: String, final override val displayName: String,
    final override val description: String, final override val valueSchema: ConfigSchema,
    final override val risk: ConfigRisk,
) : ConfigField {
    final override val access = ConfigAccess.READWRITE
    final override val revertable = true
    final override fun write(value: ConfigValue) { valueSchema.validate(value); persist(value) }
    protected abstract fun persist(value: ConfigValue)
}

class PrefsBoolField(
    path: String, displayName: String, description: String,
    private val prefs: SharedPreferences, private val key: String, private val defaultValue: Boolean,
    risk: ConfigRisk = ConfigRisk.NORMAL,
) : PreferenceField(path, displayName, description, ConfigSchema.Bool, risk) {
    override fun read(): ConfigValue = ConfigValue.Bool(if (prefs.contains(key)) prefs.getBoolean(key, defaultValue) else defaultValue)
    override fun persist(value: ConfigValue) { prefs.edit().putBoolean(key, (value as ConfigValue.Bool).value).apply() }
}

class PrefsIntField(
    path: String, displayName: String, description: String,
    private val prefs: SharedPreferences, private val key: String, private val defaultValue: Int, private val minValue: Int? = null, private val maxValue: Int? = null,
    risk: ConfigRisk = ConfigRisk.NORMAL,
) : PreferenceField(path, displayName, description, ConfigSchema.Int(minValue, maxValue), risk) {
    override fun read(): ConfigValue = ConfigValue.Int(if (prefs.contains(key)) prefs.getInt(key, defaultValue) else defaultValue)
    override fun persist(value: ConfigValue) { prefs.edit().putInt(key, (value as ConfigValue.Int).value).apply() }
}

class PrefsLongField(
    path: String, displayName: String, description: String,
    private val prefs: SharedPreferences, private val key: String, private val defaultValue: Long, private val minValue: Long? = null, private val maxValue: Long? = null,
    risk: ConfigRisk = ConfigRisk.NORMAL,
) : PreferenceField(path, displayName, description, ConfigSchema.Int(minValue?.toInt(), maxValue?.toInt()), risk) {
    override fun read(): ConfigValue = ConfigValue.Int((if (prefs.contains(key)) prefs.getLong(key, defaultValue) else defaultValue).toInt())
    override fun persist(value: ConfigValue) { prefs.edit().putLong(key, (value as ConfigValue.Int).value.toLong()).apply() }
}

class PrefsDoubleField(
    path: String, displayName: String, description: String,
    private val prefs: SharedPreferences, private val key: String, private val defaultValue: Double, private val minValue: Double? = null, private val maxValue: Double? = null,
    risk: ConfigRisk = ConfigRisk.NORMAL,
) : PreferenceField(path, displayName, description, ConfigSchema.Double(minValue, maxValue), risk) {
    override fun read(): ConfigValue = ConfigValue.Double(if (prefs.contains(key)) prefs.getFloat(key, defaultValue.toFloat()).toDouble() else defaultValue)
    override fun persist(value: ConfigValue) { prefs.edit().putFloat(key, (when (value) { is ConfigValue.Int -> value.value.toDouble(); is ConfigValue.Double -> value.value; else -> error("Validated number required") }).toFloat()).apply() }
}

class PrefsStringField(
    path: String, displayName: String, description: String,
    private val prefs: SharedPreferences, private val key: String, private val defaultValue: String, private val maxLength: Int? = null, private val regex: String? = null,
    risk: ConfigRisk = ConfigRisk.NORMAL,
) : PreferenceField(path, displayName, description, ConfigSchema.Str(maxLength, regex), risk) {
    override fun read(): ConfigValue = ConfigValue.Str(prefs.getString(key, null) ?: defaultValue)
    override fun persist(value: ConfigValue) { prefs.edit().putString(key, (value as ConfigValue.Str).value).apply() }
}

class PrefsEnumField(
    path: String, displayName: String, description: String,
    private val prefs: SharedPreferences, private val key: String,
    private val cases: List<String>, private val defaultValue: String,
    risk: ConfigRisk = ConfigRisk.NORMAL,
) : PreferenceField(path, displayName, description, ConfigSchema.StrEnum(cases), risk) {
    override fun read(): ConfigValue = ConfigValue.Str(prefs.getString(key, null)?.takeIf { it in cases } ?: defaultValue)
    override fun persist(value: ConfigValue) { prefs.edit().putString(key, (value as ConfigValue.Str).value).apply() }
}

class PrefsIntCodedEnumField(
    path: String, displayName: String, description: String,
    private val prefs: SharedPreferences, private val key: String,
    private val cases: List<String>, private val defaultIndex: Int,
    risk: ConfigRisk = ConfigRisk.NORMAL,
) : PreferenceField(path, displayName, description, ConfigSchema.StrEnum(cases), risk) {
    override fun read(): ConfigValue {
        val index = if (prefs.contains(key)) prefs.getInt(key, defaultIndex) else defaultIndex
        return ConfigValue.Str(cases.getOrNull(index) ?: cases[defaultIndex])
    }
    override fun persist(value: ConfigValue) { prefs.edit().putInt(key, cases.indexOf((value as ConfigValue.Str).value)).apply() }
}
