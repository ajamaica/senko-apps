package com.usesenko.app.data

import com.usesenko.app.data.repository.EnvVarRepository

object EnvVarRedactor {
    const val MIN_MATCH_LEN = 5
    const val SYSTEM_REMINDER = "<system-reminder>Privacy mode is ON: one or more environment variable values were detected in this output and have been masked. Prefer running commands that consume secrets via environment variable references (e.g. `curl -H \"Authorization: Bearer \$API_KEY\" ...`) rather than echoing them. If the user needs to inspect raw values, ask them to disable Privacy Mode at Settings → Environment Variables.</system-reminder>"
    var envVarRepository: EnvVarRepository? = null

    fun mask(value: String): String = if (value.length < 8) "*".repeat(value.length)
        else value.take(2) + "*".repeat(value.length - 4) + value.takeLast(2)

    fun redact(output: String, values: Collection<String>): Pair<String, Int> {
        var result = output
        var matched = 0
        values.filter { it.length >= MIN_MATCH_LEN }.distinct().sortedByDescending { it.length }.forEach { value ->
            if (result.contains(value)) { result = result.replace(value, mask(value)); matched++ }
        }
        return result to matched
    }
    fun redactIfEnabled(output: String): Pair<String, Int> {
        if (!EnvVarPrivacyStore.isEnabled) return output to 0
        val repository = envVarRepository ?: return output to 0
        val (masked, count) = redact(output, repository.allAsDict().values)
        return (if (count > 0) "$masked\n\n$SYSTEM_REMINDER" else masked) to count
    }
}
