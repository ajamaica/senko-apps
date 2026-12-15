package com.usesenko.app.publish

import android.content.Context

/** Published apps as the rest of the app needs to know them. */
object PublishedApps {
    /**
     * Whether [address] opens an app published from this device: a page the guest wrote, hosted elsewhere, so its
     * preview gets no third-party cookies wherever it is opened from (Home, a chat's card or link).
     */
    fun isPublishedApp(context: Context, address: String): Boolean =
        runCatching { PublishedAppLinks.get(context).isPublishedApp(address) }.getOrDefault(false)
}
