package com.usesenko.app.ui.chat

import android.content.Context

/** True when the system's animator scale is off, so a fade should be an instant swap. */
internal fun animationsDisabled(context: Context): Boolean = com.usesenko.app.ui.theme.reduceMotionEnabled(context)
