package com.usesenko.app.config

import com.usesenko.app.util.SecretRedaction
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener

/** Values exchanged by the settings command and its persisted audit history. */
sealed class ConfigValue {
    data class Bool(val value: Boolean) : ConfigValue()
    data class Int(val value: kotlin.Int) : ConfigValue()
    data class Double(val value: kotlin.Double) : ConfigValue()
    data class Str(val value: String) : ConfigValue()
    data class Arr(val value: List<ConfigValue>) : ConfigValue()
    data class Obj(val value: Map<String, ConfigValue>) : ConfigValue()
    object Null : ConfigValue()

    val displayString: String get() = when (this) {
        is Str -> "\"${if (value.length > 80) value.take(60) + "…" + value.takeLast(15) else value}\""
        else -> jsonString()
    }

    fun jsonString(): String = when (this) {
        is Bool -> value.toString()
        is Int -> value.toString()
        is Double -> value.toString()
        is Str -> JSONObject.quote(value)
        is Arr -> jsonContainer().toString()
        is Obj -> jsonContainer().toString()
        Null -> "null"
    }

    private fun jsonContainer(): Any = when (this) {
        is Arr -> JSONArray().also { array -> value.forEach { array.put(it.jsonContainer()) } }
        is Obj -> JSONObject().also { obj -> value.forEach { (key, item) -> obj.put(key, item.jsonContainer()) } }
        is Bool -> value
        is Int -> value
        is Double -> value
        is Str -> value
        Null -> JSONObject.NULL
    }

    fun redactingSecrets(): ConfigValue = when (this) {
        is Obj -> Obj(value.mapValues { (key, entry) ->
            if (key in SECRET_KEYS && entry is Str && entry.value.isNotEmpty() && !entry.value.startsWith("$$"))
                Str(HIDDEN_SECRET) else entry.redactingSecrets()
        })
        is Arr -> Arr(value.map { it.redactingSecrets() })
        else -> this
    }

    /**
     * Every text that is a URL, at any depth, without its user-info and with its query values masked: a key can
     * sit in either. What the confirmation shows and the history records; never what is written to a setting.
     */
    fun redactingUrls(): ConfigValue = when (this) {
        is Str -> SecretRedaction.inText(value).let { shown -> if (shown == value) this else Str(shown) }
        is Arr -> Arr(value.map { it.redactingUrls() })
        is Obj -> Obj(value.mapValues { (_, entry) -> entry.redactingUrls() })
        else -> this
    }

    /** Whether any text in this value is a display with a hidden address part ([redactingUrls]) rather than a real value. */
    fun holdsHiddenAddressPart(): Boolean = when (this) {
        is Str -> SecretRedaction.holdsHiddenAddressPart(value)
        is Arr -> value.any { it.holdsHiddenAddressPart() }
        is Obj -> value.values.any { it.holdsHiddenAddressPart() }
        else -> false
    }

    /** Whether a key or token of this value is the text a hidden one is displayed as ([HIDDEN_SECRET]), not a secret. */
    fun holdsHiddenSecretDisplay(): Boolean = when (this) {
        is Obj -> value.any { (key, entry) -> (key in SECRET_KEYS && entry == Str(HIDDEN_SECRET)) || entry.holdsHiddenSecretDisplay() }
        is Arr -> value.any { it.holdsHiddenSecretDisplay() }
        else -> false
    }

    companion object {
        /** What the confirmation and the history show in place of a key or a token. */
        const val HIDDEN_SECRET = "••• (hidden)"
        val SECRET_KEYS: Set<String> = setOf("apiKey", "oauthToken", "manualOAuthToken")
        fun decode(json: String): ConfigValue? = try { fromJSON(JSONTokener(json).nextValue()) } catch (_: Exception) { null }
        private fun fromJSON(value: Any?): ConfigValue = when (value) {
            null, JSONObject.NULL -> Null
            is Boolean -> Bool(value)
            is kotlin.Int -> Int(value)
            is Long -> if (value in kotlin.Int.MIN_VALUE..kotlin.Int.MAX_VALUE) Int(value.toInt()) else Double(value.toDouble())
            is kotlin.Double -> Double(value)
            is String -> Str(value)
            is JSONArray -> Arr((0 until value.length()).map { fromJSON(value.opt(it)) })
            is JSONObject -> Obj(value.keys().asSequence().associateWith { fromJSON(value.opt(it)) })
            else -> Null
        }
    }
}
