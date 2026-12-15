package com.usesenko.app.config

import android.content.Context
import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.data.repository.EnvVarRepository
import com.usesenko.app.data.repository.ProviderRepository

class ConfigRegistry private constructor() {
    private val entries = linkedMapOf<String, ConfigField>()
    private val groups = linkedMapOf<String, ConfigCollection>()
    @Synchronized fun register(field: ConfigField) { entries[field.path] = field }
    @Synchronized fun register(collection: ConfigCollection) { groups[collection.basePath] = collection }
    @Synchronized fun resolveField(path: String): ConfigField? {
        entries[path]?.let { return it }
        val parts = path.split('.', limit = 3)
        if (parts.size != 3) return null
        return groups[parts[0]]?.fields(parts[1])?.firstOrNull { it.path == path }
    }
    @Synchronized fun collection(basePath: String): ConfigCollection? = groups[basePath]
    @Synchronized fun topics(): List<String> =
        (entries.values.filter { it.access != ConfigAccess.HIDDEN }.map { it.scope } + groups.keys).distinct().sorted()
    @Synchronized fun fields(topic: String): List<ConfigField> {
        val flat = entries.values.filter { it.access != ConfigAccess.HIDDEN && (it.path == topic || it.path.startsWith("$topic.")) }
        val sample = groups[topic]?.let { group -> group.childIds().firstOrNull()?.let { group.fields(it) } } ?: emptyList()
        return (flat + sample.filter { it.access != ConfigAccess.HIDDEN }).sortedBy { it.path }
    }
    companion object {
        @Volatile private var instance: ConfigRegistry? = null
        fun get(): ConfigRegistry = checkNotNull(instance) { "ConfigRegistry not initialized; call init() from Application.onCreate" }
        @Synchronized fun init(context: Context, providerRepository: ProviderRepository, envVarRepository: EnvVarRepository, chatRepository: ChatRepository): ConfigRegistry {
            instance?.let { return it }
            return ConfigRegistry().also { registry ->
                ConfigBuiltins.registerInto(registry, context.applicationContext, providerRepository, envVarRepository, chatRepository)
                instance = registry
            }
        }
    }
}
