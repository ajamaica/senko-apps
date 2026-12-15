package com.usesenko.app.sandbox.offload

import java.io.File

/** Only the runtime owner can establish an offload's chat identity. */
object OffloadSession {
    private val UUID = Regex("[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}")

    sealed interface Origin {
        data class Shell(val sessionId: String?) : Origin
        data object Unknown : Origin
    }

    fun originOf(request: com.usesenko.app.sandbox.NativeOffloadRequest, filesDir: File): Origin {
        val runtime = request.runtime ?: return Origin.Unknown
        val session = runtime.scope.sessionId
        return if (session == null || plausible(filesDir, session)) Origin.Shell(session) else Origin.Unknown
    }

    fun plausible(filesDir: File, sessionId: String): Boolean =
        UUID.matches(sessionId) && File(filesDir, "senko-sessions/$sessionId").isDirectory
}
