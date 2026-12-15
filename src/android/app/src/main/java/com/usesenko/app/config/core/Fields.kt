package com.usesenko.app.config

interface ConfigField {
    val path: String
    val displayName: String
    val description: String
    val valueSchema: ConfigSchema
    val access: ConfigAccess
    val risk: ConfigRisk
    val revertable: Boolean
    val unavailableReason: String? get() = null
    fun read(): ConfigValue
    fun write(value: ConfigValue)
    val scope: String get() = path.substringBefore('.')
}

class UnavailableField(private val delegate: ConfigField, private val reason: String) : ConfigField by delegate {
    override val unavailableReason: String get() = reason
}

interface ConfigCollection {
    val basePath: String
    val displayName: String
    val description: String
    val addable: Boolean
    val removable: Boolean
    val risk: ConfigRisk
    fun childIds(): List<String>
    fun fields(forId: String): List<ConfigField>
    val addPayloadSchema: ConfigSchema
    fun add(payload: ConfigValue): String
    fun remove(id: String)
}
