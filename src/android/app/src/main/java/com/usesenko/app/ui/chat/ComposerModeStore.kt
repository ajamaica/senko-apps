package com.usesenko.app.ui.chat

import android.content.Context

/** Retains the existing preference wire format for composer mode changes. */
object ComposerInputModePrefs {
    fun save(context: Context, voice: Boolean) {
        val value = if (voice) "voice" else "text"
        val preferences = context.getSharedPreferences("composer_input_prefs", Context.MODE_PRIVATE)
        val update = preferences.edit()
        update.putString("composer_input_mode_pref", value)
        update.apply()
    }
}
