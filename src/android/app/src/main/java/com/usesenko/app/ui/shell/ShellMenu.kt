package com.usesenko.app.ui.shell

/** The Zoom row: the percentage and the two steps around it. */
class ShellZoom(
    val percent: Int,
    val canZoomOut: Boolean,
    val canZoomIn: Boolean,
    val zoomOut: () -> Unit,
    val zoomIn: () -> Unit,
)

/** The app's own group of rows (Slides' "Review"). */
class ShellMenuSection(val title: String, val rows: List<ShellMenuRow>)

/** One of Info's lines. */
data class ShellInfoLine(val label: String, val value: String)

/**
 * The rows and actions of an app shell's menu, filled by each editor (docs/design/senko-style.md, "App shell top"). A null
 * or empty value leaves its tile or row out. iOS twin: SenkoShell/AppShell/ShellMenu.swift.
 */
class ShellMenu(
    /** Null for a document that can't be renamed now: the menu shows its name alone. */
    val rename: ((String) -> Unit)? = null,
    /** Counts the names the app couldn't give: at each one the open menu's field shows the document's own again. */
    val renamesRefused: Int = 0,
    val share: (() -> Unit)? = null,
    val export: List<ShellMenuRow> = emptyList(),
    /** Why Share or some of Export's rows are off: over Export's rows, and spoken with Share. */
    val exportNote: String? = null,
    val print: (() -> Unit)? = null,
    val copy: (() -> Unit)? = null,
    val zoom: ShellZoom? = null,
    val view: List<ShellMenuRow> = emptyList(),
    val find: (() -> Unit)? = null,
    val appSection: ShellMenuSection? = null,
    /** Info's lines; read each time the row opens, as they take the file's date and size from disk. */
    val info: (suspend () -> List<ShellInfoLine>)? = null,
    /** The app's own rows in the last section (the studio apps' History). */
    val projectRows: List<ShellMenuRow> = emptyList(),
    val preferences: (() -> Unit)? = null,
    val about: (() -> Unit)? = null,
    val delete: (() -> Unit)? = null,
    val canDelete: Boolean = true,
    /** The tiles that are off for now: they keep their place, dimmed. */
    val tilesOff: Set<Tile> = emptySet(),
) {
    enum class Tile { Share, Export, Print, Copy }
    enum class SectionKind { Name, Actions, View, App, Document }

    /** The action tiles present, in the menu's order. */
    val tiles: List<Tile>
        get() = buildList {
            if (share != null) add(Tile.Share)
            if (export.isNotEmpty()) add(Tile.Export)
            if (print != null) add(Tile.Print)
            if (copy != null) add(Tile.Copy)
        }

    /** The sections present, in the menu's order. */
    val sections: List<SectionKind>
        get() = buildList {
            add(SectionKind.Name)
            if (tiles.isNotEmpty()) add(SectionKind.Actions)
            if (zoom != null || view.isNotEmpty() || find != null) add(SectionKind.View)
            if (appSection != null) add(SectionKind.App)
            if (info != null || projectRows.isNotEmpty() || preferences != null || about != null || delete != null) add(SectionKind.Document)
        }

    companion object {
        /** The name to rename to: [typed] trimmed, or null when that is empty or the [current] name. */
        fun acceptedName(typed: String, current: String): String? = typed.trim().takeIf { it.isNotEmpty() && it != current }
    }
}
