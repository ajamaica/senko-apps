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

    private val calendarWriteWords = listOf(
        "add ", "create ", "schedule a ", "schedule an ", "book ", "move ", "cancel ", "delete ", "remove ", "edit ", "update ", "reschedule ",
    )

    /**
     * Maps a short manual user prompt to an unattended task id so repeated natural-language asks
     * (not only Home chip taps) can qualify for "Offer routines".
     */
    fun inferredRoutineTaskId(prompt: String, customPrompts: List<Pair<String, String>> = emptyList()): String? {
        val trimmed = prompt.trim()
        if (trimmed.isEmpty() || trimmed.length > 160) return null
        customPrompts.firstOrNull { (_, p) -> p.trim().equals(trimmed, ignoreCase = true) }?.let { return it.first }
        val lower = trimmed.lowercase()
        if ("weather" in lower || "forecast" in lower || "temperature outside" in lower) return "weather"
        if (("calendar" in lower || "schedule" in lower || "agenda" in lower || "events" in lower || "meetings" in lower) &&
            calendarWriteWords.none { it in lower }) return "agenda"
        if ("where am i" in lower || "my location" in lower || "current location" in lower) return "location"
        if ("battery" in lower || "device info" in lower || "storage" in lower || "free space" in lower) return "device"
        return null
    }
}
