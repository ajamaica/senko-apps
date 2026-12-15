package com.usesenko.app.provider.discovery

import com.usesenko.app.data.model.normalizeModalities
import org.json.JSONObject

/** Provider architecture arrays retain server ordering and JSON string coercion. */
internal fun JSONObject.modalities(field: String): List<String>? {
    val values = optJSONObject("architecture")?.optJSONArray(field) ?: return null
    return (0 until values.length()).map { values.optString(it, "") }.filter { it.isNotEmpty() }.normalizeModalities()
}
