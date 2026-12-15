package com.usesenko.app.ui.chat.core

/**
 * One cached value per chat session, where a draft session id
 * (`__new__…`) can be promoted to its persisted id without disturbing the
 * value: the value moves to the persisted id and the draft id keeps
 * resolving to it through an alias. Not thread-safe; the owner serialises.
 */
internal class SessionKeyTable<V : Any>(private val create: () -> V) {

    private val values = HashMap<String, V>()
    private val aliases = HashMap<String, String>()

    val size: Int get() = values.size

    /** The id [sessionId] stands for: its alias target, or itself. */
    fun canonical(sessionId: String): String = aliases[sessionId] ?: sessionId

    /** True when a value exists for [sessionId]'s canonical id. */
    fun contains(sessionId: String): Boolean = canonical(sessionId) in values

    /** The value for [sessionId], created on first use. */
    fun obtain(sessionId: String): V = values.getOrPut(canonical(sessionId), create)

    /**
     * Point [from] at [to], moving [from]'s value (if any) along. False when
     * the ids are equal and nothing changed.
     */
    fun promote(from: String, to: String): Boolean {
        if (from == to) return false
        values.remove(from)?.let { values[to] = it }
        aliases[from] = to
        return true
    }

    /**
     * Forget [sessionId]: every alias pointing at its canonical id goes, and
     * the value is removed and returned (null if there was none).
     */
    fun evict(sessionId: String): V? {
        val key = canonical(sessionId)
        aliases.values.removeAll { it == key }
        return values.remove(key)
    }
}

/**
 * Decision for the one-shot "Move to…" stash: may [reader] take it?
 */
internal object TransferClaim {

    /** Stashes older than this are abandoned. */
    const val TTL_MS = 300_000L

    enum class Verdict {
        /** Too old: drop it, whoever is reading. */
        EXPIRED,

        /** Fresh but addressed to another session: leave it. */
        NOT_MINE,

        /** Hand it over and clear the slot. */
        CLAIM,
    }

    /**
     * Ids are compared through [canonical] so a stash addressed to a draft
     * reaches the promoted session (and vice versa). Expiry is checked first.
     */
    fun verdict(
        nowMs: Long,
        stashedAtMs: Long,
        targetId: String,
        readerId: String,
        canonical: (String) -> String,
    ): Verdict = when {
        nowMs - stashedAtMs > TTL_MS -> Verdict.EXPIRED
        canonical(targetId) != canonical(readerId) -> Verdict.NOT_MINE
        else -> Verdict.CLAIM
    }
}
