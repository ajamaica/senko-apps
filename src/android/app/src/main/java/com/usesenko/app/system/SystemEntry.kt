package com.usesenko.app.system

import android.app.Activity
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import com.usesenko.app.MainActivity

/** Intent for a `senko://action/<route>` quick action, same as the launcher widget's; voice and camera carry their ticket. */
private fun quickActionIntent(context: Context, route: String): Intent =
    if (route == "voice_chat" || route == "camera_chat") VoiceStart.trustedIntent(context, route) else Intent(context, MainActivity::class.java).apply {
        action = Intent.ACTION_VIEW
        data = Uri.parse("senko://action/$route")
        flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
    }

/**
 * Target of the system assist gesture when Senko is the digital assistant app. Exported for the system; another app
 * can start it too, so only the system's own start turns the microphone on (VoiceStart.assistFromSystem); any other
 * opens a new chat with voice offered.
 */
class AssistEntryActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val written = VoiceStart.callerWroteReferrer {
            intent?.hasExtra(Intent.EXTRA_REFERRER) == true || intent?.hasExtra(Intent.EXTRA_REFERRER_NAME) == true
        }
        // With no referrer extra on the intent, Activity.getReferrer() is the package the system recorded.
        val recorded = if (written) null else runCatching { referrer?.takeIf { it.scheme == "android-app" }?.host }.getOrNull()
        val assistant = VoiceStart.isAssistant(this)
        val started = runCatching { intent?.action }.getOrNull()
        val system = VoiceStart.assistFromSystem(started, written, recorded, assistant)
        // Platform package names only; any other referrer is logged as "other".
        val kind = when (recorded) { null -> "none"; "android", "com.android.systemui" -> recorded; else -> "other" }
        com.usesenko.app.logging.AppLogger.info("AssistEntry", "assist start: referrer=$kind assistant=$assistant voice=$system")
        startActivity(if (system) VoiceStart.trustedIntent(this) else Intent(this, MainActivity::class.java).apply {
            action = Intent.ACTION_VIEW
            data = Uri.parse("senko://action/voice_chat")
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
        })
        finish()
    }
}

/**
 * The launcher's voice-chat shortcut and the widget's voice button. Not exported: only Senko's uid starts it (the
 * launcher through the system, a PendingIntent of Senko's), so it may mint the ticket that turns the microphone on.
 */
class VoiceEntryActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        startActivity(VoiceStart.trustedIntent(this))
        finish()
    }
}

/**
 * The launcher's camera-chat shortcut. Not exported, like [VoiceEntryActivity]: only Senko's uid starts it, so it may
 * mint the ticket that opens the camera.
 */
class CameraEntryActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        startActivity(VoiceStart.trustedIntent(this, "camera_chat"))
        finish()
    }
}

abstract class QuickActionTileService(private val route: String) : TileService() {
    override fun onStartListening() {
        super.onStartListening()
        qsTile?.run {
            state = Tile.STATE_INACTIVE
            updateTile()
        }
    }

    override fun onClick() {
        super.onClick()
        if (isLocked) unlockAndRun(::open) else open()
    }

    private fun open() {
        val intent = quickActionIntent(this, route)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startActivityAndCollapse(
                PendingIntent.getActivity(this, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE),
            )
        } else {
            @Suppress("DEPRECATION", "StartActivityAndCollapseDeprecated")
            startActivityAndCollapse(intent)
        }
    }
}

class NewChatTileService : QuickActionTileService("new_chat")
class VoiceChatTileService : QuickActionTileService("voice_chat")
class CameraChatTileService : QuickActionTileService("camera_chat")
