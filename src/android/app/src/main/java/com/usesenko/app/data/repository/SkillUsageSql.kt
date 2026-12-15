package com.usesenko.app.data.repository

/** Preserve the increment-then-normalization transaction contract of the skill store. */
internal class SkillUsageSql(
    private val execute: (String, Array<Any>) -> Unit,
    private val begin: () -> Unit,
    private val successful: () -> Unit,
    private val end: () -> Unit,
) : SkillUsage.Store {
    override fun increment(id: String) {
        execute("UPDATE skills SET use_count = use_count + 1 WHERE id=?", arrayOf(id))
    }

    override fun replaceCounts(counts: List<Pair<String, Double>>) {
        begin()
        try {
            counts.forEach { (id, count) -> execute("UPDATE skills SET use_count=? WHERE id=?", arrayOf(count, id)) }
            successful()
        } finally {
            end()
        }
    }
}
