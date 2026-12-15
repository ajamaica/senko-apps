package com.usesenko.app.config

import android.content.Context
import com.usesenko.app.config.collections.*
import com.usesenko.app.data.repository.*

internal object ConfigBuiltins {
    fun registerInto(r: ConfigRegistry, context: Context, providerRepo: ProviderRepository, envVarRepo: EnvVarRepository, chatRepo: ChatRepository) {
        registerPreferenceBuiltins(r, context)
        registerDefaultBuiltins(r, providerRepo)
        registerSessionBuiltins(r, providerRepo, chatRepo)
        registerSummaryBuiltins(r, providerRepo, envVarRepo)
        registerSoulBuiltins(r, context)
        listOf(
            ProvidersCollection(providerRepo, envVarRepo),
            ModelsCollection(providerRepo),
            GroupsCollection(providerRepo),
            EnvVarsCollection(envVarRepo),
            ThinkingRulesCollection(providerRepo),
        ).forEach { r.register(it) }
    }
}
