package com.usesenko.app.decks.office

import org.json.JSONArray
import org.json.JSONObject

/**
 * The canvas's object menu (spec 5.2; ruling 8): Cut, Copy, Paste, Duplicate, Delete, Arrange, Edit Text, Alt Text, Ask Senko, ids
 * `slides.menu.<action>`; and whether a press keeps a multi-selection. Pure; pinned by src/shared/decks/ui/canvas-cases.json.
 * The engine decides what any other press selects: the menu opens after `DeckModel.selectAt` (ruling 25).
 * iOS twin: SlideContextMenu.swift.
 */
object SlideContextMenu {
    /**
     * [command]: the catalog command it runs; null for Arrange (a submenu), Edit Text (the native text editor) and Ask Senko
     * (the card, with the selection on its chip).
     */
    enum class Action(val value: String, val command: String?) {
        CUT("cut", "edit.cut"), COPY("copy", "edit.copy"), PASTE("paste", "edit.paste"), DUPLICATE("duplicate", "edit.duplicate"),
        DELETE("delete", "edit.delete"), ARRANGE("arrange", null),
        FRONT("front", "arrange.bringToFront"), FORWARD("forward", "arrange.bringForward"), BACKWARD("backward", "arrange.sendBackward"),
        BACK("back", "arrange.sendToBack"), GROUP("group", "arrange.group"), UNGROUP("ungroup", "arrange.ungroup"),
        EDIT_TEXT("edittext", null), ALT_TEXT("alttext", "shape.altText"), ASK_SENKO("asksenko", null);

        val tag: String get() = "slides.menu.$value"
    }

    data class Item(val action: Action, val children: List<Action> = emptyList())

    /** The Arrange submenu's items (the ribbon's Arrange keeps rotate, flip, align and distribute). */
    val ARRANGE = listOf(Action.FRONT, Action.FORWARD, Action.BACKWARD, Action.BACK, Action.GROUP, Action.UNGROUP)

    /**
     * The menu for a selection kind. [onObject]: the press was on an object; empty slide area offers Paste only. Ask Senko
     * ends every menu (Ask plan ruling 15).
     */
    fun items(kind: SlideSelectionFormat.Kind, onObject: Boolean): List<Item> {
        if (!onObject || kind == SlideSelectionFormat.Kind.NONE) return listOf(Item(Action.PASTE), Item(Action.ASK_SENKO))
        return buildList {
            listOf(Action.CUT, Action.COPY, Action.PASTE, Action.DUPLICATE, Action.DELETE).forEach { add(Item(it)) }
            add(Item(Action.ARRANGE, ARRANGE))
            if (kind == SlideSelectionFormat.Kind.TEXT || kind == SlideSelectionFormat.Kind.SHAPE) add(Item(Action.EDIT_TEXT))
            if (kind != SlideSelectionFormat.Kind.MIXED) add(Item(Action.ALT_TEXT))
            add(Item(Action.ASK_SENKO))
        }
    }

    /**
     * Whether a press at ([x], [y]) in slide points keeps the selection as it is instead of tapping: two or more objects are
     * selected and the press is inside one of their frames (`box` turned by `rotation`, degrees clockwise about its centre;
     * edges belong to the box), so Group still works from the menu. [selection] is the selected shapes' snapshot summaries.
     */
    fun keepsSelection(x: Double, y: Double, selection: JSONArray): Boolean {
        if (selection.length() < 2) return false
        return (0 until selection.length()).any { i ->
            val obj = selection.optJSONObject(i) ?: return@any false
            inFrame(obj, x, y)
        }
    }

    private fun inFrame(obj: JSONObject, px: Double, py: Double): Boolean {
        val box = obj.optJSONArray("box") ?: return false
        if (box.length() != 4) return false
        val bx = box.optDouble(0)
        val by = box.optDouble(1)
        val w = box.optDouble(2)
        val h = box.optDouble(3)
        val cx = bx + w / 2
        val cy = by + h / 2
        val angle = -obj.optDouble("rotation", 0.0) * Math.PI / 180
        val dx = px - cx
        val dy = py - cy
        val lx = cx + dx * Math.cos(angle) - dy * Math.sin(angle)
        val ly = cy + dx * Math.sin(angle) + dy * Math.cos(angle)
        return lx >= bx && lx <= bx + w && ly >= by && ly <= by + h
    }

    /** The selection's object ids. */
    fun selected(state: JSONObject): List<Long> {
        val ids = state.optJSONObject("document")?.optJSONObject("selection")?.optJSONArray("shapes") ?: return emptyList()
        return List(ids.length()) { ids.optLong(it) }
    }
}
