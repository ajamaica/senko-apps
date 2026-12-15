package com.usesenko.app.data

import android.content.Context
import android.content.SharedPreferences
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

object EnvVarPrivacyStore {
    private var preferences: SharedPreferences? = null
    private val state = MutableStateFlow(true)
    val enabled: StateFlow<Boolean> = state.asStateFlow()
    val isEnabled: Boolean get() = state.value
    fun init(context: Context) {
        if (preferences != null) return
        val saved = context.getSharedPreferences("envvar_privacy", Context.MODE_PRIVATE)
        preferences = saved
        state.value = if (saved.contains("privacy_mode_enabled")) saved.getBoolean("privacy_mode_enabled", true) else true
    }
    fun setEnabled(value: Boolean) {
        state.value = value
        preferences?.edit()?.putBoolean("privacy_mode_enabled", value)?.apply()
    }
}
