package com.usesenko.app.provider

import com.usesenko.app.BuildConfig
import okhttp3.Request

fun Request.Builder.applyUserAgentOverride(
    customUserAgent: String?,
    defaultUserAgent: String? = SenkoUserAgent.DEFAULT,
): Request.Builder = apply {
    val selected = customUserAgent?.trim()?.takeIf { it.isNotEmpty() } ?: defaultUserAgent
    if (selected != null) header("User-Agent", selected)
}

object SenkoUserAgent {
    val DEFAULT: String = run {
        val release = runCatching { android.os.Build.VERSION.RELEASE }.getOrNull() ?: "unknown"
        val model = runCatching { android.os.Build.MODEL }.getOrNull()?.takeIf { it.isNotBlank() } ?: "unknown"
        "Senko/${BuildConfig.VERSION_NAME} (Android $release; $model)"
    }
}
