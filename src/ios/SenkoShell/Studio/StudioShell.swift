import SwiftUI

/// What an app chooses about the studio shell's wide and landscape forms.
struct StudioWide: Equatable {
    var inspectorWidth: CGFloat = StudioShellMetrics.inspector
    /// How far from the bar's start the title may reach (a fold down the window); nil: as far as the buttons.
    var titleEnd: CGFloat? = nil
    /// Videos: the workspace runs under the stage and the inspector.
    var workspaceUnderInspector = false
    /// Landscape: the stage column's width. Nil: half of the room beside the rail.
    var landscapeStageWidth: CGFloat? = nil
}

extension EnvironmentValues {
    /// The form the studio shell draws, set by the shell for its slots.
    @Entry var studioForm: StudioForm = .compact
    /// Where the open panel's content goes; `.inspector` and `.sheet`: the app shows it there itself.
    @Entry var studioPanelPlacement: StudioPanelPlacement = .inPlace
}

/// The Studio app shell (docs/design/senko-style.md, "Studio app shell"): the frame around a Photos, Videos or Code editor.
/// The app fills the slots, says which `form` to draw, and draws no bars, rail buttons, tool tiles or menu of its own; the
/// shell has no per-app switches and never works out a form. An empty slot takes no room and draws no hairline. The slots
/// read `\.studioForm` and `\.studioPanelPlacement`.
///
/// Every form is one view structure, the zones side by side in one layout (`StudioZones`), so the stage, the workspace and
/// the inspector keep their state when the window folds, unfolds or turns. For that the inspector stays alive, unseen, in
/// the forms that don't show it: an app that would rather let it go passes nothing there. The workspace and the context bar
/// stay alive behind a panel that takes their place.
///
/// Ask Senko's panel isn't part of the shell: the app draws it over or beside, or in the stage or the inspector, and reports
/// it in `commands.askOpen`. `stripCovered` hides the strip under the app's sheet and keeps its room.
struct StudioShell<Notice: View, Stage: View, StageBar: View, Workspace: View, ContextBar: View,
                   PanelAccessory: View, PanelBody: View, ColumnFoot: View, LeadingPane: View, Inspector: View>: View {
    private let document: ShellDocument
    private let commands: ShellCommands
    private let menu: ShellMenu
    private let ids: ShellIDs
    private let form: StudioForm
    private let tools: [SenkoToolStrip.Item]
    private let columnTools: [SenkoToolStrip.Item]
    private let toolsLabel: LocalizedStringKey
    private let toolsID: String
    private let panel: StudioPanel?
    private let stageBarEdge: VerticalEdge
    private let stripCovered: Bool
    private let keyboardUp: Bool
    private let wide: StudioWide
    private let openInWindow: ShellWindow?
    /// Tests: the Duo side rail as given instead of the window's.
    private let sideRailOverride: Bool?
    private let notice: Notice
    private let stage: Stage
    private let stageBar: StageBar
    private let workspace: Workspace
    private let contextBar: ContextBar
    private let panelAccessory: PanelAccessory
    private let panelBody: PanelBody
    private let columnFoot: ColumnFoot
    private let leadingPane: LeadingPane
    private let inspector: Inspector

    @Environment(\.senkoReduceMotion) private var reduceMotion
    /// The Project menu, the side rail and the keyboard over it.
    @State private var top = ShellTopState()
    /// The panel's height with nothing of its content scrolled away; as much as it is given until that is known.
    @State private var panelContent = CGFloat.infinity

    init(document: ShellDocument, commands: ShellCommands, menu: ShellMenu, ids: ShellIDs,
         form: StudioForm,
         tools: [SenkoToolStrip.Item], columnTools: [SenkoToolStrip.Item]? = nil, toolsLabel: LocalizedStringKey, toolsID: String,
         panel: StudioPanel? = nil, stageBarEdge: VerticalEdge = .bottom,
         stripCovered: Bool = false, keyboardUp: Bool = false, wide: StudioWide = StudioWide(),
         openInWindow: ShellWindow? = nil, sideRailOverride: Bool? = nil,
         @ViewBuilder notice: () -> Notice, @ViewBuilder stage: () -> Stage, @ViewBuilder stageBar: () -> StageBar,
         @ViewBuilder workspace: () -> Workspace, @ViewBuilder contextBar: () -> ContextBar,
         @ViewBuilder panelAccessory: () -> PanelAccessory, @ViewBuilder panelBody: () -> PanelBody,
         @ViewBuilder columnFoot: () -> ColumnFoot, @ViewBuilder leadingPane: () -> LeadingPane,
         @ViewBuilder inspector: () -> Inspector) {
        self.document = document
        self.commands = commands
        self.menu = menu
        self.ids = ids
        self.form = form
        self.tools = tools
        self.columnTools = columnTools ?? tools
        self.toolsLabel = toolsLabel
        self.toolsID = toolsID
        self.panel = panel
        self.stageBarEdge = stageBarEdge
        self.stripCovered = stripCovered
        self.keyboardUp = keyboardUp
        self.wide = wide
        self.openInWindow = openInWindow
        self.sideRailOverride = sideRailOverride
        self.notice = notice()
        self.stage = stage()
        self.stageBar = stageBar()
        self.workspace = workspace()
        self.contextBar = contextBar()
        self.panelAccessory = panelAccessory()
        self.panelBody = panelBody()
        self.columnFoot = columnFoot()
        self.leadingPane = leadingPane()
        self.inspector = inspector()
    }

    // MARK: Arrangement

    private var hasSideRail: Bool { sideRailOverride ?? top.hasSideRail }
    private var topForm: ShellTopForm { StudioShellRules.top(form: form, hasSideRail: hasSideRail) }
    private var placement: StudioPanelPlacement { StudioShellRules.panel(form: form) }
    private var toolsPlacement: StudioToolsPlacement { StudioShellRules.tools(form: form) }
    /// The panel the shell draws; the app shows it elsewhere in the other forms.
    private var panelInPlace: StudioPanel? { placement == .inPlace ? panel : nil }
    /// The inspector and the leading pane belong to the form that shows the panel in the inspector.
    private var showsPanes: Bool { placement == .inspector }

    private var showsWorkspace: Bool { StudioShellRules.showsWorkspace(form: form, panel: panel?.room) }

    private var ask: ShellAskForm {
        switch topForm {
        case .phone: .button
        case .folded: .none
        case .wide: .pill
        }
    }

    // MARK: Body

    var body: some View {
        zones
            // A surface or a scrolling strip that touches the safe area is drawn into it: not under the side rail.
            .clipShape(BesideTheRail(hasSideRail: hasSideRail))
            // The panel is in place, not a sheet, so nothing has to leave before the menu or a command.
            .shellTop(form: topForm, commands: commands, ids: ids, state: top, menu: menu, document: document,
                      afterPanel: ShellAfterPanel(), sideRailOverride: sideRailOverride)
            .tint(SenkoColor.ember)
            .environment(\.studioForm, form)
            .environment(\.studioPanelPlacement, placement)
    }

    /// While something of the app's covers the strip the keyboard is that thing's: no zone moves behind it.
    private var keyboardMovesZones: Bool { keyboardUp && !stripCovered }

    /// The zones in reading order; `StudioZones` puts them in their places.
    private var zones: some View {
        StudioZones(form: form, wide: wide, room: panelInPlace?.room, panelContent: panelContent, keyboardUp: keyboardMovesZones) {
            ShellBar(form: topForm, document: document, commands: commands, ids: ids, ask: ask, action: nil,
                     openInWindow: openInWindow, state: top, menu: menu, titleEnd: wide.titleEnd)
                .studioZone(.bar)
            slot(notice, .notice)
            if toolsPlacement == .column, !columnTools.isEmpty { column.studioZone(.tools) }
            // Over the stage, so the pane's divider keeps the half of its touch target that lies there.
            if showsPanes { slot(leadingPane, .leadingPane).zIndex(1) }
            if stageBarEdge == .top { slot(stageBar, .stageBar(.top)) }
            slot(stage, .stage)
            if stageBarEdge == .bottom { slot(stageBar, .stageBar(.bottom)) }
            slot(workspace, .workspace, shown: showsWorkspace)
            if showsWorkspace { hairline(toolsPlacement == .rail ? .leading : .top).studioZone(.workspaceLine) }
            // Whether there is one is the layout's to see: an empty one is 0 tall.
            if StudioShellRules.showsContextBar(form: form, hasContext: true, panel: nil) {
                slot(contextBar, .contextBar,
                     shown: StudioShellRules.showsContextBar(form: form, hasContext: true, panel: panel?.room))
            }
            if let panelInPlace {
                toolPanel(panelInPlace).studioZone(.panel).transition(fade)
            }
            if StudioShellRules.showsStrip(form: form, keyboardUp: keyboardMovesZones), !tools.isEmpty {
                strip.studioZone(.tools).transition(fade)
            }
            if toolsPlacement == .rail, !tools.isEmpty { toolStrip(tools, .rail).studioZone(.tools) }
            slot(inspector, .inspector, shown: showsPanes)
            if showsPanes { hairline(.leading).studioZone(.inspectorLine) }
        }
    }

    /// A slot as one part of the layout, 0 by 0 when it is empty. Not shown it keeps its state: it isn't drawn, spoken,
    /// touched or reached by a keyboard shortcut.
    private func slot<Content: View>(_ content: Content, _ zone: StudioZone, shown: Bool = true) -> some View {
        VStack(spacing: SenkoSpace.s0) { content }
            .opacity(shown ? 1 : 0)
            .disabled(!shown)
            .allowsHitTesting(shown)
            .accessibilityHidden(!shown)
            .studioZone(zone)
    }

    @ViewBuilder private func hairline(_ edge: Edge) -> some View {
        let line = Rectangle().fill(SenkoColor.line)
        Group {
            if edge == .top || edge == .bottom {
                line.frame(height: SenkoBorder.regular)
            } else {
                line.frame(width: SenkoBorder.regular).ignoresSafeArea(.container, edges: .bottom)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    // MARK: Tools

    private func toolStrip(_ items: [SenkoToolStrip.Item], _ axis: SenkoToolStrip.Axis) -> some View {
        SenkoToolStrip(items: items, axis: axis, label: toolsLabel, id: toolsID)
    }

    private var strip: some View {
        toolStrip(tools, .strip)
            .opacity(stripCovered ? 0 : 1)
            .animation(SenkoMotion.animation(.standard, reduceMotion: reduceMotion), value: stripCovered)
            .allowsHitTesting(!stripCovered)
            .accessibilityHidden(stripCovered)
    }

    /// The column's own surface and hairline run past its foot, to the window's bottom edge.
    private var column: some View {
        VStack(spacing: SenkoSpace.s0) {
            toolStrip(columnTools, .column)
            columnFoot
        }
        .frame(width: StudioShellMetrics.column)
        .background(SenkoColor.surface)
        .overlay(alignment: .trailing) { hairline(.trailing) }
    }

    // MARK: Panel

    /// The panel at the height the layout gives it.
    private func toolPanel(_ panel: StudioPanel) -> some View {
        GeometryReader { proxy in
            StudioToolPanel(panel: panel, height: proxy.size.height, onFit: { panelContent = $0 }) {
                panelAccessory
            } content: {
                panelBody
            }
        }
    }

    /// In place: nothing slides, so no button moves under a finger.
    private var fade: AnyTransition {
        .opacity.animation(SenkoMotion.animation(.standard, reduceMotion: reduceMotion))
    }
}

/// The shell's own box, open to the safe area around it; with a side rail not to the sides.
private struct BesideTheRail: Shape {
    let hasSideRail: Bool

    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(dx: hasSideRail ? 0 : -rect.width, dy: -rect.height))
    }
}

// MARK: Layout

/// A part of the studio shell, for its layout.
private enum StudioZone: Hashable {
    case bar, notice, tools, leadingPane, stage, stageBar(VerticalEdge), workspace, contextBar, panel, inspector
    /// The hairlines the shell draws at the edge of the workspace and of the inspector.
    case workspaceLine, inspectorLine
}

private struct StudioZoneKey: LayoutValueKey {
    static let defaultValue: StudioZone? = nil
}

private extension View {
    func studioZone(_ zone: StudioZone) -> some View { layoutValue(key: StudioZoneKey.self, value: zone) }
}

/// Puts the zones in their places for a form. Every bar is measured (they grow with the text); the stage gets what the
/// other zones leave. In right-to-left SwiftUI mirrors the whole of it.
private struct StudioZones: Layout {
    let form: StudioForm
    let wide: StudioWide
    /// The panel in place takes its height from here; nil: there is none.
    let room: StudioPanelRoom?
    let panelContent: CGFloat
    let keyboardUp: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var zones: [StudioZone: LayoutSubview] = [:]
        for view in subviews { if let zone = view[StudioZoneKey.self] { zones[zone] = view } }
        for (zone, frame) in frames(in: bounds, zones) {
            // What is smaller than its place starts at the top; a stage is in the middle.
            let anchor: UnitPoint = zone == .stage ? .center : .top
            zones[zone]?.place(at: CGPoint(x: frame.midX, y: zone == .stage ? frame.midY : frame.minY), anchor: anchor,
                               proposal: ProposedViewSize(frame.size))
        }
    }

    private typealias Zones = [StudioZone: LayoutSubview]

    private func frames(in bounds: CGRect, _ zones: Zones) -> [StudioZone: CGRect] {
        let bar = height(zones[.bar], width: bounds.width), notice = height(zones[.notice], width: bounds.width)
        var frames: [StudioZone: CGRect] = [
            .bar: CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: bar),
            .notice: CGRect(x: bounds.minX, y: bounds.minY + bar, width: bounds.width, height: notice),
        ]
        let top = bounds.minY + bar + notice
        let rest = CGRect(x: bounds.minX, y: top, width: bounds.width, height: max(0, bounds.maxY - top))
        // Where the inspector isn't shown it waits, unseen, at its size.
        let side = min(wide.inspectorWidth, rest.width)
        frames[.inspector] = CGRect(x: rest.maxX - side, y: rest.minY, width: side, height: rest.height)
        let placed: [StudioZone: CGRect]
        switch StudioShellRules.tools(form: form) {
        case .strip: placed = stacked(in: rest, bounds: bounds, zones)
        case .column: placed = columns(in: rest, zones)
        case .rail: placed = landscape(in: rest, zones)
        }
        frames.merge(placed) { $1 }
        let line = SenkoBorder.regular
        if let frame = frames[.workspace], !isEmpty(zones[.workspace], in: frame.size) {
            frames[.workspaceLine] = StudioShellRules.tools(form: form) == .rail
                ? CGRect(x: frame.minX, y: frame.minY, width: line, height: frame.height)
                : CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: line)
        }
        if let frame = frames[.inspector], !isEmpty(zones[.inspector], in: frame.size) {
            frames[.inspectorLine] = CGRect(x: frame.minX, y: frame.minY, width: line, height: frame.height)
        }
        // A part with no place of its own (the hairline of an empty slot) has no size either.
        for zone in zones.keys where frames[zone] == nil { frames[zone] = CGRect(origin: bounds.origin, size: .zero) }
        return frames
    }

    // MARK: Compact and tabletop

    private func stacked(in rest: CGRect, bounds: CGRect, _ zones: Zones) -> [StudioZone: CGRect] {
        var frames: [StudioZone: CGRect] = [:]
        func row(_ zone: StudioZone, _ y: CGFloat, _ height: CGFloat) {
            frames[zone] = CGRect(x: rest.minX, y: y, width: rest.width, height: max(0, height))
        }
        let above = height(zones[.stageBar(.top)], width: rest.width), below = height(zones[.stageBar(.bottom)], width: rest.width)
        let context = height(zones[.contextBar], width: rest.width), strip = height(zones[.tools], width: rest.width)
        let bottom = rest.maxY - strip
        // What the stage and the workspace share, the workspace's part, and the least the panel's giver keeps.
        let stage: CGFloat, workspace: CGFloat, panel: CGFloat, flatTop: CGFloat
        if case let .tabletop(upper, flat) = form {
            // The upright half is the stage's; a panel takes its height from the flat half.
            flatTop = bounds.minY + flat
            stage = bounds.minY + upper - rest.minY - above
            let area = bottom - context - below - flatTop
            workspace = area
            panel = min(panelHeight(room: max(0, area - least(zones[.workspace], width: rest.width)), replaced: max(0, area) + context),
                        max(0, bottom - flatTop))
        } else {
            let area = bottom - context - below - above - rest.minY
            let split = share(area, width: rest.width, zones)
            workspace = split.workspace
            let stageLeast = least(zones[.stage], width: rest.width)
            panel = panelHeight(room: split.stage - stageLeast, replaced: workspace + context)
            // From the stage down to its least, then from the workspace (a keyboard up), then from the stage again.
            let left = split.stage - (replaces ? max(0, panel - workspace - context) : panel)
            stage = max(0, left, replaces ? 0 : min(stageLeast, area - panel))
            flatTop = rest.minY + above + stage
        }
        row(.stageBar(.top), rest.minY, above)
        row(.stage, rest.minY + above, stage)
        row(.stageBar(.bottom), flatTop, below)
        row(.panel, bottom - panel, panel)
        // Behind a panel that replaces them, the workspace and the context bar keep the places they had.
        let foot = replaces ? bottom : bottom - panel
        row(.contextBar, foot - context, context)
        row(.workspace, flatTop + below, replaces ? workspace : foot - context - flatTop - below)
        row(.tools, bottom, strip)
        return frames
    }

    private var replaces: Bool { room == .replacesWorkspace }

    /// The panel's height: from the stage as much as its content needs, or all of the `replaced` zones' room.
    private func panelHeight(room available: CGFloat, replaced: CGFloat) -> CGFloat {
        switch room {
        case nil: 0
        case let .fromStage(limit):
            StudioShellRules.panelHeight(content: panelContent, room: available, limit: limit, keyboardUp: keyboardUp)
        case .replacesWorkspace:
            StudioShellRules.panelHeight(content: .infinity, room: replaced, limit: nil, keyboardUp: keyboardUp)
        }
    }

    // MARK: Wide and landscape

    private func columns(in rest: CGRect, _ zones: Zones) -> [StudioZone: CGRect] {
        let column = zones[.tools] == nil ? 0 : StudioShellMetrics.column
        let pane = zones[.leadingPane]?.sizeThatFits(ProposedViewSize(width: nil, height: rest.height)).width ?? 0
        let side = isEmpty(zones[.inspector], in: CGSize(width: wide.inspectorWidth, height: rest.height)) ? 0 : wide.inspectorWidth
        let start = rest.minX + column + pane
        let middle = CGRect(x: start, y: rest.minY, width: max(0, rest.maxX - side - start), height: rest.height)
        var frames = stageColumn(in: middle, workspaceWidth: wide.workspaceUnderInspector ? middle.width + side : middle.width, zones)
        let foot = wide.workspaceUnderInspector ? frames[.workspace]?.minY ?? rest.maxY : rest.maxY
        frames[.tools] = CGRect(x: rest.minX, y: rest.minY, width: column, height: rest.height)
        frames[.leadingPane] = CGRect(x: rest.minX + column, y: rest.minY, width: pane, height: rest.height)
        frames[.inspector] = CGRect(x: rest.maxX - side, y: rest.minY, width: side, height: foot - rest.minY)
        return frames
    }

    private func landscape(in rest: CGRect, _ zones: Zones) -> [StudioZone: CGRect] {
        let rail = zones[.tools] == nil ? 0 : StudioShellMetrics.landscapeRail
        let room = max(0, rest.width - rail)
        let empty = isEmpty(zones[.workspace], in: CGSize(width: room, height: rest.height))
        let width = empty ? room : min(wide.landscapeStageWidth ?? room / 2, room)
        var frames = stageColumn(in: CGRect(x: rest.minX, y: rest.minY, width: width, height: rest.height), workspaceWidth: nil, zones)
        frames[.workspace] = CGRect(x: rest.minX + width, y: rest.minY, width: room - width, height: rest.height)
        frames[.tools] = CGRect(x: rest.maxX - rail, y: rest.minY, width: rail, height: rest.height)
        return frames
    }

    /// The stage and its bar, over a workspace `workspaceWidth` wide (nil: it isn't under them).
    private func stageColumn(in rect: CGRect, workspaceWidth: CGFloat?, _ zones: Zones) -> [StudioZone: CGRect] {
        let above = height(zones[.stageBar(.top)], width: rect.width), below = height(zones[.stageBar(.bottom)], width: rect.width)
        let area = max(0, rect.height - above - below)
        let split = workspaceWidth.map { share(area, width: rect.width, workspaceWidth: $0, zones) } ?? (stage: area, workspace: 0)
        func row(_ y: CGFloat, _ height: CGFloat, width: CGFloat? = nil) -> CGRect {
            CGRect(x: rect.minX, y: y, width: width ?? rect.width, height: height)
        }
        let foot = rect.minY + above + split.stage
        return [.stageBar(.top): row(rect.minY, above), .stage: row(rect.minY + above, split.stage), .stageBar(.bottom): row(foot, below),
                .workspace: row(foot + below, split.workspace, width: workspaceWidth)]
    }

    // MARK: Sizes

    /// An empty slot is 0 by 0 whatever it is offered.
    private func isEmpty(_ view: LayoutSubview?, in size: CGSize) -> Bool {
        view.map { $0.sizeThatFits(ProposedViewSize(size)) == .zero } ?? true
    }

    private func height(_ view: LayoutSubview?, width: CGFloat) -> CGFloat {
        view?.sizeThatFits(ProposedViewSize(width: width, height: nil)).height ?? 0
    }

    private func least(_ view: LayoutSubview?, width: CGFloat) -> CGFloat {
        view?.sizeThatFits(ProposedViewSize(width: width, height: 0)).height ?? 0
    }

    /// `area` between the stage and the workspace under it. A stage with a greatest height gets it while the workspace keeps
    /// its least; any other gets what the workspace leaves of half the area, or takes past it.
    private func share(_ area: CGFloat, width: CGFloat, workspaceWidth: CGFloat? = nil, _ zones: Zones) -> (stage: CGFloat, workspace: CGFloat) {
        guard let stage = zones[.stage], let workspace = zones[.workspace], area > 0 else { return (max(0, area), 0) }
        let under = workspaceWidth ?? width
        let most = workspace.sizeThatFits(ProposedViewSize(width: under, height: .infinity)).height
        let stageMost = stage.sizeThatFits(ProposedViewSize(width: width, height: .infinity)).height
        let wanted: CGFloat
        if stageMost.isFinite {
            wanted = area - min(stageMost, max(area - least(workspace, width: under), least(stage, width: width)))
        } else {
            wanted = workspace.sizeThatFits(ProposedViewSize(width: under, height: area / 2)).height
        }
        let height = max(0, min(wanted, most, area))
        return (area - height, height)
    }
}
