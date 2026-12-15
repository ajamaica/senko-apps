package com.usesenko.app.service

import android.app.NotificationManager
import android.content.Context
import android.os.Build

/** Current platform permission, kept separate from the user's display preference. */
object DynamicIslandSupport {
    fun isDynamicIslandActive(context: Context, enabled: Boolean): Boolean =
        enabled && isDynamicIslandCapable(context)

    fun isDynamicIslandCapable(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < 36) return false
        return try {
            val notifications = context.getSystemService(NotificationManager::class.java)
            notifications?.canPostPromotedNotifications() == true
        } catch (_: Throwable) {
            // A missing or inaccessible platform facility cannot enable the optional UI.
            false
        }
    }
}
