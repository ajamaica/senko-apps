package com.usesenko.app.sandbox.offload

import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import kotlinx.coroutines.runBlocking
import org.json.JSONObject

/** Converts permission decisions into the native command protocol. */
internal object OffloadGate {
    /** The commands the app checks: today's, plus `senko-code` while Code is on. */
    val commandPermissions: Map<String, Pair<String, String>> = commandPermissionsFor(com.usesenko.app.code.core.CodeFeature.isEnabled)

    /**
     * Every checked command, with `senko-code` (right after `senko-images`) or exactly today's map (pure, for tests).
     * `senko-machines` is not one: its row only turns it off, and it asks on its own card every time (MachinesOffloadHandler).
     */
    fun commandPermissionsFor(code: Boolean): Map<String, Pair<String, String>> = listOf(
        "android-location" to "location",
        "android-maps" to "location",
        "android-contacts" to "contacts",
        "android-calendar" to "calendar",
        "android-clipboard" to "clipboard",
        "android-photos" to "photos",
        "android-sensors" to "sensors",
        "android-nfc" to "nfc",
        "android-shizuku-cli" to "shizuku_cli",
        "senko-images" to "images",
    ).plus(if (code) listOf("senko-code" to "code") else emptyList()).plus(listOf(
        "senko-docs" to "documents",
        "senko-slides" to "slides",
        "senko-sheets" to "sheets",
        "senko-videos" to "videos",
    )).associate { (command, tool) -> command to (tool to command) }

    /**
     * Why a background check (nobody there to answer) may not run [argv] at all, or null when it may: a command, or
     * the form of one, that reads what a permission row guards needs that row set to Allow. Besides the commands in
     * [commandPermissions]: android-weather without coordinates (the location) and android-notification's list
     * (other apps' notifications).
     */
    fun backgroundRefusal(handler: String, argv: List<String>): String? {
        val raw = argv.drop(1)
        val tool = commandPermissions[handler]?.first ?: when {
            handler == "android-weather" && WeatherCommand.readsDeviceLocation(raw) -> "location"
            handler == "android-notification" && NotificationReads.reads(raw) -> NotificationReads.PERMISSION
            else -> null
        } ?: return null
        return handler.takeIf { OffloadPermissionManager.getLevel(tool) != OffloadPermissionManager.PermissionLevel.BYPASS }
    }

    fun allow(toolName: String, displayName: String, sessionId: String? = null): Boolean = runBlocking {
        OffloadPermissionManager.checkPermission(toolName, displayName, session(sessionId))
    }

    fun allow(toolName: String, displayName: String, request: NativeOffloadRequest): Boolean =
        allow(toolName, displayName, request.sessionId)

    fun enforce(
        toolName: String,
        displayName: String,
        args: OffloadArgs,
        request: NativeOffloadRequest? = null,
    ): NativeOffloadResult? =
        if (allow(toolName, displayName, request?.sessionId)) null
        else denied(args, deniedMessage(displayName))

    fun enforceWithin(
        toolName: String,
        displayName: String,
        args: OffloadArgs,
        request: NativeOffloadRequest?,
        timeoutMs: Long,
    ): NativeOffloadResult? {
        val answer = runBlocking {
            OffloadPermissionManager.ask(toolName, displayName, session(request?.sessionId), timeoutMs)
        }
        return when (answer) {
            true -> null
            false -> denied(args, deniedMessage(displayName))
            null -> denied(args, "The permission prompt for $displayName timed out. Nothing was written.")
        }
    }

    private fun session(id: String?): String = id ?: OffloadPermissionManager.OFFLOAD_GLOBAL_SESSION_ID

    /** The refusal [enforce] answers with, for a caller that ran its own check (LocationPass). */
    fun refusal(args: OffloadArgs, displayName: String): NativeOffloadResult = denied(args, deniedMessage(displayName))

    private fun deniedMessage(title: String): String =
        "Agent is not allowed to use $title. Open Settings → Permissions to change."

    private fun denied(args: OffloadArgs, message: String): NativeOffloadResult {
        val body = JSONObject().put("error", "permission_denied").put("message", message).toString()
        return NativeOffloadResult(126, OffloadOutput.formatBody(body, args) + "\n")
    }
}
