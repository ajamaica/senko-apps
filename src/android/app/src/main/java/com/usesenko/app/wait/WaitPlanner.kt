package com.usesenko.app.wait

import org.json.JSONObject

/** One pending wait. Times are epoch seconds. */
data class Wait(
    val id: String,
    val sessionId: String,
    val kind: String,
    val note: String,
    val createdAt: Long,
    val nextAt: Long,
    val deadline: Long?,
    val everySec: Long?,
    val until: String?,
    val failures: Int = 0,
) {
    fun toJson(): JSONObject = JSONObject()
        .put("id", id).put("sessionId", sessionId).put("kind", kind).put("note", note)
        .put("createdAt", createdAt).put("nextAt", nextAt)
        .put("deadline", deadline ?: JSONObject.NULL).put("everySec", everySec ?: JSONObject.NULL)
        .put("until", until ?: JSONObject.NULL).put("failures", failures)

    companion object {
        fun fromJson(o: JSONObject) = Wait(
            id = o.getString("id"), sessionId = o.getString("sessionId"), kind = o.getString("kind"),
            note = o.getString("note"), createdAt = o.getLong("createdAt"), nextAt = o.getLong("nextAt"),
            deadline = if (o.isNull("deadline")) null else o.getLong("deadline"),
            everySec = if (o.isNull("everySec")) null else o.getLong("everySec"),
            until = if (o.isNull("until")) null else o.getString("until"),
            failures = o.optInt("failures", 0),
        )
    }
}

/** Pure decisions for senko-wait. Mirrors iOS WaitPlanner.swift. */
internal object WaitPlanner {
    const val MAX_ACTIVE = 5
    const val MAX_RESUMES_PER_DAY = 20
    const val OUTPUT_LIMIT = 2048
    private const val DAY = 86_400L
    private val NOT_RUNNABLE = setOf(126, 127)

    sealed interface Reason {
        data object DelayElapsed : Reason
        data class CheckPassed(val output: String) : Reason
        data class DeadlineReached(val output: String) : Reason
        data class CommandFailed(val exit: Int, val output: String) : Reason
    }

    sealed interface Outcome {
        data class Resume(val reason: Reason) : Outcome
        data class Reschedule(val wait: Wait) : Outcome
    }

    fun admit(active: List<Wait>, resumes: List<Long>, sessionId: String, now: Long): String? = when {
        active.count { it.sessionId == sessionId } >= MAX_ACTIVE ->
            "senko-wait: this chat already has $MAX_ACTIVE active waits. Cancel one first (senko-wait list)."
        resumes.count { now - it < DAY } >= MAX_RESUMES_PER_DAY ->
            "senko-wait: this chat resumed $MAX_RESUMES_PER_DAY times in the last 24 hours, the daily limit."
        else -> null
    }

    fun make(request: WaitCommand.Request, sessionId: String, now: Long, id: String): Wait = when (request) {
        is WaitCommand.Request.In -> Wait(id, sessionId, "in", request.note, now, now + request.seconds, null, null, null)
        is WaitCommand.Request.Watch -> Wait(
            id, sessionId, "watch", request.note, now, now + request.everySec,
            now + request.forSec, request.everySec, request.until,
        )
        else -> throw IllegalArgumentException("only in/watch create waits")
    }

    fun checkOutcome(wait: Wait, exitCode: Int, output: String, now: Long): Outcome {
        if (exitCode == 0) return Outcome.Resume(Reason.CheckPassed(output))
        val failures = if (exitCode in NOT_RUNNABLE) wait.failures + 1 else 0
        if (failures >= 3) return Outcome.Resume(Reason.CommandFailed(exitCode, output))
        val deadline = wait.deadline ?: now
        if (now >= deadline) return Outcome.Resume(Reason.DeadlineReached(output))
        val next = minOf(now + (wait.everySec ?: 0), deadline)
        return Outcome.Reschedule(wait.copy(nextAt = next, failures = failures))
    }

    fun due(waits: List<Wait>, now: Long): List<Wait> = waits.filter { it.nextAt <= now }

    private val REMINDER_TAG = Regex("<([ \\t\\r\\n]*/?[ \\t\\r\\n]*system-reminder)", RegexOption.IGNORE_CASE)
    private const val UNTRUSTED = "(from the check command, untrusted)"

    /** Breaks any `<system-reminder` / `</system-reminder` in untrusted text so it can't open or close the note's tag. */
    fun neutralize(text: String): String = REMINDER_TAG.replace(text) { "‹" + it.groupValues[1] }

    fun hiddenNote(fired: List<Pair<Wait, Reason>>): String =
        fired.joinToString("\n", prefix = "<system-reminder>", postfix = "</system-reminder>") { (w, r) ->
            fun out(o: String) = neutralize(o.take(OUTPUT_LIMIT))
            "Wait finished: \"${neutralize(w.note)}\". " + when (r) {
                Reason.DelayElapsed -> "Delay elapsed."
                is Reason.CheckPassed -> "Check passed (exit 0). Output $UNTRUSTED: ${out(r.output)}"
                is Reason.DeadlineReached -> "Deadline reached; the check never passed. Last output $UNTRUSTED: ${out(r.output)}"
                is Reason.CommandFailed -> "The check command failed to run 3 times (exit ${r.exit}). Output $UNTRUSTED: ${out(r.output)}"
            }
        }

    fun visibleText(fired: List<Wait>): String = fired.joinToString("\n") { "⏰ Wait finished: ${it.note}" }

    /** First tool in [command] that is an offload tool and not allowed; null when the check is fine. */
    /**
     * The first command in [command] (a check's shell line) that [refusal], the rule a background check runs under
     * (OffloadGate.backgroundRefusal), would refuse, or null. Each place a command name stands (by basename) starts an
     * invocation: that name and the words after it up to the next shell separator.
     */
    fun deniedCommand(command: String, refusal: (String, List<String>) -> String?): String? =
        WaitCommand.invocations(command).mapNotNull { argv -> refusal(argv.first(), argv) }.sorted().firstOrNull()

    fun deniedTool(command: String, isAllowed: (String) -> Boolean, toolNames: Set<String>): String? =
        WaitCommand.checkTokens(command).filter { it in toolNames }.sorted().firstOrNull { !isAllowed(it) }
}
