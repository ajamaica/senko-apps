package com.usesenko.app.images

import androidx.annotation.StringRes
import com.usesenko.app.R

/** Registry grows only when a corresponding validated engine operation exists. */
object ImagesTools {
    enum class Inspector { NONE, LAYERS, PAINT, SELECTION, TEXT, ADJUST, EFFECTS, CHANNELS, COMMANDS, PATHS, MOVE, CROP }
    /** `label` is the English source that tools.json mirrors (tests compare it); the UI shows `labelRes`. */
    /**
     * [wideOnly]: shown on wide layouts only (the phone strip leaves it out), as tools.json says. [phoneOnly]: a tool only on the
     * phone strip (Layers: the wide layout's Layers panel is always open under Properties | History).
     */
    data class Tool(val id: String, val label: String, @StringRes val labelRes: Int, val json: String? = null, val inspector: Inspector = Inspector.NONE,
                    val wideOnly: Boolean = false, val phoneOnly: Boolean = false)
    val all = listOf(
        // Erase is the brush erasing.
        Tool("move", "Move", R.string.images_tool_move, inspector = Inspector.MOVE),
        Tool("selection", "Select", R.string.images_tool_select, inspector = Inspector.SELECTION),
        Tool("crop", "Crop", R.string.images_tool_crop, inspector = Inspector.CROP),
        Tool("paint", "Brush", R.string.images_tool_brush, inspector = Inspector.PAINT),
        Tool("erase", "Erase", R.string.images_tool_erase, inspector = Inspector.PAINT, wideOnly = true),
        Tool("text", "Text", R.string.images_tool_text, inspector = Inspector.TEXT),
        Tool("paths", "Paths", R.string.images_tool_paths, inspector = Inspector.PATHS),
        Tool("adjustments", "Adjust", R.string.images_tool_adjust, inspector = Inspector.ADJUST),
        Tool("effects", "Effects", R.string.images_tool_effects, inspector = Inspector.EFFECTS),
        Tool("layers", "Layers", R.string.images_tool_layers, inspector = Inspector.LAYERS, phoneOnly = true),
        Tool("channels", "Channels", R.string.images_tool_channels, inspector = Inspector.CHANNELS),
        Tool("commands", "More", R.string.images_tool_more, inspector = Inspector.COMMANDS),
    )
    /** The tools a layout shows: the phone strip leaves out the wide-only ones, the wide rail the phone-only ones. iOS twin: ImagesTool.visible. */
    fun visible(compact: Boolean): List<Tool> = if (compact) all.filterNot { it.wideOnly } else all.filterNot { it.phoneOnly }

    /**
     * Whether [tool]'s tile shows as chosen. Brush and Erase share the Paint panel: on a wide layout only the one matching
     * [erasing] is; the phone strip has no Erase tile, so Brush stays chosen in its own erase mode. iOS twin: the rail's
     * selectedTool (Erase is its own tool there).
     */
    fun selected(tool: Tool, inspector: Inspector, erasing: Boolean, compact: Boolean): Boolean {
        if (inspector != tool.inspector) return false
        if (compact || tool.inspector != Inspector.PAINT) return true
        return (tool.id == "erase") == erasing
    }

    /** What a tile press leads to: the panel to show and whether the brush erases. */
    data class Pick(val inspector: Inspector, val erasing: Boolean)

    /**
     * A tile press: a chosen tile closes its panel; Erase opens Paint erasing (switching mode when Brush is open, rather than
     * closing it), and Brush on a wide layout paints again. Other tools keep the brush's mode. iOS twin: openTool.
     */
    fun press(tool: Tool, inspector: Inspector, erasing: Boolean, compact: Boolean): Pick = when {
        selected(tool, inspector, erasing, compact) -> Pick(Inspector.NONE, erasing)
        tool.id == "erase" -> Pick(Inspector.PAINT, true)
        tool.id == "paint" && !compact -> Pick(Inspector.PAINT, false)
        else -> Pick(tool.inspector, erasing)
    }
    fun resize(width: String, height: String): String {
        val w = width.toIntOrNull(); val h = height.toIntOrNull()
        require(w != null && h != null && w in 1..16384 && h in 1..16384) { "Width and height must be 1–16384 pixels." }
        return """{"op":"resize","width":$w,"height":$h}"""
    }
}

/** Pixel coordinates in the Activity window, not inferred folding from width. */
object ImagesLayout {
    data class Rect(val left: Int, val top: Int, val right: Int, val bottom: Int) {
        val width get() = (right - left).coerceAtLeast(0)
        val height get() = (bottom - top).coerceAtLeast(0)
    }
    fun safePane(window: Rect, hinges: List<Rect>): Rect = hinges.fold(window) { pane, hinge ->
        if (hinge.right < pane.left || hinge.left > pane.right || hinge.bottom < pane.top || hinge.top > pane.bottom) pane
        else {
            val choices = if (hinge.height >= hinge.width) listOf(
                Rect(pane.left, pane.top, hinge.left.coerceIn(pane.left, pane.right), pane.bottom),
                Rect(hinge.right.coerceIn(pane.left, pane.right), pane.top, pane.right, pane.bottom))
            else listOf(Rect(pane.left, pane.top, pane.right, hinge.top.coerceIn(pane.top, pane.bottom)),
                Rect(pane.left, hinge.bottom.coerceIn(pane.top, pane.bottom), pane.right, pane.bottom))
            choices.maxBy { it.width.toLong() * it.height }
        }
    }

    /**
     * The pane the editor takes. Across a vertical hinge it is the reading-start pane (left in LTR, right when [rtl]), open
     * or not, so the canvas never moves when Ask Senko's panel takes the pane beyond the hinge (EditorChatPanelPlacement
     * .BeyondHinge; Slides' hingePanes). Otherwise [safePane].
     */
    fun editorPane(window: Rect, hinges: List<Rect>, rtl: Boolean): Rect {
        val hinge = verticalHinge(window, hinges) ?: return safePane(window, hinges)
        val start = if (rtl) Rect(hinge.right.coerceIn(window.left, window.right), window.top, window.right, window.bottom)
            else Rect(window.left, window.top, hinge.left.coerceIn(window.left, window.right), window.bottom)
        // Any other (horizontal) hinge still cuts the pane.
        return safePane(start, hinges - hinge)
    }

    /** The first vertical hinge that crosses [window], or null. */
    fun verticalHinge(window: Rect, hinges: List<Rect>): Rect? = hinges.firstOrNull { hinge ->
        hinge.height >= hinge.width && hinge.right >= window.left && hinge.left <= window.right && hinge.bottom >= window.top && hinge.top <= window.bottom
    }
}
