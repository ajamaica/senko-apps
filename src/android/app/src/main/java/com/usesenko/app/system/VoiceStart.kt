package com.usesenko.app.system

import android.content.Context
import android.content.Intent
import android.net.Uri
import com.usesenko.app.MainActivity
import com.usesenko.app.deeplink.DeepLinkAction
import java.util.UUID

/**
 * Whether a voice chat may turn the microphone on by itself, and a camera chat open the camera. Only Senko's own entry
 * points can: the launcher's voice and camera shortcuts, the widget and the tiles (through the non-exported
 * [VoiceEntryActivity] and [CameraEntryActivity]) and the system assist gesture ([AssistEntryActivity]). They mint a
 * one-time ticket in this process and put it on the intent; MainActivity redeems it. A `senko://action/voice_chat` or
 * `senko://action/camera_chat` link from anywhere else carries no ticket another app could know, so it opens a new
 * chat with the microphone and camera buttons offered, neither started.
 */
object VoiceStart {
    /** The one-time ticket of any of Senko's own entry points (voice or camera; a ticket is not tied to its route). */
    const val EXTRA_TICKET = "com.usesenko.app.extra.ENTRY_TICKET"
    private const val MAX_OPEN = 8
    private val open = LinkedHashSet<String>()

    fun mint(): String = UUID.randomUUID().toString().also { ticket ->
        synchronized(open) {
            open += ticket
            while (open.size > MAX_OPEN) open.remove(open.first())
        }
    }

    /** True once for a ticket [mint] gave out; anything else, or a second time, is false. */
    fun redeem(ticket: String?): Boolean = ticket != null && synchronized(open) { open.remove(ticket) }

    /** What a link may do: a voice or camera chat start without a ticket becomes a plain new chat. */
    fun gate(action: DeepLinkAction, trusted: Boolean): DeepLinkAction = when {
        trusted -> action
        action == DeepLinkAction.NewVoiceChat || action == DeepLinkAction.NewCameraChat -> DeepLinkAction.NewChat
        else -> action
    }

    /** The packages that start the assist activity for the gesture: the system server and System UI. */
    private val PLATFORM_REFERRERS = setOf("android", "com.android.systemui")

    /**
     * Whether [AssistEntryActivity] was started by the system's assist gesture: the assist action, Senko holds the
     * assistant role ([roleHeld]), no referrer the caller wrote itself ([callerReferrer]: `EXTRA_REFERRER` or
     * `EXTRA_REFERRER_NAME`), and the referrer the system recorded is the platform's own (`android`,
     * `com.android.systemui`) or none.
     */
    fun assistFromSystem(action: String?, callerReferrer: Boolean, referrer: String?, roleHeld: Boolean): Boolean =
        action == Intent.ACTION_ASSIST && roleHeld && !callerReferrer && (referrer == null || referrer in PLATFORM_REFERRERS)

    /** [read] checks the intent's extras; a malformed Parcelable throws there, and such a start is not trusted. */
    fun callerWroteReferrer(read: () -> Boolean): Boolean = runCatching(read).getOrDefault(true)

    /**
     * Whether Senko is the device's assistant: the assistant role on Android 10+; before that, the `assistant`
     * secure setting (the assist app's component), which is what the platform itself read.
     */
    fun isAssistant(context: Context): Boolean = runCatching {
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.Q) {
            context.getSystemService(android.app.role.RoleManager::class.java)?.isRoleHeld(android.app.role.RoleManager.ROLE_ASSISTANT) == true
        } else {
            android.provider.Settings.Secure.getString(context.contentResolver, "assistant")
                ?.let(android.content.ComponentName::unflattenFromString)?.packageName == context.packageName
        }
    }.getOrDefault(false)

    /**
     * The intent that starts voice mode, or with [route] `camera_chat` opens the camera, from one of Senko's own entry
     * points (call it in this process).
     */
    fun trustedIntent(context: Context, route: String = "voice_chat"): Intent = Intent(context, MainActivity::class.java).apply {
        action = Intent.ACTION_VIEW
        data = Uri.parse("senko://action/$route")
        flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
        putExtra(EXTRA_TICKET, mint())
    }

    /** Reads and redeems [intent]'s ticket. */
    fun trusted(intent: Intent?): Boolean {
        val ticket = runCatching { intent?.getStringExtra(EXTRA_TICKET) }.getOrNull() ?: return false
        return redeem(ticket).also { com.usesenko.app.logging.AppLogger.info("VoiceStart", "voice ticket redeemed: $it") }
    }
}
