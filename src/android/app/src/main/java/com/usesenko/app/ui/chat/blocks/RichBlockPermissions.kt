package com.usesenko.app.ui.chat.blocks

import com.usesenko.app.sandbox.offload.OffloadGate

/**
 * Permission lookup for card commands (src/shared/blocks/README.md, "Allowlist"). A card asks with the
 * same `(tool, label)` pair the handler's own [OffloadGate] call uses, so one "Allow in this session"
 * grant covers both. A command with no entry is refused: asking under its own name would gate on a
 * tool no handler checks.
 */
internal object RichBlockPermissions {
    suspend fun check(
        command: String,
        permissions: Map<String, Pair<String, String>> = OffloadGate.commandPermissions,
        ask: suspend (tool: String, title: String) -> Boolean,
    ): Boolean {
        val (tool, title) = permissions[command] ?: return false
        return ask(tool, title)
    }

    /** Allowlisted commands with no permission entry, sorted; must be empty for the shipped allowlist. */
    fun missingEntries(
        allowlist: RichBlockAllowlist,
        permissions: Map<String, Pair<String, String>> = OffloadGate.commandPermissions,
    ): List<String> = allowlist.values.flatMap { it.keys }.distinct().filter { it !in permissions }.sorted()
}
