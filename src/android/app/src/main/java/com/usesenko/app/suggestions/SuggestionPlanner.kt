package com.usesenko.app.suggestions

import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

enum class SuggestionKind(val raw: String) {
    TOMORROW_BRIEF("tomorrow-brief"),
    MAKE_ROUTINE("make-routine"),
    FOLLOW_UP("follow-up"),
    // Retired: never planned again. Kept so stored history still reads and a notification already on screen still opens.
    PICK_UP("pick-up"),
    TRY_THIS("try-this");

    companion object {
        /** The kinds the person can switch and the planner may plan. */
        val active: List<SuggestionKind> = listOf(TOMORROW_BRIEF, MAKE_ROUTINE, FOLLOW_UP)

        fun fromRaw(raw: String?): SuggestionKind? = entries.firstOrNull { it.raw == raw }
    }
}

private fun JSONObject.optionalString(key: String): String? = if (has(key) && !isNull(key)) getString(key) else null
private fun JSONObject.optionalInt(key: String): Int? = if (has(key) && !isNull(key)) getInt(key) else null

data class PlannedSuggestion(
    val kind: SuggestionKind,
    /** Epoch milliseconds. */
    val fireAt: Long,
    /** The task of a routine, or the topic of a follow-up. */
    val taskId: String? = null,
    val sessionId: String? = null,
    val sessionTitle: String? = null,
    val eventCount: Int? = null,
    val usualHour: Int? = null,
    val usualMinute: Int? = null,
    /** A follow-up's words. */
    val text: String? = null,
) {
    fun toJson(): JSONObject = JSONObject().put("kind", kind.raw).put("fireAt", fireAt)
        .apply {
            taskId?.let { put("taskId", it) }
            sessionId?.let { put("sessionId", it) }
            sessionTitle?.let { put("sessionTitle", it) }
            eventCount?.let { put("eventCount", it) }
            usualHour?.let { put("usualHour", it) }
            usualMinute?.let { put("usualMinute", it) }
            text?.let { put("text", it) }
        }

    companion object {
        /** Null for an entry this version cannot read (unknown kind, bad values), so it is skipped on its own. */
        fun fromJson(o: JSONObject): PlannedSuggestion? = runCatching {
            PlannedSuggestion(
                kind = SuggestionKind.fromRaw(o.optString("kind")) ?: return null,
                fireAt = o.getLong("fireAt"),
                taskId = o.optionalString("taskId"), sessionId = o.optionalString("sessionId"),
                sessionTitle = o.optionalString("sessionTitle"), eventCount = o.optionalInt("eventCount"),
                usualHour = o.optionalInt("usualHour"), usualMinute = o.optionalInt("usualMinute"),
                text = o.optionalString("text"),
            )
        }.getOrNull()
    }
}

data class SuggestionInputs(
    val now: Long,
    val zone: ZoneId,
    val enabled: Set<SuggestionKind>,
    /** Local date to number of events that day; null means no calendar access. */
    val eventCounts: Map<LocalDate, Int>?,
    val taskUses: Map<String, List<Long>>,
    val routineCandidates: Set<String>,
    val followUps: List<SuggestionFollowUp>,
)

data class SuggestionHistory(
    val deliveries: List<Delivery> = emptyList(),
    val misses: Map<String, Int> = emptyMap(),
    val pausedUntil: Map<String, Long> = emptyMap(),
    /** Follow-up topics the person said were not useful. */
    val declinedTopics: Set<String> = emptySet(),
) {
    data class Delivery(
        val kind: SuggestionKind,
        val fireAt: Long,
        val key: String? = null,
        val tapped: Boolean = false,
        val settled: Boolean = false,
    ) {
        fun toJson(): JSONObject = JSONObject().put("kind", kind.raw).put("fireAt", fireAt)
            .put("tapped", tapped).put("settled", settled)
            .apply { key?.let { put("key", it) } }

        companion object {
            /** Null for a row this version cannot read (unknown kind, bad values), so one bad row loses only itself. */
            fun fromJson(o: JSONObject): Delivery? = runCatching {
                Delivery(
                    kind = SuggestionKind.fromRaw(o.optString("kind")) ?: return null,
                    fireAt = o.getLong("fireAt"), key = o.optionalString("key"),
                    tapped = o.optBoolean("tapped", false), settled = o.optBoolean("settled", false),
                )
            }.getOrNull()
        }
    }

    /**
     * True when a delivery of [kind] at [fireAt] was recorded, has not been tapped yet, and fired no more than
     * 48 hours before [now]; an older link opens Home only.
     */
    fun isOpenDelivery(kind: SuggestionKind, fireAt: Long, now: Long): Boolean =
        now - fireAt <= OPEN_FOR_MS && deliveries.any { it.kind == kind && it.fireAt == fireAt && !it.tapped }

    /** Marks the delivery of [kind] at [fireAt] as tapped, adding it when the scheduler has not recorded it yet. */
    fun markTapped(kind: SuggestionKind, fireAt: Long, key: String?): SuggestionHistory {
        val index = deliveries.indexOfFirst { it.kind == kind && it.fireAt == fireAt }
        val updated = if (index >= 0) {
            deliveries.mapIndexed { i, d -> if (i == index) d.copy(tapped = true) else d }
        } else {
            deliveries + Delivery(kind, fireAt, key, tapped = true)
        }
        return copy(deliveries = updated)
    }

    fun toJson(): JSONObject = JSONObject()
        .put("deliveries", JSONArray(deliveries.map { it.toJson() }))
        .put("misses", JSONObject().apply { misses.forEach { (k, v) -> put(k, v) } })
        .put("pausedUntil", JSONObject().apply { pausedUntil.forEach { (k, v) -> put(k, v) } })
        .put("declinedTopics", JSONArray(declinedTopics.sorted()))

    companion object {
        /** How long a delivered suggestion's link stays usable. */
        const val OPEN_FOR_MS = 48 * 3_600_000L

        /** What a delivery remembers about its target: the task for routines, the topic for follow-ups. */
        fun deliveryKey(kind: SuggestionKind, taskId: String?, sessionId: String?): String? = when (kind) {
            SuggestionKind.MAKE_ROUTINE, SuggestionKind.FOLLOW_UP, SuggestionKind.TRY_THIS -> taskId
            SuggestionKind.PICK_UP -> sessionId
            SuggestionKind.TOMORROW_BRIEF -> null
        }

        fun fromJson(o: JSONObject): SuggestionHistory {
            val rows = o.optJSONArray("deliveries")
            val misses = o.optJSONObject("misses")
            val paused = o.optJSONObject("pausedUntil")
            return SuggestionHistory(
                deliveries = rows?.let { r -> (0 until r.length()).mapNotNull { r.optJSONObject(it)?.let { row -> Delivery.fromJson(row) } } }.orEmpty(),
                misses = misses?.keys()?.asSequence()?.associateWith { misses.getInt(it) }.orEmpty(),
                pausedUntil = paused?.keys()?.asSequence()?.associateWith { paused.getLong(it) }.orEmpty(),
                declinedTopics = o.optJSONArray("declinedTopics")?.let { a -> (0 until a.length()).map { a.getString(it) }.toSet() }.orEmpty(),
            )
        }
    }
}

object SuggestionPlanner {
    const val HORIZON_DAYS = 14
    private const val WINDOW_START = 9 * 60
    private const val WINDOW_END = 21 * 60
    private const val HOUR_MS = 3_600_000L
    private const val DAY_MS = 86_400_000L

    /** Median local time of day, in minutes after midnight, of [times] (epoch milliseconds); null when there are none. */
    fun usualMinutes(times: List<Long>, zone: ZoneId): Int? {
        if (times.isEmpty()) return null
        val sorted = times.map { Instant.ofEpochMilli(it).atZone(zone).let { t -> t.hour * 60 + t.minute } }.sorted()
        val mid = sorted.size / 2
        return if (sorted.size % 2 == 1) sorted[mid] else (sorted[mid - 1] + sorted[mid]) / 2
    }

    /**
     * Marks past deliveries as hits or misses and pauses a kind after two misses in a row. Only a tap is a hit:
     * opening the app for something else says nothing about the suggestion. One has a day to be tapped.
     */
    fun settle(history: SuggestionHistory, now: Long): SuggestionHistory {
        val deliveries = history.deliveries.toMutableList()
        val misses = history.misses.toMutableMap()
        val paused = history.pausedUntil.toMutableMap()
        val order = deliveries.indices
            .filter { !deliveries[it].settled && deliveries[it].fireAt < now &&
                (deliveries[it].tapped || now - deliveries[it].fireAt > 24 * HOUR_MS) }
            .sortedBy { deliveries[it].fireAt }
        for (index in order) {
            val delivery = deliveries[index]
            val raw = delivery.kind.raw
            if (delivery.tapped) {
                misses[raw] = 0
            } else {
                val count = (misses[raw] ?: 0) + 1
                if (count >= 2) {
                    paused[raw] = now + 30 * DAY_MS
                    misses[raw] = 0
                } else {
                    misses[raw] = count
                }
            }
            deliveries[index] = delivery.copy(settled = true)
        }
        return history.copy(deliveries = deliveries, misses = misses, pausedUntil = paused)
    }

    /** [movableUntil] is the latest fire time a displaced suggestion may move to; null means it is dropped instead. */
    private class Candidate(val suggestion: PlannedSuggestion, val movableUntil: Long?)

    fun plan(inputs: SuggestionInputs, history: SuggestionHistory): List<PlannedSuggestion> {
        val zone = inputs.zone
        val now = inputs.now
        val today = Instant.ofEpochMilli(now).atZone(zone).toLocalDate()
        val horizonEnd = today.plusDays(HORIZON_DAYS.toLong()).atStartOfDay(zone).toInstant().toEpochMilli()

        fun day(offset: Int): LocalDate = today.plusDays(offset.toLong())
        fun localDate(ms: Long): LocalDate = Instant.ofEpochMilli(ms).atZone(zone).toLocalDate()
        fun dayIndex(ms: Long): Int = java.time.temporal.ChronoUnit.DAYS.between(today, localDate(ms)).toInt()
        fun minutes(ms: Long): Int {
            val t = Instant.ofEpochMilli(ms).atZone(zone)
            return t.hour * 60 + t.minute
        }
        // Wall-clock construction, so DST days still land inside the window.
        fun timeOn(date: LocalDate, minutes: Int): Long =
            date.atTime(minutes / 60, minutes % 60).atZone(zone).toInstant().toEpochMilli()
        fun time(offset: Int, minutes: Int): Long = timeOn(day(offset), minutes)
        fun allowed(kind: SuggestionKind, fireAt: Long): Boolean {
            if (kind !in inputs.enabled) return false
            val until = history.pausedUntil[kind.raw]
            if (until != null && until > fireAt) return false
            return fireAt > now
        }

        val candidates = mutableListOf<Candidate>()

        // tomorrow-brief: 20:00 on day d when day d+1 has at least two events, at most two in any 7 days.
        inputs.eventCounts?.let { counts ->
            val briefDays = history.deliveries.filter { it.kind == SuggestionKind.TOMORROW_BRIEF }.map { dayIndex(it.fireAt) }.toMutableList()
            for (d in 0 until HORIZON_DAYS) {
                val fireAt = time(d, 20 * 60)
                if (!allowed(SuggestionKind.TOMORROW_BRIEF, fireAt)) continue
                val count = counts[day(d + 1)] ?: 0
                if (count < 2) continue
                val fits = (d - 6..d).all { start -> briefDays.count { it >= start && it < start + 7 } < 2 }
                if (!fits) continue
                briefDays.add(d)
                candidates.add(Candidate(PlannedSuggestion(SuggestionKind.TOMORROW_BRIEF, fireAt, eventCount = count), null))
            }
        }

        // make-routine: tomorrow, one hour after the usual time, clamped into the window.
        val recentCutoff = now - 14 * DAY_MS
        for (taskId in inputs.routineCandidates.sorted()) {
            val uses = inputs.taskUses[taskId].orEmpty().filter { it in recentCutoff..now }
            if (uses.size < 3) continue
            if (history.deliveries.any { it.kind == SuggestionKind.MAKE_ROUTINE && it.key == taskId }) continue
            val usual = requireNotNull(usualMinutes(uses, zone))
            val fireMinutes = minOf(maxOf(usual + 60, WINDOW_START), WINDOW_END)
            val fireAt = time(1, fireMinutes)
            if (!allowed(SuggestionKind.MAKE_ROUTINE, fireAt)) continue
            candidates.add(Candidate(
                PlannedSuggestion(SuggestionKind.MAKE_ROUTINE, fireAt, taskId = taskId, usualHour = usual / 60, usualMinute = usual % 60),
                horizonEnd))
        }

        // follow-up: at its own time, moved into the window on the same day. Once per topic and day, at most two in any
        // 7 days, and never moved to another day: what it says is about that day.
        val followUpDays = history.deliveries.filter { it.kind == SuggestionKind.FOLLOW_UP }.map { dayIndex(it.fireAt) }.toMutableList()
        for (item in inputs.followUps.sortedWith(compareBy({ it.fireAt }, { it.topic }))) {
            val d = dayIndex(item.fireAt)
            if (d !in 0 until HORIZON_DAYS || item.topic in history.declinedTopics) continue
            val fireAt = time(d, minutes(item.fireAt).coerceIn(WINDOW_START, WINDOW_END))
            if (!allowed(SuggestionKind.FOLLOW_UP, fireAt) || d in followUpDays) continue
            val fits = (d - 6..d).all { start -> followUpDays.count { it >= start && it < start + 7 } < 2 }
            if (!fits) continue
            followUpDays.add(d)
            candidates.add(Candidate(
                PlannedSuggestion(SuggestionKind.FOLLOW_UP, fireAt, taskId = item.topic, text = item.text), null))
        }

        // One per day, by priority; a displaced routine moves to the next free day.
        val priority = mapOf(
            SuggestionKind.FOLLOW_UP to 0, SuggestionKind.TOMORROW_BRIEF to 1, SuggestionKind.MAKE_ROUTINE to 2)
        val todayStart = today.atStartOfDay(zone).toInstant().toEpochMilli()
        val occupied = history.deliveries
            .filter { it.fireAt >= todayStart && it.fireAt <= now }
            .map { dayIndex(it.fireAt) }.toMutableSet()
        val pending = candidates.toMutableList()
        val planned = mutableListOf<PlannedSuggestion>()
        for (d in 0 until HORIZON_DAYS) {
            val todays = pending.filter { dayIndex(it.suggestion.fireAt) == d }
                .sortedBy { priority[it.suggestion.kind] ?: 9 }
            if (todays.isEmpty()) continue
            pending.removeAll { dayIndex(it.suggestion.fireAt) == d }
            val losers = todays.toMutableList()
            if (d !in occupied) {
                planned.add(losers.removeAt(0).suggestion)
                occupied.add(d)
            }
            for (loser in losers) {
                val limit = loser.movableUntil ?: continue
                val moved = Instant.ofEpochMilli(loser.suggestion.fireAt).atZone(zone).plusDays(1).toInstant().toEpochMilli()
                if (moved > limit || dayIndex(moved) >= HORIZON_DAYS) continue
                pending.add(Candidate(loser.suggestion.copy(fireAt = moved), loser.movableUntil))
            }
        }
        return planned.sortedBy { it.fireAt }
    }
}
