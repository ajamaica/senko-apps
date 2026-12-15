package com.usesenko.app.images

import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.roundToInt

/** Where a dragged row lands on another: above or below it (display order, top first), or inside a group. */
enum class ImagesLayerDropEdge(val position: String) { ABOVE("above"), BELOW("below"), INTO("into") }

/** The engine's `layer.moveTo` for a legal drop: [target] and `above|below|into`. */
data class ImagesLayerDrop(val target: Long, val position: String)

/**
 * An edit of the panel's own that succeeded: it ran from [ranFrom] (its draft, checked on the worker) and left [produced].
 * Only ever made from a successful run, so a failed or stale one (null) can never be mistaken for it.
 */
data class ImagesOwnEdit(val ranFrom: ImageIdentity, val produced: ImageIdentity)

/** A row's laid-out extent along the list (top and bottom, in the list's own coordinates). */
data class ImagesSpan(val top: Float, val bottom: Float) {
    val height get() = bottom - top
}

/**
 * One Layers panel row. [parent]/[index]: its group and its place among that group's children, top first; [ancestors]:
 * every enclosing group, outermost first. [blend] is shown only when it is not the kind's default and [opacity] (a whole
 * percent) only under 100%. iOS twin: ImagesLayerRowModel.
 */
data class ImagesLayerRow(
    val id: Long, val depth: Int, val parent: Long?, val ancestors: List<Long>, val index: Int,
    val isGroup: Boolean, val expanded: Boolean, val name: String, val kind: String,
    val blend: String?, val opacity: Int?, val hasMask: Boolean,
    val locked: Boolean, val isBackground: Boolean, val visible: Boolean, val selected: Boolean,
)

/** The Layers panel's rules, apart from the view: the row list (indent, summary, collapse) and which drops are legal. iOS twin: ImagesLayerTree. */
object ImagesLayerTree {
    fun rows(document: JSONObject?, collapsed: Set<Long>): List<ImagesLayerRow> {
        val top = document?.optJSONArray("layers") ?: return emptyList()
        val bottom = if (top.length() > 0) top.getJSONObject(top.length() - 1).optLong("id") else null
        val active = document.optLong("activeLayer", -1)
        val rows = mutableListOf<ImagesLayerRow>()
        fun walk(layers: JSONArray, ancestors: List<Long>) {
            for (index in 0 until layers.length()) {
                val layer = layers.getJSONObject(index)
                val id = layer.getLong("id")
                val kind = layer.optString("kind")
                val group = kind == "Group"
                val open = group && id !in collapsed
                val background = ancestors.isEmpty() && id == bottom && isBackground(layer)
                val locks = layer.optJSONObject("locks")
                val blend = layer.optString("blend")
                val opacity = layer.optDouble("opacity", 1.0)
                rows += ImagesLayerRow(id, ancestors.size, ancestors.lastOrNull(), ancestors, index, group, open,
                    layer.optString("name"), kind,
                    blend.takeIf { it.isNotEmpty() && it != (if (group) "Pass Through" else "Normal") },
                    if (opacity < 0.995) (opacity * 100).roundToInt() else null,
                    layer.optBoolean("hasMask"),
                    background || locks?.optBoolean("all") == true || locks?.optBoolean("position") == true,
                    background, layer.optBoolean("visible", true), layer.optBoolean("selected") || id == active)
                if (open) layer.optJSONArray("children")?.let { walk(it, ancestors + id) }
            }
        }
        walk(top, emptyList())
        return rows
    }

    /** Photoshop's locked Background (upstream's `is_background`): only ever the bottom top-level layer. */
    fun isBackground(layer: JSONObject): Boolean {
        val locks = layer.optJSONObject("locks") ?: return false
        return layer.optString("name") == "Background" && layer.optString("kind") == "Pixel" &&
            locks.optBoolean("transparency") && locks.optBoolean("position")
    }

    /** "Pixel · Multiply · 60%": the kind, then the blend unless it is the default, then the opacity under 100%. */
    fun summary(row: ImagesLayerRow, kind: (String) -> String, blend: (String) -> String, percent: (Int) -> String,
                join: (String, String) -> String): String {
        val parts = listOfNotNull(kind(row.kind), row.blend?.let(blend), row.opacity?.let(percent))
        return parts.drop(1).fold(parts[0], join)
    }

    /**
     * The engine's `layer.moveTo` for [moving] dropped on `rows[row]` at [edge], or null when it is refused: onto itself
     * or into (beside) its own descendant, the Background moving, anything going under the Background, into a layer that
     * is not a group, or a drop that leaves it where it is. Other locks are the engine's to judge (an engine refusal
     * snaps the row back). [ImagesLayerDropEdge.BELOW] a group means below its whole subtree.
     */
    fun drop(moving: Long, row: Int, edge: ImagesLayerDropEdge, rows: List<ImagesLayerRow>): ImagesLayerDrop? {
        val target = rows.getOrNull(row) ?: return null
        val source = rows.firstOrNull { it.id == moving } ?: return null
        if (target.id == moving || moving in target.ancestors || source.isBackground) return null
        if (target.isBackground && edge != ImagesLayerDropEdge.ABOVE) return null
        if (edge == ImagesLayerDropEdge.INTO && !target.isGroup) return null
        if (edge == ImagesLayerDropEdge.INTO && source.parent == target.id && source.index == 0) return null
        if (edge != ImagesLayerDropEdge.INTO && source.parent == target.parent) {
            if (edge == ImagesLayerDropEdge.ABOVE && source.index == target.index - 1) return null
            if (edge == ImagesLayerDropEdge.BELOW && source.index == target.index + 1) return null
        }
        return ImagesLayerDrop(target.id, edge.position)
    }

    /**
     * A drop carried as the target layer's id (never a row index): resolved against the rows as they are now, and refused
     * when the image is no longer the one the drag (or TalkBack step) began on ([began] vs [now]) or the target is gone.
     */
    fun release(moving: Long, target: Long, edge: ImagesLayerDropEdge, rows: List<ImagesLayerRow>, began: ImageIdentity?, now: ImageIdentity?): ImagesLayerDrop? {
        if (began == null || began != now) return null
        val row = rows.indexOfFirst { it.id == target }
        return if (row < 0) null else drop(moving, row, edge, rows)
    }

    /**
     * The identity a drag holds once the rename it committed as it started has finished. Adopted only when the rename
     * succeeded ([own] is not null) and ran from the very identity the drag [began] on, so the new revision is the drag's
     * own doing; a failed, stale or refused rename (null) adopts nothing, and whatever is current then refuses the drop.
     */
    fun adopt(began: ImageIdentity?, own: ImagesOwnEdit?): ImageIdentity? =
        if (own != null && began != null && began == own.ranFrom) own.produced else began

    /**
     * Where a drag at [y] lands: the row nearest [y] (ignoring the dragged row, whose frame follows the finger) and the
     * part of it: a group's middle third is "into", otherwise its upper or lower half. Just below an expanded group's
     * header is its top ("into"), where the indicator is drawn, not below its whole subtree. Null when nothing is laid out.
     */
    fun dropTarget(y: Float, frames: Map<Long, ImagesSpan>, rows: List<ImagesLayerRow>, moving: Long): Pair<Int, ImagesLayerDropEdge>? {
        fun distance(span: ImagesSpan) = if (y < span.top) span.top - y else if (y >= span.bottom) y - span.bottom else 0f
        val hit = rows.indices.mapNotNull { i -> if (rows[i].id == moving) null else frames[rows[i].id]?.let { i to it } }
            .minByOrNull { distance(it.second) } ?: return null
        val row = rows[hit.first]
        val fraction = ((y - hit.second.top) / maxOf(1f, hit.second.height)).coerceIn(0f, 1f)
        if (row.isGroup && fraction > 0.3f && fraction < 0.7f) return hit.first to ImagesLayerDropEdge.INTO
        if (fraction >= 0.5f) return hit.first to if (row.isGroup && row.expanded) ImagesLayerDropEdge.INTO else ImagesLayerDropEdge.BELOW
        return hit.first to ImagesLayerDropEdge.ABOVE
    }

    /** TalkBack's Move Up: above the previous sibling (stepping over a whole group); null at the top of its level or when refused. */
    fun moveUp(id: Long, rows: List<ImagesLayerRow>) = step(id, -1, ImagesLayerDropEdge.ABOVE, rows)
    /** Move Down: below the next sibling (and its subtree); null at the bottom of its level or when refused. */
    fun moveDown(id: Long, rows: List<ImagesLayerRow>) = step(id, 1, ImagesLayerDropEdge.BELOW, rows)
    private fun step(id: Long, delta: Int, edge: ImagesLayerDropEdge, rows: List<ImagesLayerRow>): Pair<Int, ImagesLayerDropEdge>? {
        val source = rows.firstOrNull { it.id == id } ?: return null
        val index = rows.indexOfFirst { it.parent == source.parent && it.index == source.index + delta }
        if (index < 0 || drop(id, index, edge, rows) == null) return null
        return index to edge
    }

    /** The inline rename's name: trimmed; null when that is empty or the name it already has. */
    fun renamed(text: String, current: String): String? = text.trim().takeIf { it.isNotEmpty() && it != current }
}
