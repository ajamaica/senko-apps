import CoreGraphics

/// The window form a studio app lays out for: a phone-width compact window, a folded or tabletop Duo, a wide
/// window, or a landscape phone. A tabletop has its upright half end at `upper` and its flat half start at
/// `flatTop`, both measured from the shell's top edge.
enum StudioForm: Equatable {
    case compact, wide, landscape
    case tabletop(upper: CGFloat, flatTop: CGFloat)
}

/// The studio shell's sizes, in points (docs/design/senko-style.md, "Studio app shell").
enum StudioShellMetrics {
    /// The stage's own row of controls, 48 pt. Under the stage in Photos and Videos, above it in Code. The title is
    /// not here; it is in the project bar.
    static let stageBar: CGFloat = 48
    /// The row for what is selected, 48 pt, directly above the tool strip and below the workspace.
    static let contextBar: CGFloat = 48
    /// Code's 30 pt form of the context bar, under the editor.
    static let statusLine: CGFloat = 30
    /// The tool strip along the bottom in compact and tabletop: its height.
    static let strip: CGFloat = 64
    /// The width the strip's tiles start from when they do not all fit and it scrolls, at the default text size.
    static let stripTile: CGFloat = 64
    /// The least width of a tile that shares the strip, at the default text size: while every tile gets this much, they
    /// all fit (Videos' six on every phone). It is under `stripTile`, so a strip scrolls only when it must.
    static let stripTileMin: CGFloat = 56
    /// The tool column beside the workspace in wide: its width.
    static let column: CGFloat = 60
    /// One tool's tile in the column.
    static let columnTile: CGFloat = 52
    /// The tool rail beside the workspace in landscape: its width.
    static let landscapeRail: CGFloat = 80
    /// The inspector beside the workspace in wide: its width.
    static let inspector: CGFloat = 320
    /// The least height a panel keeps while the software keyboard is up, so typing has room.
    static let typingPanelMin: CGFloat = 120
}

/// Where the studio's tools sit in a form.
enum StudioToolsPlacement: Equatable { case strip, column, rail }

/// Where a studio's tool panel sits in a form.
enum StudioPanelPlacement: Equatable { case inPlace, inspector, sheet }

/// The room a panel in place has: `fromStage` gives the stage's room, where `limit` is the most height, in points,
/// the panel may take from the stage; `replacesWorkspace` is a panel that replaces the workspace altogether.
enum StudioPanelRoom: Equatable {
    case fromStage(limit: CGFloat)
    case replacesWorkspace
}

/// The studio shell's layout and visibility rules, shared by the Photos, Videos and Code editors. Pure, so each rule
/// is tested without a window.
enum StudioShellRules {
    /// The shell's top: the wide top in wide and landscape; the folded top in compact and tabletop when the screen
    /// has a side rail, and the phone top otherwise.
    static func top(form: StudioForm, hasSideRail: Bool) -> ShellTopForm {
        switch form {
        case .wide, .landscape: .wide
        case .compact, .tabletop: hasSideRail ? .folded : .phone
        }
    }

    /// The tools sit in a strip along the bottom in compact and tabletop, a column in wide, and a rail in landscape.
    static func tools(form: StudioForm) -> StudioToolsPlacement {
        switch form {
        case .compact, .tabletop: .strip
        case .wide: .column
        case .landscape: .rail
        }
    }

    /// The panel sits in place above the strip in compact and tabletop, in the inspector in wide, and as a sheet in
    /// landscape.
    static func panel(form: StudioForm) -> StudioPanelPlacement {
        switch form {
        case .compact, .tabletop: .inPlace
        case .wide: .inspector
        case .landscape: .sheet
        }
    }

    /// The strip shows only where the tools are a strip, and not while the software keyboard is up.
    static func showsStrip(form: StudioForm, keyboardUp: Bool) -> Bool {
        tools(form: form) == .strip && !keyboardUp
    }

    /// The workspace is hidden only where the panel is in place and the panel replaces it.
    static func showsWorkspace(form: StudioForm, panel: StudioPanelRoom?) -> Bool {
        !(panel == .replacesWorkspace && self.panel(form: form) == .inPlace)
    }

    /// The context bar shows only where the tools are a strip, only when the app has a context bar, and not while a
    /// panel replaces the workspace.
    static func showsContextBar(form: StudioForm, hasContext: Bool, panel: StudioPanelRoom?) -> Bool {
        tools(form: form) == .strip && hasContext && panel != .replacesWorkspace
    }

    /// The height of a panel in place: its content's height, capped by the room the stage leaves and by `limit`. With
    /// the software keyboard up it is never less than `StudioShellMetrics.typingPanelMin`.
    static func panelHeight(content: CGFloat, room: CGFloat, limit: CGFloat?, keyboardUp: Bool) -> CGFloat {
        let height = max(0, min(content, room, limit ?? .infinity))
        return keyboardUp ? max(height, StudioShellMetrics.typingPanelMin) : height
    }
}
