import SwiftUI

/// The Document menu's rows and actions, filled by each editor (docs/design/senko-style.md, "Office app shell").

/// The Zoom row: the percentage and the two steps around it.
struct OfficeZoom {
    var percent: Int
    var canZoomOut: Bool
    var canZoomIn: Bool
    var zoomOut: () -> Void
    var zoomIn: () -> Void
}

/// The app's own group of rows (Slides' "Review").
struct OfficeMenuSection {
    let title: LocalizedStringKey
    var rows: [OfficeMenuRow]
}

/// What one editor offers in the Document menu. A nil or empty value leaves its tile or row out.
struct OfficeDocumentMenu {
    var rename: (String) -> Void
    var share: (() -> Void)?
    var export: [OfficeMenuRow] = []
    var print: (() -> Void)?
    var copy: (() -> Void)?
    var zoom: OfficeZoom?
    var view: [OfficeMenuRow] = []
    var find: (() -> Void)?
    var appSection: OfficeMenuSection?
    /// Info's lines; read only while the row is open, as they take the file's date and size from disk.
    var info: (() -> [(label: LocalizedStringKey, value: String)])?
    var preferences: (() -> Void)?
    var about: (() -> Void)?
    var delete: () -> Void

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
        sections.append(.document)
        return sections
    }

    /// The name to rename to: `typed` trimmed, or nil when that is empty or the current name.
    static func acceptedName(_ typed: String, current: String) -> String? {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name == current ? nil : name
    }
}
