package com.usesenko.app.ui.chat

internal data class ChatSkillChoice(
    val id: String,
    val name: String,
    val description: String,
    val managed: Boolean = false,
)

internal class ChatSkillSelection(
    private val rows: () -> List<ChatSkillChoice>,
    private val read: (String) -> Boolean,
    private val write: (String, Boolean) -> Unit,
) {
    fun visible(query: String): List<ChatSkillChoice> {
        val term = query.trim()
        return rows().filter { !it.managed && (term.isEmpty() || it.name.contains(term, ignoreCase = true) || it.description.contains(term, ignoreCase = true)) }
    }
    fun enabled(id: String): Boolean = read(id)
    fun allEnabled(scope: List<ChatSkillChoice>): Boolean = scope.isNotEmpty() && scope.all { read(it.id) }
    fun apply(scope: List<ChatSkillChoice>, enabled: Boolean) {
        val available = rows().filterNot { it.managed }.mapTo(mutableSetOf()) { it.id }
        scope.map { it.id }.distinct().filter { it in available }.forEach { write(it, enabled) }
    }
}
