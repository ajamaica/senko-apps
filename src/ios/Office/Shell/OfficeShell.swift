import SwiftUI

/// The Office app shell (docs/design/senko-style.md, "Office app shell"): all the chrome around a Docs, Sheets or
/// Slides editor. The editor fills the slots and draws no bars, rail buttons, dock or More menu of its own; the shell
/// has no per-app switches. Its top (the bar, the side rail, the Document menu) is the one the app shells share:
/// `ShellBar` and `.shellTop(…)`.
///
/// The shell works out one layout and gives it to the slots (`\.officeShellLayout`); the editor around the shell copies it
/// out of its canvas slot (`OfficeShellLayoutReader`). The canvas keeps its identity when the layout changes. Ask Senko's
/// panel isn't part of the shell: the editor draws it over or beside, with
/// `railTopInset: ShellRail.askPanelTopInset(layout:)`, and reports it in `commands.askOpen`; its pill in the wide
/// layout is in the editor's `ribbon`. What a slot or a panel body presents goes through `\.shellAfterPanel`.
struct OfficeShell<TopStrip: View, Canvas: View, BottomStrip: View, Ribbon: View, Panel: View>: View {
    private let document: ShellDocument
    private let commands: ShellCommands
    private let menu: ShellMenu
    private let groups: [OfficeToolGroup]
    private let action: ShellAction?
    @Binding private var selectedGroup: String?
    private let isEditingText: Bool
    /// Editing takes the tool panel's sheet away, as the keyboard would cover it; false while the editor's text field and
    /// the sheet can share the screen (Sheets' find field).
    private let closesPanelOnEdit: Bool
    private let supportsWide: Bool
    private let openInWindow: ShellWindow?
    /// Tests: the Duo side rail as given instead of the window's.
    private let sideRailOverride: Bool?
    private let topStrip: TopStrip
    private let canvas: Canvas
    private let bottomStrip: BottomStrip
    private let ribbon: Ribbon
    private let panel: (String) -> Panel

    @Environment(\.windowSize) private var windowSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    /// The Document menu, the side rail and the keyboard over it.
    @State private var top = ShellTopState()
    /// The group the panel last showed, so its sheet keeps its content while it slides away.
    @State private var lastGroup: String?
    /// What waits for the panel's sheet to go: one thing is presented at a time.
    @State private var afterPanel = OfficeFormatQueue()

    private enum PanelForm { case sheet, side }

    init(document: ShellDocument, commands: ShellCommands, menu: ShellMenu,
         groups: [OfficeToolGroup], action: ShellAction? = nil,
         selectedGroup: Binding<String?>, isEditingText: Bool, closesPanelOnEdit: Bool = true, supportsWide: Bool = true,
         openInWindow: ShellWindow? = nil, sideRailOverride: Bool? = nil,
         @ViewBuilder topStrip: () -> TopStrip, @ViewBuilder canvas: () -> Canvas,
         @ViewBuilder bottomStrip: () -> BottomStrip, @ViewBuilder ribbon: () -> Ribbon,
         @ViewBuilder panel: @escaping (String) -> Panel) {
        self.document = document
        self.commands = commands
        self.menu = menu
        self.groups = groups
        self.action = action
        _selectedGroup = selectedGroup
        self.isEditingText = isEditingText
        self.closesPanelOnEdit = closesPanelOnEdit
        self.supportsWide = supportsWide
        self.openInWindow = openInWindow
        self.sideRailOverride = sideRailOverride
        self.topStrip = topStrip()
        self.canvas = canvas()
        self.bottomStrip = bottomStrip()
        self.ribbon = ribbon()
        self.panel = panel
    }

    // MARK: Layout

    private var window: CGSize { windowSize.orKeyWindowSize }

    private var layout: OfficeShellLayout {
        OfficeShellLayout.resolve(width: window.width, height: window.height,
                                  regularWidth: horizontalSizeClass == .regular,
                                  hasSideRail: sideRailOverride ?? top.hasSideRail, supportsWide: supportsWide)
    }

    private var showsDock: Bool {
        OfficeShellRules.showsDock(layout: layout, isEditingText: isEditingText, askOpen: commands.askOpen)
            && !(groups.isEmpty && action == nil)
    }

    /// The tool panel goes beside the content in this window, not over it.
    private var panelIsSide: Bool { OfficeShellRules.panelIsSide(layout: layout, width: window.width) }

    /// How the tool panel shows now: nil while no group is open, in the wide layout (the ribbon has the tools) and under
    /// Ask Senko.
    private var panelForm: PanelForm? {
        guard layout != .wide, !commands.askOpen, groups.contains(where: { $0.id == selectedGroup }) else { return nil }
        return panelIsSide ? .side : .sheet
    }

    // MARK: Body

    var body: some View {
        VStack(spacing: 0) {
            ShellBar(form: layout.top, document: document, commands: barCommands, ids: .office,
                     // On wide the pill is in the editor's ribbon.
                     ask: layout == .phone ? .button : .none, action: action,
                     openInWindow: openInWindow?.leaving(after: ShellAfterPanel(perform: leavingPanel)),
                     state: top, menu: menu)
            if layout == .wide { OfficeShellStrip(line: .bottom) { ribbon } }
            // One structure for every layout, so the canvas keeps its identity when the window folds or turns.
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    OfficeShellStrip(line: .bottom) { topStrip }
                    canvas.frame(maxWidth: .infinity, maxHeight: .infinity)
                    OfficeShellStrip(line: .top) { bottomStrip }
                    if showsDock { SenkoToolDock(items: dockItems) }
                }
                if panelForm == .side {
                    Rectangle().fill(SenkoColor.line).frame(width: SenkoBorder.regular).accessibilityHidden(true)
                    toolPanel.frame(width: OfficeLayout.sidePanelWidth)
                }
            }
        }
        .formatSheet(isPresented: Binding(get: { panelForm == .sheet },
                                          // A rotation that puts the panel beside the content takes the sheet away too:
                                          // the group stays open then.
                                          set: { if !$0, panelForm == .sheet { selectedGroup = nil } }),
                     queue: afterPanel) {
            toolPanel
                .presentationDetents([.height(OfficeShellMetrics.panelDetent), .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .height(OfficeShellMetrics.panelDetent)))
                .presentationContentInteraction(.scrolls)
                .presentationDragIndicator(.visible)
                .presentationBackground(SenkoColor.paper)
        }
        // Around the panel's sheet, whose bodies read the environment it sets.
        .shellTop(form: layout.top, commands: barCommands, ids: .office, state: top, menu: menu, document: document,
                  afterPanel: ShellAfterPanel(perform: leavingPanel), sideRailOverride: sideRailOverride)
        // A slow dismissal: what waits doesn't present over the leaving sheet.
        .onAppear { [weak top] in afterPanel.sheetStillShown = { top?.isPresenting ?? false } }
        .onChange(of: selectedGroup, initial: true) { _, group in if let group { lastGroup = group } }
        .onChange(of: layout) { _, layout in
            // The ribbon replaces the panel.
            if layout == .wide { selectedGroup = nil }
        }
        .onChange(of: commands.askOpen) { _, open in if open { selectedGroup = nil } }
        // The keyboard and the panel's sheet would share the screen; beside the content the panel stays.
        .onChange(of: isEditingText && closesPanelOnEdit && !panelIsSide) { _, covers in if covers { selectedGroup = nil } }
        .tint(SenkoColor.ember)
        .environment(\.officeShellLayout, layout)
    }

    // MARK: Commands

    /// Runs `command` once the tool panel's sheet is out of the way, closing it; at once when there is none.
    private func leavingPanel(_ command: @escaping () -> Void) {
        afterPanel.run(sheetOpen: panelForm == .sheet, leave: { selectedGroup = nil },
                       sheetWanted: { panelForm == .sheet }, command)
    }

    /// The editor's commands; the ones that present something or leave the editor close the panel's sheet first.
    private var barCommands: ShellCommands {
        var commands = commands
        commands.close = { leavingPanel(self.commands.close) }
        commands.ask = { leavingPanel(self.commands.ask) }
        return commands
    }

    // MARK: Tools

    private var dockItems: [SenkoToolDock.Item] {
        var items = groups.map { group in
            SenkoToolDock.Item(title: group.title, symbol: group.symbol, id: "office.dock." + group.id,
                               selected: group.id == selectedGroup, enabled: group.enabled) { selectedGroup = group.id }
        }
        if let action {
            items.append(SenkoToolDock.Item(title: action.title, symbol: action.symbol, id: ShellIDs.office.action,
                                            enabled: action.enabled, isAction: true, menu: action.menu,
                                            action: action.action))
        }
        return items
    }

    private var toolPanel: some View {
        OfficeToolPanel(groups: groups, selection: Binding(get: { selectedGroup ?? lastGroup }, set: { selectedGroup = $0 }),
                        body: panel)
    }
}

/// A slot of the editor's own bars with its hairline on `line`'s side; an empty slot takes no room and has none.
private struct OfficeShellStrip<Content: View>: View {
    let line: VerticalEdge
    @ViewBuilder let content: Content

    var body: some View {
        Group(subviews: content) { parts in
            if !parts.isEmpty {
                VStack(spacing: 0) {
                    if line == .top { hairline }
                    ForEach(parts) { $0 }
                    if line == .bottom { hairline }
                }
            }
        }
    }

    private var hairline: some View {
        Rectangle().fill(SenkoColor.line).frame(height: SenkoBorder.regular).accessibilityHidden(true)
    }
}
