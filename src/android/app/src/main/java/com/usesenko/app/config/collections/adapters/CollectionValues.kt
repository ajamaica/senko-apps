package com.usesenko.app.config.collections

import com.usesenko.app.config.ConfigError
import com.usesenko.app.config.ConfigValue

internal fun ConfigValue.objectPayload(): Map<String, ConfigValue> =
    (this as? ConfigValue.Obj)?.value ?: throw ConfigError.InvalidValue("Expected JSON object")

internal fun Map<String, ConfigValue>.string(key: String): String? = (get(key) as? ConfigValue.Str)?.value
internal fun Map<String, ConfigValue>.boolean(key: String): Boolean? = (get(key) as? ConfigValue.Bool)?.value
internal fun Map<String, ConfigValue>.positiveInt(key: String): Int? =
    (get(key) as? ConfigValue.Int)?.value?.takeIf { it > 0 }
internal fun List<String>.configArray() = ConfigValue.Arr(map { ConfigValue.Str(it) })
