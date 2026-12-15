package com.usesenko.app.config

import org.json.JSONObject

/** Stable envelopes used by each command family. */
internal object CommandResults {
    const val AUDIT_URL = "senko://settings/logs?tab=config-audit"
    fun failure(code: String, reason: String, message: String? = null): JSONObject =
        JSONObject().put("ok", false).put("error", code).put("reason", reason).also { if (message != null) it.put("user_message", message) }
    fun isEnabled(): Boolean = SenkoConfigPermissionStore.isEnabled
    fun unavailableErrorEnvelope(path: String, reason: String): JSONObject =
        failure("feature_unavailable", reason, "The setting '$path' isn't available on this device: $reason")
    fun disabledErrorEnvelope(): JSONObject = failure("permission_denied",
        "senko-config is disabled in Settings → Permissions.",
        "I tried to change a setting but senko-config is currently disabled. You can enable it at [Settings → Permissions](senko://settings/permissions), then ask me again. Or change the setting yourself directly through the relevant Settings screen.")
    fun unknown(path: String) = failure("unknown_path", "No registered field at '$path'.")
    fun accessDenied(field: ConfigField) = failure("permission_denied", if (field.access == ConfigAccess.HIDDEN)
        "'${field.path}' is intentionally not exposed to senko-config." else "'${field.path}' is read-only.")
}
