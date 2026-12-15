package com.usesenko.app.sandbox.offload

import com.usesenko.app.offload.ShizukuManager
import com.usesenko.app.sandbox.NativeOffloadResult
import org.json.JSONObject

/** Keeps the existing internal entry point while reporting the resumed component. */
internal object RetainedShizukuActivity : ShizukuReplies() {
    fun handle(args: OffloadArgs): NativeOffloadResult {
        val process = ShizukuManager.runProcess(
            arrayOf("dumpsys", "activity", "activities"),
            timeoutMs = 6_000,
        )
        if (process.exitCode != 0) {
            val message = process.combined.takeIf(String::isNotBlank)
                ?: "command failed (exitCode=${process.exitCode})"
            return errEnvelope("OPERATION_FAILED", message, args)
        }
        val component = resumedComponent(process.stdout)
        val data = JSONObject()
            .put("packageName", component?.first ?: "unknown")
            .put("activityName", component?.second ?: "unknown")
        return okEnvelope(data, args)
    }

    private fun resumedComponent(dump: String): Pair<String, String>? {
        val lines = dump.lineSequence().map(String::trim).toList()
        // Prefer the modern foreground owner over legacy resumed records.
        for ((key, separator) in listOf("topResumedActivity" to '=', "mResumedActivity" to ':')) {
            for (line in lines) {
                if (!line.startsWith(key)) continue
                val assignment = line.substring(key.length).trimStart()
                if (assignment.firstOrNull() != separator) continue
                val record = assignment.substring(1).trimStart()
                if (!record.startsWith("ActivityRecord{") || '}' !in record) continue
                val tokens = record.removePrefix("ActivityRecord{")
                    .substringBefore('}').trim().split(Regex("\\s+"))
                if (tokens.size < 3) continue
                val user = tokens[1]
                if (user.length < 2 || user.first() != 'u' || user.drop(1).any { it !in '0'..'9' }) continue
                decodeComponent(tokens[2])?.let { return it }
            }
        }
        return null
    }

    private fun decodeComponent(token: String): Pair<String, String>? {
        val slash = token.indexOf('/')
        if (slash <= 0 || slash != token.lastIndexOf('/') || slash == token.lastIndex) return null
        val packageName = token.substring(0, slash)
        val recordedClass = token.substring(slash + 1)
        val activityName = if (recordedClass.startsWith('.')) packageName + recordedClass else recordedClass
        if (!qualifiedIdentifier(packageName) || !qualifiedIdentifier(activityName)) return null
        return packageName to activityName
    }

    private fun qualifiedIdentifier(name: String): Boolean = name.split('.').all { part ->
        part.isNotEmpty() && Character.isJavaIdentifierStart(part.first()) &&
            part.drop(1).all(Character::isJavaIdentifierPart)
    }
}
