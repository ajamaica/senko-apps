package com.usesenko.app.ui.chat.engine.tools

import java.util.Base64
import org.json.JSONObject

/** A `shell_execute` call's arguments, with their defaults and bounds. */
internal data class ShellCall(
    val command: String,
    val timeoutSeconds: Int,
    val delaySeconds: Int,
    val title: String,
) {
    companion object {
        const val DEFAULT_TITLE = "shell_execute"
        const val MAX_TIMEOUT_SECONDS = 900

        /** Exit code of a command the shell's time limit stopped. */
        const val TIMED_OUT_EXIT = 124

        /** Exit code for "command not found". */
        const val NOT_FOUND_EXIT = 127

        /** Throws on text that is not a JSON object. */
        fun parse(argsJson: String): ShellCall {
            val args = JSONObject(argsJson)
            return ShellCall(
                command = args.optString("command", ""),
                timeoutSeconds = args.optInt("timeout", MAX_TIMEOUT_SECONDS).coerceIn(1, MAX_TIMEOUT_SECONDS),
                delaySeconds = args.optInt("delay", 0).coerceAtLeast(0),
                title = args.optString("tool_title", DEFAULT_TITLE),
            )
        }

        /** Time left before a delayed command runs: `m:ss` from a minute up, else `Ns`. */
        fun waitLabel(secondsLeft: Int): String =
            if (secondsLeft >= 60) "%d:%02d".format(secondsLeft / 60, secondsLeft % 60) else "${secondsLeft}s"
    }
}

/**
 * Runs a script under bash when the sandbox's default shell would misread
 * it: the script travels base64 encoded, so no quoting can break, into a
 * temporary file bash runs. A missing bash exits with [missingBashExit].
 */
internal object BashWrapper {

    fun wrap(script: String, missingBashExit: Int): String {
        val body = if (script.endsWith("\n")) script else script + "\n"
        val encoded = Base64.getEncoder().encodeToString(body.toByteArray(Charsets.UTF_8))
        return "( command -v bash >/dev/null 2>&1 || exit $missingBashExit; printf %s '$encoded' | base64 -d > " +
            "/tmp/.senko-exec-\$\$.sh && bash /tmp/.senko-exec-\$\$.sh; rc=\$?; rm -f /tmp/.senko-exec-\$\$.sh; exit \$rc )"
    }

    /** The wrapper's exit code when bash went missing, as is or shifted into the high byte. */
    fun bashWentMissing(exitCode: Int, missingBashExit: Int): Boolean =
        exitCode == missingBashExit || exitCode == missingBashExit shl 8
}
