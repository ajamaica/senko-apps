package com.usesenko.app.sandbox

import java.util.concurrent.ConcurrentHashMap

/**
 * Where a chat's command runs ([ExecutionCoordinator.execute]). [Chat] is the chat's own persistent shell, as before:
 * `/root`, the chat's whole environment. [CodeProject] is a Code project's shell: a fresh one-shot `/bin/sh` per command
 * (nothing carries over between commands), started in [guestRoot] (the project root, the folder the classifier reads
 * scripts from) with its own empty [home], and an environment without the GitHub token or SSH material
 * (CodeShellEnvironment). iOS twin: ShellScope in Terminal/ExecutionCoordinator.swift.
 */
sealed interface ShellScope {
    data object Chat : ShellScope

    data class CodeProject(val guestRoot: String, val home: String) : ShellScope {
        /** The command's first lines: its HOME made, then the project root (`'` escaped). */
        val startLine: String get() = "mkdir -p ${quote(home)} 2>/dev/null; cd ${quote(guestRoot)} || exit;"
    }

    companion object {
        /** The chat shell's first line, byte for byte as before. */
        const val CHAT_START_LINE = "cd /root || exit;"

        internal fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"
    }
}

/**
 * The native host tools (`senko-*`, `android-*` offload handlers) a process in a Code conversation's shell may call. A
 * host tool runs outside the shell's scope (another chat, the person's data, scheduled runs), so the default is none:
 * NativeOffloadServer refuses every other one for such a conversation, by its stored kind, at its one dispatch point. An
 * entry belongs here only when the tool is read-only, touches only this conversation and a Code command can't work
 * without it. Empty: no Code command needs one today.
 */
object CodeShellHostTools {
    val ALLOWED: Set<String> = emptySet()

    /** What a refused host tool answers (stderr), and its exit (iOS NativeTool.Exit.notAvailable). */
    // l10n-ok: model-only tool result.
    fun refusal(name: String) = "unavailable: $name isn't available in a Code project's shell. Finish this turn and tell the user what you wanted it to do.\n"

    /**
     * [refusal] for a session [known] to be a Code project's; otherwise (taken for one only because the chat store
     * couldn't answer, which an ordinary chat can hit) words that don't name Code.
     */
    // l10n-ok: model-only tool result.
    fun refusalFor(name: String, known: Boolean) = if (known) refusal(name) else
        "unavailable: $name can't run right now because the chat store couldn't be read. Try again in a moment; if it keeps failing, tell the user.\n"
    const val EXIT = 4
}

/** A command for a conversation that owns its shell (a Code project's), asked for in the chat's own scope: nothing ran. */
class ShellUnavailableException : IllegalStateException("shell_unavailable") // l10n-ok: model-only error code

/**
 * Sessions whose conversation owns its shell (a Code project's): marked by their first project-scoped command, by the
 * chat refusing them a shell, or by their stored document kind. Once marked, [ExecutionCoordinator.execute] refuses the
 * chat's own scope for them, whoever asks (wait checks, probes, card actions, anything later), and `senko-wait` refuses
 * to schedule. For the app's run; after a relaunch the stored kind marks them again. iOS twin: ShellScopeRegistry.
 */
object ShellScopeRegistry {
    private val owned: MutableSet<String> = ConcurrentHashMap.newKeySet()

    /** Marks [sessionId]; true when it wasn't marked before. */
    fun markOwned(sessionId: String): Boolean = owned.add(sessionId)

    fun isOwned(sessionId: String): Boolean = sessionId in owned

    /** Tests only. */
    internal fun resetForTests() = owned.clear()
}
