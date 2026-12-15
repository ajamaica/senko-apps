package com.usesenko.app.data

import android.content.Context

object AutoCompactPrefs {
    private var context: Context? = null
    @Volatile private var enabled = false
    fun prime(context: Context) {
        this.context = context.applicationContext
        enabled = context.getSharedPreferences("senko_auto_compact_prefs", Context.MODE_PRIVATE).getBoolean("autoCompactOnThreshold", false)
    }
    fun isEnabled(): Boolean = enabled
    fun setEnabled(context: Context, enabled: Boolean) {
        this.enabled = enabled
        context.getSharedPreferences("senko_auto_compact_prefs", Context.MODE_PRIVATE).edit().putBoolean("autoCompactOnThreshold", enabled).apply()
    }
    fun setEnabled(enabled: Boolean) {
        this.enabled = enabled
        context?.let { setEnabled(it, enabled) }
    }
}

object FastModePrefs {
    @Volatile private var enabled = false
    fun prime(context: Context) {
        enabled = context.getSharedPreferences("senko_fast_mode_prefs", Context.MODE_PRIVATE).getBoolean("codexFastModeEnabled", false)
    }
    fun isEnabled(): Boolean = enabled
    fun setEnabled(context: Context, enabled: Boolean) {
        this.enabled = enabled
        context.getSharedPreferences("senko_fast_mode_prefs", Context.MODE_PRIVATE).edit().putBoolean("codexFastModeEnabled", enabled).apply()
    }
    internal fun setCachedEnabledForTest(enabled: Boolean) { this.enabled = enabled }
}

object EnhancedCachePrefs {
    fun isConfirmed(context: Context): Boolean = context.getSharedPreferences("senko_enhanced_cache_prefs", Context.MODE_PRIVATE).getBoolean("enhancedCacheConfirmed", false)
    fun setConfirmed(context: Context) {
        context.getSharedPreferences("senko_enhanced_cache_prefs", Context.MODE_PRIVATE).edit().putBoolean("enhancedCacheConfirmed", true).apply()
    }
}

object MemoryGlobalPrefs {
    fun isGlobalEnabled(context: Context): Boolean = context.getSharedPreferences("senko_memory_prefs", Context.MODE_PRIVATE).getBoolean("memory.global.enabled", true)
    fun setGlobalEnabled(context: Context, enabled: Boolean) {
        context.getSharedPreferences("senko_memory_prefs", Context.MODE_PRIVATE).edit().putBoolean("memory.global.enabled", enabled).apply()
    }
}
