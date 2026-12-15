package com.usesenko.app.config

sealed class ConfigError(message: String) : Exception(message) {
    class TypeMismatch(expected: String) : ConfigError("type_mismatch: expected $expected")
    class InvalidValue(msg: String) : ConfigError("invalid_value: $msg")
    class OutOfRange(min: Double?, max: Double?) : ConfigError("out_of_range: " + listOfNotNull(min?.let { "min=$it" }, max?.let { "max=$it" }).joinToString(", "))
    class RegexMismatch(pattern: String) : ConfigError("regex_mismatch: must match /$pattern/")
    class PermissionDenied(reason: String = "Hidden from senko-config") : ConfigError("permission_denied: $reason")
    class UnknownPath(path: String) : ConfigError("unknown_path: $path")
    class AlreadyExists(reason: String) : ConfigError("already_exists: $reason")
    class IoError(msg: String) : ConfigError("io_error: $msg")
}

enum class ConfigAccess { HIDDEN, READONLY, READWRITE }
enum class ConfigRisk { NORMAL, SENSITIVE, DESTRUCTIVE }

sealed class ConfigSchema {
    object Bool : ConfigSchema()
    data class Int(val min: kotlin.Int? = null, val max: kotlin.Int? = null) : ConfigSchema()
    data class Double(val min: kotlin.Double? = null, val max: kotlin.Double? = null) : ConfigSchema()
    data class Str(val maxLength: kotlin.Int? = null, val regex: String? = null) : ConfigSchema()
    data class StrEnum(val cases: List<String>) : ConfigSchema()
    data class Array(val inner: ConfigSchema) : ConfigSchema()
    object Json : ConfigSchema()

    val helpDescription: String get() = when (this) {
        Bool -> "bool"
        is Int -> "int (${min ?: "-∞"}..${max ?: "+∞"})"
        is Double -> "double (${min ?: "-∞"}..${max ?: "+∞"})"
        is Str -> "string" + (maxLength?.let { " max $it chars" } ?: "") + (regex?.let { " /$it/" } ?: "")
        is StrEnum -> "one of: " + cases.joinToString(", ")
        is Array -> "[${inner.helpDescription}]"
        Json -> "json"
    }

    fun validate(value: ConfigValue) {
        fun mismatch(name: String): Nothing = throw ConfigError.TypeMismatch(name)
        fun range(number: kotlin.Double, lower: kotlin.Double?, upper: kotlin.Double?) {
            if ((lower != null && number < lower) || (upper != null && number > upper)) throw ConfigError.OutOfRange(lower, upper)
        }
        when (this) {
            Bool -> if (value !is ConfigValue.Bool) mismatch("bool")
            is Int -> { val n = (value as? ConfigValue.Int)?.value ?: mismatch("int"); range(n.toDouble(), min?.toDouble(), max?.toDouble()) }
            is Double -> {
                val n = when (value) { is ConfigValue.Int -> value.value.toDouble(); is ConfigValue.Double -> value.value; else -> mismatch("double") }
                range(n, min, max)
            }
            is Str -> {
                val s = (value as? ConfigValue.Str)?.value ?: mismatch("string")
                if (maxLength != null && s.length > maxLength) throw ConfigError.InvalidValue("string longer than $maxLength chars")
                val pattern = regex?.let { runCatching { Regex(it) }.getOrNull() }
                if (pattern != null && !pattern.matches(s)) throw ConfigError.RegexMismatch(regex!!)
            }
            is StrEnum -> {
                val s = (value as? ConfigValue.Str)?.value ?: mismatch("string")
                if (s !in cases) throw ConfigError.InvalidValue("must be one of: " + cases.joinToString(", "))
            }
            is Array -> { val entries = (value as? ConfigValue.Arr)?.value ?: mismatch("array"); entries.forEach(inner::validate) }
            Json -> Unit
        }
    }
}
