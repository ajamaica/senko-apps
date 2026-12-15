package com.usesenko.app.code.run

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.senko.CodeProjectSettingsStore
import com.usesenko.app.code.senko.CodeRunCommand
import java.util.UUID

/**
 * A project's saved run commands, kept in its Senko settings (`CodeProjectSettings.runCommands`, app data, never the
 * project folder). Read from disk when made and after every change, so what the tab shows is what is stored. Only the
 * person's own taps in the Run tab change them; every command written carries its id. iOS twin:
 * Code/Run/CodeRunCommandStore.swift.
 */
class CodeRunCommandStore(private val project: CodeProjectId, private val settings: CodeProjectSettingsStore) {
    var commands by mutableStateOf(emptyList<CodeRunCommand>())
        private set

    init { reload() }

    fun reload() {
        val seen = HashSet<UUID>()
        // A repeated id (a hand-edited file) keeps its first command only, so a row's id always names one command.
        commands = settings.settings(project).runCommands.filter { seen.add(it.key) }.map { it.withId() }
    }

    fun command(id: UUID): CodeRunCommand? = commands.firstOrNull { it.key == id }

    /** Adds [command], or replaces the one with its id. False when it can't be saved (a bad command, the list full, the write failed). */
    fun save(command: CodeRunCommand): Boolean {
        if (CodeRunCommands.problem(command.command) != null) return false
        val stored = command.withId()
        val exists = commands.any { it.key == stored.key }
        if (!exists && commands.size >= MAX_COMMANDS) return false
        val ok = settings.update(project) { current ->
            val list = current.runCommands.toMutableList()
            val index = list.indexOfFirst { it.key == stored.key }
            if (index >= 0) list[index] = stored else list += stored
            current.copy(runCommands = list)
        }
        reload()
        return ok
    }

    fun delete(id: UUID): Boolean {
        val ok = settings.update(project) { current -> current.copy(runCommands = current.runCommands.filter { it.key != id }) }
        reload()
        return ok
    }

    private fun CodeRunCommand.withId() = if (id == key.toString().uppercase()) this else copy(id = key.toString().uppercase())

    companion object {
        const val MAX_COMMANDS = 50
    }
}
