package com.usesenko.app.office.core

/**
 * How much of a ribbon tab's row fits beside its More (⋯) menu (plan ruling 7; SPEC "Wide
 * layout, ribbon, shortcuts and pointer" 5). Pinned by ribbon/cases.json. iOS mirror:
 * Office/Core/OfficeRibbonFit.swift.
 */
object OfficeRibbonFit {
    /** Between two items of a group. */
    const val ITEM_SPACING = 4.0

    /** Between two groups (their divider included), and before More. */
    const val GROUP_GAP = 17.0
    const val MORE_WIDTH = 44.0

    /** The row's padding at each side: its items fit in the width less twice this. */
    const val ROW_PADDING = 16.0

    /**
     * The first [groups] whole groups show; when [groups] is 0, the first [items] items of
     * group 0 show. Everything else is in More, which shows when [more].
     */
    data class Fit(val groups: Int, val items: Int, val more: Boolean)

    /** [groups] holds each group's item widths, in order, points or dp. */
    fun fit(groups: List<List<Double>>, available: Double): Fit {
        // rows[k]: the first k groups with the gaps between them.
        val rows = DoubleArray(groups.size + 1)
        groups.forEachIndexed { index, group -> rows[index + 1] = rows[index] + (if (index > 0) GROUP_GAP else 0.0) + width(group) }
        if (rows[groups.size] <= available) return Fit(groups.size, 0, false)
        val k = (groups.size downTo 1).firstOrNull { rows[it] + GROUP_GAP + MORE_WIDTH <= available }
        if (k != null) return Fit(k, 0, true)
        val first = groups.firstOrNull().orEmpty()
        val items = (first.size downTo 1).firstOrNull { m -> width(first.take(m)) + GROUP_GAP + MORE_WIDTH <= available } ?: 0
        return Fit(0, items, true)
    }

    /** Σ items + spacing × (n − 1). */
    private fun width(items: List<Double>): Double = items.sum() + ITEM_SPACING * maxOf(0, items.size - 1)
}
