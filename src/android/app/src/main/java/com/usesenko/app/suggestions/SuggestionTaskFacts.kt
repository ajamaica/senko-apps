package com.usesenko.app.suggestions

/** What a task needs the person to have granted before it can work. */
enum class TaskAccess { NONE, CALENDAR, LOCATION, CONTACTS, HOMEKIT }

/** Per-task facts the suggestion planner reads, looked up by Explore task id. */
object SuggestionTaskFacts {
    private val access = mapOf(
        "agenda" to TaskAccess.CALENDAR, "event" to TaskAccess.CALENDAR,
        "weather" to TaskAccess.LOCATION, "location" to TaskAccess.LOCATION,
        "contacts" to TaskAccess.CONTACTS,
        "home" to TaskAccess.HOMEKIT, "scene" to TaskAccess.HOMEKIT,
    )

    private val unattendedIds = setOf("agenda", "weather", "location", "device")

    fun access(taskId: String): TaskAccess = access[taskId] ?: TaskAccess.NONE

    /** Whether the task can run on its own, without the person present. */
    fun unattended(taskId: String): Boolean = taskId in unattendedIds

    /** Order in which "try this" offers tasks the person has not used yet. */
    val tryThisOrder: List<String> = listOf("agenda", "weather", "web", "research", "flappy", "translate", "rewrite")
}
