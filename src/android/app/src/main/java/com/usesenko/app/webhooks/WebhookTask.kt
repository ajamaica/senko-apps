package com.usesenko.app.webhooks

import com.usesenko.app.scheduled.ScheduledRun
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

data class WebhookTask(
    val id: String = UUID.randomUUID().toString(),
    val name: String,
    val prompt: String,
    val enabled: Boolean = true,
    val webhookId: String,
    val url: String,
    val needsSync: Boolean = false,
    /** Newest first. */
    val runs: List<ScheduledRun> = emptyList(),
) {
    fun toJson(): JSONObject = JSONObject()
        .put("id", id).put("name", name).put("prompt", prompt).put("enabled", enabled)
        .put("webhookId", webhookId).put("url", url).put("needsSync", needsSync)
        .put("runs", JSONArray(runs.map { it.toJson() }))

    companion object {
        const val MAX_RUNS = 20

        /** Null when the row lacks what identifies the task or its webhook. */
        fun fromJson(o: JSONObject): WebhookTask? {
            val id = o.optString("id")
            val webhookId = o.optString("webhookId")
            val url = o.optString("url")
            if (id.isEmpty() || webhookId.isEmpty() || url.isEmpty()) return null
            val runs = o.optJSONArray("runs")
            return WebhookTask(
                id = id,
                name = o.optString("name"),
                prompt = o.optString("prompt"),
                enabled = o.optBoolean("enabled", true),
                webhookId = webhookId,
                url = url,
                needsSync = o.optBoolean("needsSync", false),
                runs = runs?.let { rows -> (0 until rows.length()).mapNotNull { rows.optJSONObject(it)?.let(ScheduledRun::fromJson) } }.orEmpty(),
            )
        }
    }
}
