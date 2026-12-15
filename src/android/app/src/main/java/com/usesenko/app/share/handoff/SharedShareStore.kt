package com.usesenko.app.share

import android.content.Context
import org.json.JSONObject
import java.io.File

/** Preference handoff and its adjacent attachment directory. */
object SharedShareStore {
    fun sharedFileDirectory(context: Context): File = File(context.filesDir, "share_extension").apply { mkdirs() }

    fun savePendingShare(context: Context, share: PendingShare) {
        val preferences = context.getSharedPreferences("share_prefs", Context.MODE_PRIVATE)
        val previous = preferences.getString("pending_share", null)?.let(::decode)
            ?.takeIf { System.currentTimeMillis() - it.timestampMs <= 300_000 }
        val pending = if (previous == null) share else PendingShare(
            (previous.items + share.items).distinct(), System.currentTimeMillis(),
        )
        preferences.edit().putString("pending_share", pending.toJson().toString()).apply()
    }

    fun loadPendingShare(context: Context): PendingShare? {
        val text = context.getSharedPreferences("share_prefs", Context.MODE_PRIVATE).getString("pending_share", null) ?: return null
        return decode(text)
    }

    private fun decode(text: String): PendingShare? = try { PendingShare.fromJson(JSONObject(text)) } catch (_: Exception) { null }

    fun clearPendingShare(context: Context) {
        context.getSharedPreferences("share_prefs", Context.MODE_PRIVATE).edit().remove("pending_share").apply()
    }

    fun cleanSharedFiles(context: Context, keep: Set<String> = emptySet()) {
        sharedFileDirectory(context).listFiles()?.forEach { file -> if (file.name !in keep) file.delete() }
    }
}
