package com.usesenko.app.code.run

import java.util.UUID
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/**
 * A build machine the person added in Settings › Build machines: their computer or a server Code reaches over SSH with
 * this device's key ([CodeDeviceKey]; there is no password, and nothing here is a secret). Kept in Code's app data
 * ([BuildMachineStore]), never in a project or anywhere a Code shell can read or write. Every field is the person's text:
 * shown through CodeVisibleText, never trusted as markup. The rules are the engine's (`Machine::check`,
 * code/engine/src/remote/mod.rs), checked here first so the editor can say which field to fix. [toString] names no host
 * or user. iOS twin: Code/Run/BuildMachine.swift.
 */
data class BuildMachine(
    val id: UUID = UUID.randomUUID(),
    val name: String = "",
    val host: String = "",
    val port: Int = DEFAULT_PORT,
    val user: String = "",
    val workFolder: String = DEFAULT_WORK_FOLDER,
) {
    /** `user@host:port`, an IPv6 address in brackets. */
    val address: String
        get() {
            val bare = if (host.startsWith("[") && host.endsWith("]")) host.substring(1, host.length - 1) else host
            val shown = if (':' in bare) "[$bare]" else bare
            return "$user@$shown:$port"
        }

    /** The machine as the engine takes it (`{"id","name","host","port","user","workFolder"}`, the id in lowercase). */
    fun engineForm(): JsonObject = JsonObject(mapOf(
        "id" to JsonPrimitive(id.toString().lowercase()),
        "name" to JsonPrimitive(name),
        "host" to JsonPrimitive(host),
        "port" to JsonPrimitive(port),
        "user" to JsonPrimitive(user),
        "workFolder" to JsonPrimitive(workFolder),
    ))

    override fun toString(): String = "BuildMachine($id)"

    companion object {
        const val DEFAULT_PORT = 22
        /** Where mirrors go unless the person picks another folder: `<workFolder>/<project>`. */
        const val DEFAULT_WORK_FOLDER = "~/senko-builds"
        const val MAX_NAME_BYTES = 128
        const val MAX_HOST_BYTES = 253
        const val MAX_USER_BYTES = 64
        const val MAX_WORK_FOLDER_BYTES = 1024

        /**
         * The host as the engine pins and compares it: lowercase, no final dot, an IPv6 address without brackets in its
         * short form (RFC 5952, as the engine prints it); null for a host the rules refuse. Never looks a name up.
         */
        fun normalizedHost(host: String): String? {
            val bracketed = host.startsWith("[") && host.endsWith("]") && host.length > 2
            val bare = if (bracketed) host.substring(1, host.length - 1) else host
            ipv4(bare)?.let { return if (bracketed) null else it.joinToString(".") }
            ipv6(bare)?.let { return format6(it) }
            if (bracketed || bare.isEmpty()) return null
            val name = host.removeSuffix(".")
            if (name.isEmpty() || name.toByteArray(Charsets.UTF_8).size > MAX_HOST_BYTES) return null
            val ok = name.split('.').all { label ->
                label.isNotEmpty() && label.length <= 63 && !label.startsWith("-") && !label.endsWith("-") &&
                    label.all { it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' || it == '-' }
            }
            return if (ok) name.lowercase() else null
        }

        /** Four decimal parts 0–255 with no leading zeros (as the engine's parser takes them). */
        private fun ipv4(text: String): IntArray? {
            val parts = text.split('.')
            if (parts.size != 4) return null
            val out = IntArray(4)
            for ((i, part) in parts.withIndex()) {
                if (part.isEmpty() || part.length > 3 || !part.all { it in '0'..'9' } || (part.length > 1 && part[0] == '0')) return null
                out[i] = part.toInt().takeIf { it <= 255 } ?: return null
            }
            return out
        }

        /** Eight 16-bit groups, `::` at most once, an IPv4 tail allowed; no zone. */
        private fun ipv6(text: String): IntArray? {
            if (':' !in text || text.any { !(it.isDigit() || it in 'a'..'f' || it in 'A'..'F' || it == ':' || it == '.') }) return null
            var body = text
            var tail: IntArray? = null
            val lastColon = body.lastIndexOf(':')
            if ('.' in body.substring(lastColon + 1)) {
                val v4 = ipv4(body.substring(lastColon + 1)) ?: return null
                tail = intArrayOf((v4[0] shl 8) or v4[1], (v4[2] shl 8) or v4[3])
                body = body.substring(0, lastColon + 1) + "0:0"
            }
            if ('.' in body) return null
            val doubles = body.split("::")
            if (doubles.size > 2) return null
            fun groups(part: String): List<Int>? = if (part.isEmpty()) emptyList() else part.split(':').map { g ->
                if (g.isEmpty() || g.length > 4) return null
                g.toInt(16)
            }
            val head = groups(doubles[0]) ?: return null
            val out: List<Int> = if (doubles.size == 2) {
                val rest = groups(doubles[1]) ?: return null
                if (head.size + rest.size > 7) return null
                head + List(8 - head.size - rest.size) { 0 } + rest
            } else {
                if (head.size != 8) return null
                head
            }
            val array = out.toIntArray()
            tail?.let { array[6] = it[0]; array[7] = it[1] }
            return array
        }

        /** RFC 5952: lowercase, no leading zeros, the first longest run of two or more zero groups as `::`; `::ffff:a.b.c.d` for a mapped IPv4 address. */
        private fun format6(g: IntArray): String {
            if (g.take(5).all { it == 0 } && g[5] == 0xffff) return "::ffff:${g[6] shr 8}.${g[6] and 255}.${g[7] shr 8}.${g[7] and 255}"
            var bestStart = -1
            var bestLength = 0
            var i = 0
            while (i < 8) {
                if (g[i] == 0) {
                    var j = i
                    while (j < 8 && g[j] == 0) j++
                    if (j - i > bestLength) { bestStart = i; bestLength = j - i }
                    i = j
                } else {
                    i++
                }
            }
            if (bestLength < 2) return g.joinToString(":") { Integer.toHexString(it) }
            val left = g.take(bestStart).joinToString(":") { Integer.toHexString(it) }
            val right = g.drop(bestStart + bestLength).joinToString(":") { Integer.toHexString(it) }
            return "$left::$right"
        }
    }
}

/** What makes a machine unusable, one per field. [wire] matches iOS's raw values (and the test ids `code.machines.issue.<wire>`). */
enum class BuildMachineIssue(val wire: String) {
    EMPTY_NAME("emptyName"),
    /** Over 128 bytes, or a control character. */
    BAD_NAME("badName"),
    /** Not a host name or an IP address: `user@host`, `host:22`, spaces and options are refused. */
    BAD_HOST("badHost"),
    /** Not 1 to 65535. */
    BAD_PORT("badPort"),
    EMPTY_USER("emptyUser"),
    /** Not 1 to 64 of `A-Z a-z 0-9 . _ -`, or starting with `-`. */
    BAD_USER("badUser"),
    /**
     * Not absolute (`/…`) or in the home folder (`~/…`); `/`, `~`, `~/` and `$HOME` themselves, a `..` part, a control
     * character or over 1024 bytes. Mirrors replace what is in `<workFolder>/<project>`, so the home folder or the whole
     * disk can never be one.
     */
    WORK_FOLDER_UNSAFE("workFolderUnsafe"),
    ;

    companion object {
        /** Every issue of [machine], in field order; empty when it is usable. */
        fun of(machine: BuildMachine): List<BuildMachineIssue> = buildList {
            val name = machine.name
            if (name.isBlank()) add(EMPTY_NAME)
            else if (name.toByteArray(Charsets.UTF_8).size > BuildMachine.MAX_NAME_BYTES || name.any(Char::isISOControl)) add(BAD_NAME)
            if (BuildMachine.normalizedHost(machine.host) == null) add(BAD_HOST)
            if (machine.port !in 1..65535) add(BAD_PORT)
            if (machine.user.isEmpty()) add(EMPTY_USER) else if (!userOk(machine.user)) add(BAD_USER)
            if (!workFolderOk(machine.workFolder)) add(WORK_FOLDER_UNSAFE)
        }

        private fun userOk(user: String) = user.length <= BuildMachine.MAX_USER_BYTES && !user.startsWith("-") &&
            user.all { it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' || it == '.' || it == '_' || it == '-' }

        private fun workFolderOk(folder: String): Boolean {
            if (folder.isEmpty() || folder.toByteArray(Charsets.UTF_8).size > BuildMachine.MAX_WORK_FOLDER_BYTES || folder.any(Char::isISOControl)) return false
            val rest = when {
                folder.startsWith("~/") -> folder.substring(2)
                folder.startsWith("/") -> folder.substring(1)
                else -> return false
            }
            val parts = rest.split('/').filter { it.isNotEmpty() && it != "." }
            return parts.isNotEmpty() && ".." !in parts
        }
    }
}
