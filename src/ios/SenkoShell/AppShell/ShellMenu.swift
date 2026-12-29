import SwiftUI

/// The rows and actions of an app shell's menu, filled by each editor (docs/design/senko-style.md, "App shell top").

/// The Zoom row: the percentage and the two steps around it.
struct ShellZoom {
    var percent: Int
    var canZoomOut: Bool
    var canZoomIn: Bool
    var zoomOut: () -> Void
    var zoomIn: () -> Void
}

/// The app's own group of rows (Slides' "Review").
struct ShellMenuSection {
    let title: LocalizedStringKey
    var rows: [ShellMenuRow]
}

/// What one editor offers in its shell's menu. A nil or empty value leaves its tile or row out.
struct ShellMenu {
    var rename: (String) -> Void
    /// Counts the names the app couldn't give: at each one the open menu's field shows the document's own again.
    var renamesRefused = 0
    var share: (() -> Void)?
    var export: [ShellMenuRow] = []
    /// Why Share or some of Export's rows are off: over Export's rows, and Share's hint.
    var exportNote: LocalizedStringKey?
    var print: (() -> Void)?
    var copy: (() -> Void)?
    var zoom: ShellZoom?
    var view: [ShellMenuRow] = []
    var find: (() -> Void)?
    var appSection: ShellMenuSection?
    /// Info's lines; read only while the row is open, as they take the file's date and size from disk.
    var info: (() -> [(label: LocalizedStringKey, value: String)])?
    /// The app's own rows in the last section (the studio apps' History).
    var projectRows: [ShellMenuRow] = []
    var preferences: (() -> Void)?
    var about: (() -> Void)?
    var delete: (() -> Void)?
    var canDelete = true
    /// The tiles that are off for now: they keep their place, dimmed.
    var tilesOff: Set<Tile> = []

    enum Tile: Equatable { case share, export, print, copy }
    enum SectionKind: Equatable { case name, actions, view, app, document }

    /// The action tiles present, in the menu's order.
    var tiles: [Tile] {
        var tiles: [Tile] = []
        if share != nil { tiles.append(.share) }
        if !export.isEmpty { tiles.append(.export) }
        if print != nil { tiles.append(.print) }
        if copy != nil { tiles.append(.copy) }
        return tiles
    }

    /// The sections present, in the menu's order.
    var sections: [SectionKind] {
        var sections: [SectionKind] = [.name]
        if !tiles.isEmpty { sections.append(.actions) }
        if zoom != nil || !view.isEmpty || find != nil { sections.append(.view) }
        if appSection != nil { sections.append(.app) }
        if info != nil || !projectRows.isEmpty || preferences != nil || about != nil || delete != nil { sections.append(.document) }
        return sections
    }

    /// The name to rename to: `typed` trimmed, or nil when that is empty or the current name.
    static func acceptedName(_ typed: String, current: String) -> String? {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name == current ? nil : name
    }
}
