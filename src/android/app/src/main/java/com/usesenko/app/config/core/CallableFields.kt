package com.usesenko.app.config.fields

import com.usesenko.app.config.*

class ClosureField(
    override val path: String, override val displayName: String, override val description: String,
    override val valueSchema: ConfigSchema, override val access: ConfigAccess = ConfigAccess.READWRITE,
    override val risk: ConfigRisk = ConfigRisk.NORMAL, override val revertable: Boolean = true,
    private val reader: () -> ConfigValue, private val writer: (ConfigValue) -> Unit,
) : ConfigField {
    override fun read(): ConfigValue = reader()
    override fun write(value: ConfigValue) { valueSchema.validate(value); writer(value) }
}

class ReadOnlyField(
    override val path: String, override val displayName: String, override val description: String,
    override val valueSchema: ConfigSchema, override val risk: ConfigRisk = ConfigRisk.NORMAL,
    private val reader: () -> ConfigValue,
) : ConfigField {
    override val access = ConfigAccess.READONLY
    override val revertable = false
    override fun read(): ConfigValue = reader()
    override fun write(value: ConfigValue): Unit = throw ConfigError.PermissionDenied("Read-only")
}

class HiddenField(
    override val path: String, override val displayName: String, override val description: String,
    private val reason: String,
) : ConfigField {
    override val valueSchema = ConfigSchema.Json
    override val access = ConfigAccess.HIDDEN
    override val risk = ConfigRisk.DESTRUCTIVE
    override val revertable = false
    override fun read(): ConfigValue = throw ConfigError.PermissionDenied(reason)
    override fun write(value: ConfigValue): Unit = throw ConfigError.PermissionDenied(reason)
}
