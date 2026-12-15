package com.usesenko.app.data.repository

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.util.Log
import com.usesenko.app.system.AppShortcuts

object AppIconRepository {
    enum class Variant(val id: String, val aliasClass: String) {
        Auto("auto", "com.usesenko.app.MainActivityIconAuto"),
        ClassicLight("classic_light", "com.usesenko.app.MainActivityIconLight"),
        ClassicDark("classic_dark", "com.usesenko.app.MainActivityIconDark"),
        Senko("senko", "com.usesenko.app.MainActivityIconSenko");

        companion object {
            fun fromId(id: String?): Variant = entries.firstOrNull { it.id == id } ?: Auto
        }
    }

    fun current(context: Context): Variant = Variant.fromId(
        context.getSharedPreferences("app_icon_prefs", Context.MODE_PRIVATE).getString("selected_icon_id", Variant.Auto.id)
    )

    fun apply(context: Context, target: Variant): Boolean {
        val previous = current(context)
        return apply(target, previous,
            setEnabled = { variant, enabled ->
                context.packageManager.setComponentEnabledSetting(
                    ComponentName(context, variant.aliasClass),
                    if (enabled) PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                    PackageManager.DONT_KILL_APP,
                )
            },
            persist = { variant -> context.getSharedPreferences("app_icon_prefs", Context.MODE_PRIVATE).edit().putString("selected_icon_id", variant.id).apply() },
            onSuccess = {
                AppShortcuts.refresh()
                Log.i("AppIconRepository", "icon switched ${previous.id} → ${target.id}")
            },
            onFailure = { error -> Log.w("AppIconRepository", "icon switch failed: ${error.message}", error) },
        )
    }

    internal fun apply(target: Variant, current: Variant, setEnabled: (Variant, Boolean) -> Unit, persist: (Variant) -> Unit, onSuccess: () -> Unit, onFailure: (Throwable) -> Unit): Boolean {
        if (target == current) return false
        return try {
            setEnabled(target, true)
            Variant.entries.filter { it != target }.forEach { setEnabled(it, false) }
            persist(target)
            onSuccess()
            true
        } catch (error: Throwable) {
            onFailure(error)
            false
        }
    }
}
