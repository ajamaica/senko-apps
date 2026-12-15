package com.usesenko.app.webapp

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.widget.Toast
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import com.usesenko.app.R
import com.usesenko.app.data.db.WebAppShortcutEntity
import java.util.concurrent.CancellationException

/** Builds a launcher request while leaving bitmap ownership with the caller. */
object ShortcutPinner {
    fun pin(context: Context, shortcut: WebAppShortcutEntity, iconBitmap: Bitmap?): Boolean {
        if (!ShortcutManagerCompat.isRequestPinShortcutSupported(context)) {
            // style: exception (System alerts, menus and lists: the Add to Home sheet closes right after the pin request, so this outlives it as a system toast)
            Toast.makeText(context, R.string.webapp_pin_unsupported, Toast.LENGTH_LONG).show()
            return false
        }

        val launch = Intent(context, WebAppActivity::class.java).apply {
            action = WebAppActivity.ACTION_OPEN_WEBAPP
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK
            putExtra(WebAppActivity.EXTRA_SHORTCUT_ID, shortcut.id)
        }
        val icon = if (iconBitmap == null) {
            IconCompat.createWithResource(context, R.mipmap.ic_launcher)
        } else {
            IconCompat.createWithAdaptiveBitmap(iconBitmap)
        }
        val request = ShortcutInfoCompat.Builder(context, "webapp_${shortcut.id}")
            .setShortLabel(shortcut.title)
            .setLongLabel(shortcut.title)
            .setIntent(launch)
            .setIcon(icon)
            .build()

        return try {
            ShortcutManagerCompat.requestPinShortcut(context, request, null)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            // style: exception (System alerts, menus and lists: the Add to Home sheet closes right after the pin request, so this outlives it as a system toast)
            Toast.makeText(context, R.string.webapp_pin_failed, Toast.LENGTH_LONG).show()
            false
        }
    }
}
