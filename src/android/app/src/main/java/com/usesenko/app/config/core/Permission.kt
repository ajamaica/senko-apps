package com.usesenko.app.config

import android.content.Context
import android.content.SharedPreferences
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

object SenkoConfigPermissionStore {
    private val state = MutableStateFlow(true)
    private var storage: SharedPreferences? = null
    val enabled: StateFlow<Boolean> = state.asStateFlow()
    val isEnabled: Boolean get() = state.value
    @Synchronized fun init(context: Context) {
        if (storage != null) return
        val preferences = context.applicationContext.getSharedPreferences("senko_config_permission", Context.MODE_PRIVATE)
        storage = preferences
        state.value = if (preferences.contains("senko_config_enabled")) preferences.getBoolean("senko_config_enabled", true) else true
    }
    @Synchronized fun setEnabled(value: Boolean) {
        storage?.edit()?.putBoolean("senko_config_enabled", value)?.apply()
        state.value = value
    }
}
