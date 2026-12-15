package com.usesenko.app.ui.chat

import android.content.Context
import com.usesenko.app.R
import com.usesenko.app.data.model.ThinkingLevel

/** The translated label. [ThinkingLevel.displayName] stays English for debug output. */
fun ThinkingLevel.localizedName(context: Context): String = context.getString(
    when (this) {
        ThinkingLevel.OFF -> R.string.thinking_level_off
        ThinkingLevel.LOW -> R.string.thinking_level_low
        ThinkingLevel.MEDIUM -> R.string.thinking_level_medium
        ThinkingLevel.HIGH -> R.string.thinking_level_high
        ThinkingLevel.XHIGH -> R.string.thinking_level_xhigh
        ThinkingLevel.MAX -> R.string.thinking_level_max
        ThinkingLevel.ULTRA -> R.string.thinking_level_ultra
    },
)
