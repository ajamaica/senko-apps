package com.usesenko.app.webapp

import android.content.Context
import com.usesenko.app.data.db.WebAppShortcutEntity
import com.usesenko.app.sandbox.SandboxKernel
import java.io.File

/** Resolves persisted shortcuts without allowing local attachments to change owner. */
object WebAppPathResolver {
    fun resolve(context: Context, shortcut: WebAppShortcutEntity): File? {
        val path = shortcut.htmlPath
        val resolved = when (shortcut.pathScope) {
            "shared", "mount" -> SandboxKernel.resolveHostPath(path)
            "session_attachment" -> {
                val session = shortcut.scopeContext ?: return null
                if (session.isEmpty() || session == "." || session == ".." ||
                    session.any { it == '/' || it == '\u0000' }
                ) return null

                // Shortcuts saved under the old guest root still open.
                val guestPath = com.usesenko.app.sandbox.GuestPaths.normalize(path)
                if (guestPath.startsWith("/var/senko/")) {
                    SandboxKernel.resolveSessionHostPath(session, guestPath, context)
                } else {
                    localAttachment(context, session, path)
                }
            }
            else -> null
        }
        return resolved?.takeIf { it.isFile }
    }

    private fun localAttachment(context: Context, session: String, path: String): File? {
        val files = context.filesDir
        val relativeRoot = "sessions/$session/attachments"
        val directory = File(files, relativeRoot)
        val candidate = File(directory, path)
        if (!candidate.isFile) return null

        // Canonicalizing filesDir permits Android's own app-directory aliases.
        // Every component beneath that anchor must retain its selected owner.
        val expectedRoot = File(files.canonicalFile, relativeRoot)
        if (directory.canonicalFile != expectedRoot) return null
        if (!candidate.canonicalFile.toPath().startsWith(expectedRoot.toPath())) return null
        return candidate
    }

    fun inferScope(hostFile: File): Triple<String, String?, String>? {
        val absolute = hostFile.absolutePath
        var selectedGuest: String? = null
        var selectedHostLength = -1
        for ((guest, host) in SandboxKernel.bindMounts) {
            val prefix = host.trimEnd('/')
            if (prefix.length <= selectedHostLength) continue
            if (absolute == prefix || absolute.startsWith("$prefix/")) {
                selectedGuest = guest
                selectedHostLength = prefix.length
            }
        }
        val guest = selectedGuest ?: return null
        val resultPath = guest + absolute.substring(selectedHostLength)
        if (guest == "/var/senko/shared") return Triple("shared", null, resultPath)
        val mounts = "/var/senko/mounts/"
        if (!guest.startsWith(mounts)) return null
        return Triple("mount", guest.substring(mounts.length).substringBefore('/'), resultPath)
    }
}
