package com.usesenko.app.speech.correction

import android.content.Context

object VoiceCorrectionConsent {
    private const val FILE = "voice_correction_prefs"
    private const val ENABLED = "voiceCorrectionCollectionEnabled"
    private const val PROMPTED = "voiceCorrectionCollectionPrompted"
    private fun preferences(context: Context) = context.getSharedPreferences(FILE, Context.MODE_PRIVATE)
    fun isEnabled(context: Context): Boolean = preferences(context).getBoolean(ENABLED, false)
    fun hasPrompted(context: Context): Boolean = preferences(context).getBoolean(PROMPTED, false)
    fun setEnabled(context: Context, enabled: Boolean) { preferences(context).edit().putBoolean(ENABLED, enabled).apply() }
    fun setPrompted(context: Context, prompted: Boolean) { preferences(context).edit().putBoolean(PROMPTED, prompted).apply() }
}
