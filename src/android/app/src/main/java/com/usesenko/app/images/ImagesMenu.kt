package com.usesenko.app.images

/**
 * The canvas's long-press (and secondary-click) menu: the active layer's edits, as the Layers panel and Photoshop's canvas
 * menu offer them. Tags `images.menu.<key>`; Arrange is a submenu (`images.menu.arrange`). iOS twin: ImagesMenuAction.
 */
enum class ImagesMenuAction(val key: String, val command: String) {
    CUT("cut", "edit.cut"),
    COPY("copy", "edit.copy"),
    PASTE("paste", "edit.paste"),
    DUPLICATE("duplicate", "layer.duplicate"),
    DELETE("delete", "layer.delete"),
    BRING_TO_FRONT("bringToFront", "layer.arrange.bringToFront"),
    BRING_FORWARD("bringForward", "layer.arrange.bringForward"),
    SEND_BACKWARD("sendBackward", "layer.arrange.sendBackward"),
    SEND_TO_BACK("sendToBack", "layer.arrange.sendToBack"),
    EDIT_CONTENTS("editContents", "layer.smartObjects.editContents"),
    /** Ask Senko with the selection on the card's chip: the menu's last item, in its own section (no engine command). */
    ASK_SENKO("askSenko", "senko.ask");

    val tag get() = "images.menu.$key"

    companion object {
        /** Arrange ▸'s four, in its submenu. */
        val arrange = listOf(BRING_TO_FRONT, BRING_FORWARD, SEND_BACKWARD, SEND_TO_BACK)
    }
}

/**
 * One canvas's menu presses: the latest press. A new press, or its menu going away, makes every earlier one stale, and so
 * does time: a press still waiting [timeoutMillis] after it landed (the worker busy with a long agent batch or filter) is
 * dropped, so its commit, pick and menu never land late on an image that may have changed (Slides' 10 s cap). Pressed on
 * the main thread; [Press.live] is also read on the model's worker. iOS twin: ImagesCanvasMenu.Presses.
 */
class ImagesMenuPresses(private val clock: () -> Long = { System.nanoTime() / 1_000_000 }, private val timeoutMillis: Long = 10_000) {
    @Volatile var generation = 0
        private set
    /** A new press: earlier ones are stale. */
    fun press(): Press { invalidate(); return Press(generation, clock()) }
    /** The menu went away (or a newer press came). */
    fun invalidate() { generation++ }

    inner class Press(private val token: Int, private val at: Long) {
        /** Still the latest press, and younger than the timeout. */
        val live: Boolean get() = token == generation && clock() - at < timeoutMillis
    }
}

/** What the canvas menu offers and when (pure; iOS twin: ImagesEditorModel.menuItems / menuEnabled). */
object ImagesMenu {
    const val ARRANGE_TAG = "images.menu.arrange"
    /** Tools whose press draws or edits under the finger (Brush, Select, Paths, Text, Crop) keep the long press for that. */
    private val drawing = setOf(ImagesTools.Inspector.PAINT, ImagesTools.Inspector.SELECTION, ImagesTools.Inspector.PATHS,
        ImagesTools.Inspector.TEXT, ImagesTools.Inspector.CROP)

    /** Whether a long press (or secondary click) on the canvas opens the menu: not with the eyedropper armed. */
    fun allowed(inspector: ImagesTools.Inspector, sampling: Boolean) = !sampling && inspector !in drawing

    private fun smart(state: ImagesState) = state.activeLayer()?.optString("kind") == "Smart Object"

    /** What the menu lists now (Arrange's four go in its submenu): Edit Contents only on a Smart Object; Ask Senko last. */
    fun items(state: ImagesState): List<ImagesMenuAction> = ImagesMenuAction.entries.filter { it != ImagesMenuAction.EDIT_CONTENTS || smart(state) }

    /**
     * Whether [action] can run: the engine's registry says so (selection, clipboard, layer order; it gates only Cut by
     * pixels) and nothing else runs. The last layer can't go (the engine would leave an empty document).
     */
    fun enabled(state: ImagesState, action: ImagesMenuAction): Boolean {
        if (state.busy || state.identity == null) return false
        if (action == ImagesMenuAction.ASK_SENKO) return true
        if (action == ImagesMenuAction.EDIT_CONTENTS) return smart(state)
        if (action == ImagesMenuAction.DELETE && layerCount(state) <= 1) return false
        return state.commands.firstOrNull { it.optString("id") == action.command }?.optBoolean("enabled") == true
    }

    private fun layerCount(state: ImagesState): Int {
        fun count(array: org.json.JSONArray?): Int = if (array == null) 0
            else (0 until array.length()).sumOf { 1 + count(array.optJSONObject(it)?.optJSONArray("children")) }
        return count(state.document?.optJSONArray("layers"))
    }
}
