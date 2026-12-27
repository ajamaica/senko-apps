import SwiftUI
import UIKit

/// The Office app shell (docs/design/senko-style.md, "Office app shell"): all the chrome around a Docs, Sheets or
/// Slides editor. The editor fills the slots and draws no bars, rail buttons, dock or More menu of its own; the shell
/// has no per-app switches.
///
/// The shell works out one layout and gives it to the slots (`\.officeShellLayout`); the editor around the shell copies it
/// out of its canvas slot (`OfficeShellLayoutReader`). The canvas keeps its identity when the layout changes. Ask Senko's
/// panel isn't part of the shell: the editor draws it over or beside, with
/// `railTopInset: OfficeShellRail.askPanelTopInset(layout:)`, and reports it in `commands.askOpen`; its pill in the wide
/// layout is in the editor's `ribbon`. What a slot or a panel body presents goes through `\.officeShellAfterPanel`.
struct OfficeShell<TopStrip: View, Canvas: View, BottomStrip: View, Ribbon: View, Panel: View>: View {
    private let document: OfficeShellDocument
    private let commands: OfficeShellCommands
    private let menu: OfficeDocumentMenu
    private let groups: [OfficeToolGroup]
    private let action: OfficeShellAction?
    @Binding private var selectedGroup: String?
    private let isEditingText: Bool
    /// Editing takes the tool panel's sheet away, as the keyboard would cover it; false while the editor's text field and
    /// the sheet can share the screen (Sheets' find field).
    private let closesPanelOnEdit: Bool
    private let supportsWide: Bool
    private let openInWindow: OfficeShellWindow?
    /// Tests: the Duo side rail as given instead of the window's.
    private let sideRailOverride: Bool?
    private let topStrip: TopStrip
    private let canvas: Canvas
    private let bottomStrip: BottomStrip
    private let ribbon: Ribbon
    private let panel: (String) -> Panel

    @Environment(\.windowSize) private var windowSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    /// The side rail is on the physical right in right-to-left too.
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var sideRail = WindowMetrics.hasSideRail()
    @State private var keyboardTop = OfficeKeyboardTop()
    /// How the Document menu is presented, fixed while it is open.
    @State private var menuForm: MenuForm?
    /// The Document menu is open or still leaving the screen.
    @State private var menuUp = false
    /// The group the panel last showed, so its sheet keeps its content while it slides away.
    @State private var lastGroup: String?
    /// What waits for the panel's sheet to go: one thing is presented at a time.
    @State private var afterPanel = OfficeFormatQueue()
    /// Where the shell is, to tell whether something is still presented over it.
    @State private var host = OfficeShellHost()
    /// What the editor's gate says it wants to present.
    @State private var editorWants = OfficeShellWanted()

    private enum MenuForm { case sheet, popover }
    private enum PanelForm { case sheet, side }

    init(document: OfficeShellDocument, commands: OfficeShellCommands, menu: OfficeDocumentMenu,
         groups: [OfficeToolGroup], action: OfficeShellAction? = nil,
         selectedGroup: Binding<String?>, isEditingText: Bool, closesPanelOnEdit: Bool = true, supportsWide: Bool = true,
         openInWindow: OfficeShellWindow? = nil, sideRailOverride: Bool? = nil,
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
                                  hasSideRail: sideRailOverride ?? sideRail, supportsWide: supportsWide)
    }

    /// The rail's tools under ✕ and the ones the keyboard leaves no room for.
    private var railTools: (shown: [OfficeShellRail.Tool], dropped: [OfficeShellRail.Tool]) {
        guard layout == .folded else { return ([], []) }
        let offered = commands.askOpen ? OfficeShellRail.askOpenTools() : OfficeShellRail.Tool.allCases
        let top = (WindowMetrics.keyWindow.map { WindowMetrics.sideRailSlot($0).minY } ?? 0)
            + OfficeShellRail.toolsTopInset(askOpen: commands.askOpen)
        let room = OfficeShellRail.shown(toolsTop: top, step: OfficeShellRail.step, keyboardTop: keyboardTop.top).count
        return (Array(offered.prefix(room)), Array(offered.dropFirst(room)))
    }

    private var showsDock: Bool {
        OfficeShellRules.showsDock(layout: layout, isEditingText: isEditingText, askOpen: commands.askOpen)
            && !(groups.isEmpty && action == nil)
    }

    /// Folded: the space under the dock, or under what is last without it; none on top of a keyboard.
    private var bottomGap: CGFloat {
        layout == .folded && (commands.askOpen || keyboardTop.top == nil) ? OfficeShellMetrics.foldedBottom : 0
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
        let rail = railTools
        VStack(spacing: 0) {
            OfficeShellBar(layout: layout, document: document, commands: barCommands, action: action,
                           openInWindow: openInWindow?.leaving(after: OfficeShellAfterPanel(perform: leavingPanel)),
                           openMenu: openMenu,
                           menuPopover: presents(.popover)) { menuView(isPopover: true) }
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
        // Safe area rather than padding, so a bar's background still runs to the edge.
        .safeAreaPadding(.bottom, bottomGap)
        // Over the content, so nothing moves for it, and from edge to edge of the screen, behind a keyboard and the bar on it.
        .overlay(alignment: screenRightAlignment(in: layoutDirection)) {
            if layout == .folded {
                Rectangle().fill(SenkoColor.line).frame(width: SenkoBorder.regular)
                    .ignoresSafeArea(edges: .vertical)
                    .accessibilityHidden(true).allowsHitTesting(false)
            }
        }
        // Ask Senko's panel rides up on its own keyboard: nothing under it moves.
        .ignoresSafeArea(.keyboard, edges: commands.askOpen ? .bottom : [])
        // Folded, `bottomGap` stands in for the screen's bottom inset; a keyboard still pushes the content up.
        .ignoresSafeArea(.container, edges: layout == .folded ? .bottom : [])
        .background(SenkoColor.paper.ignoresSafeArea())
        .background(OfficeShellHostReader(host: host))
        // A slow dismissal: what waits doesn't present over the leaving sheet.
        .onAppear { afterPanel.sheetStillShown = { [weak host] in host?.isPresenting ?? false } }
        .toolbar(.hidden, for: .navigationBar)
        .sideRailActions(layout == .folded) { OfficeShellRailClose(close: barCommands.close) }
        .sideRailActions(layout == .folded, topInset: OfficeShellRail.toolsTopInset(askOpen: commands.askOpen)) {
            OfficeShellRailTools(tools: rail.shown, commands: barCommands)
        }
        .tracksSideRail($sideRail)
        .sheet(isPresented: presents(.sheet)) { menuView(isPopover: false) }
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
        .onChange(of: selectedGroup, initial: true) { _, group in if let group { lastGroup = group } }
        .onChange(of: layout) { _, layout in
            // The menu closes rather than change its presentation while open; the ribbon replaces the panel.
            if let menuForm, menuForm != Self.menuForm(for: layout) { self.menuForm = nil }
            if layout == .wide { selectedGroup = nil }
        }
        .onChange(of: commands.askOpen) { _, open in if open { selectedGroup = nil } }
        // The keyboard and the panel's sheet would share the screen; beside the content the panel stays.
        .onChange(of: isEditingText && closesPanelOnEdit && !panelIsSide) { _, covers in if covers { selectedGroup = nil } }
        .task(id: menuForm) {
            guard menuForm == nil, menuUp else { return }
            await host.waitUntilClear()
            if !Task.isCancelled { menuUp = false }
        }
        .tint(SenkoColor.ember)
        .environment(\.officeShellLayout, layout)
        .environment(\.officeShellDroppedRailTools, rail.dropped)
        .environment(\.officeShellAfterPanel, OfficeShellAfterPanel(perform: leavingPanel))
        .environment(\.officeShellMenuUp, menuUp)
        .environment(\.officeShellWanted, editorWants)
    }

    // MARK: Commands

    /// Runs `command` once the tool panel's sheet is out of the way, closing it; at once when there is none.
    private func leavingPanel(_ command: @escaping () -> Void) {
        afterPanel.run(sheetOpen: panelForm == .sheet, leave: { selectedGroup = nil },
                       sheetWanted: { panelForm == .sheet }, command)
    }

    /// The editor's commands; the ones that present something or leave the editor close the panel's sheet first.
    private var barCommands: OfficeShellCommands {
        var commands = commands
        commands.close = { leavingPanel(self.commands.close) }
        commands.ask = { leavingPanel(self.commands.ask) }
        return commands
    }

    // MARK: Document menu

    private static func menuForm(for layout: OfficeShellLayout) -> MenuForm { layout == .wide ? .popover : .sheet }

    /// A sheet of the editor's own that leaves the title usable above it goes first too: one thing is presented at a time.
    /// Taps while the menu is up, or waits to be, do nothing. An alert the editor raises while the menu waits comes instead
    /// of it: two at once would lose the alert.
    private func openMenu() {
        leavingPanel {
            guard menuForm == nil else { return }
            host.dismissPresented(unless: editorWants) {
                menuUp = true
                menuForm = Self.menuForm(for: layout)
            }
        }
    }

    private func presents(_ form: MenuForm) -> Binding<Bool> {
        Binding(get: { menuForm == form }, set: { if !$0, menuForm == form { menuForm = nil } })
    }

    private func menuView(isPopover: Bool) -> some View {
        OfficeDocumentMenuView(document: document, menu: menu, isPopover: isPopover) { menuForm = nil }
    }

    // MARK: Tools

    private var dockItems: [SenkoToolDock.Item] {
        var items = groups.map { group in
            SenkoToolDock.Item(title: group.title, symbol: group.symbol, id: "office.dock." + group.id,
                               selected: group.id == selectedGroup, enabled: group.enabled) { selectedGroup = group.id }
        }
        if let action {
            items.append(SenkoToolDock.Item(title: action.title, symbol: action.symbol, id: "office.action",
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

/// "Open in new window" beside Close, on iPad, for a screen that opts in: `route` is worked out as the button is tapped
/// (nil: nothing opens), then `leave` saves and closes the editor (false: it stays) before the window opens.
struct OfficeShellWindow {
    let route: @MainActor () async -> SenkoAppWindowRoute?
    let leave: @MainActor () async -> Bool

    /// The same, leaving only once the tool panel's sheet has gone: an alert about a failed save can show then.
    func leaving(after afterPanel: OfficeShellAfterPanel) -> OfficeShellWindow {
        OfficeShellWindow(route: route) {
            await withCheckedContinuation { continuation in afterPanel { continuation.resume() } }
            return await leave()
        }
    }
}

/// Runs an action clear of the tool panel's sheet, for whatever presents something (a picker, a form, an alert) or leaves
/// the editor: at once when no such sheet is up (the side panel stays open), otherwise the panel closes and the action
/// runs after the sheet has gone. Outside a shell it runs at once.
struct OfficeShellAfterPanel {
    fileprivate var perform: @MainActor (@escaping () -> Void) -> Void = { $0() }

    @MainActor func callAsFunction(_ action: @escaping () -> Void) { perform(action) }
}

extension EnvironmentValues {
    /// The Office app shell's layout, set by the shell for its slots.
    @Entry var officeShellLayout: OfficeShellLayout = .phone
    /// The rail tools the keyboard covers, set by the shell for its slots: an editor's keyboard bar shows them
    /// (`OfficeKeyboardCluster`).
    @Entry var officeShellDroppedRailTools: [OfficeShellRail.Tool] = []
    /// Sequences a presentation after the tool panel, set by the shell for its slots and panel bodies.
    @Entry var officeShellAfterPanel = OfficeShellAfterPanel()
    /// The Document menu is on screen, set by the shell for `OfficeShellPanelGate`.
    @Entry var officeShellMenuUp = false
    /// Where `OfficeShellPanelGate` tells the shell what the editor wants to present.
    @Entry var officeShellWanted: OfficeShellWanted?
}

/// Whether the editor wants to present something, what is on screen already included.
@MainActor final class OfficeShellWanted {
    var isWanted = false

    nonisolated init() {}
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

/// The view controller the shell is in, found from a view of its own.
@MainActor private final class OfficeShellHost {
    weak var view: UIView?

    /// Something is presented over the shell's screen, its dismissal included.
    var isPresenting: Bool { presented != nil }

    private var presented: UIViewController? {
        var responder: UIResponder? = view
        while let next = responder?.next {
            if let controller = next as? UIViewController { return controller.presentedViewController }
            responder = next
        }
        return nil
    }

    /// An action waits for what was presented to go.
    private var isWaiting = false

    /// Dismisses what is presented over the shell's screen, then runs `action` in an update of its own; at once when
    /// nothing is, and not at all while an earlier one waits or when the editor has something else to show by then.
    func dismissPresented(unless wanted: OfficeShellWanted, then action: @escaping () -> Void) {
        guard !isWaiting else { return }
        guard let leaving = presented else { return wanted.isWanted ? () : action() }
        isWaiting = true
        if !leaving.isBeingDismissed { leaving.presentingViewController?.dismiss(animated: true) }
        Task { [weak self, weak leaving] in
            // The editor stops wanting the sheet a moment after it has gone; what it wants still, it presents next.
            let end = ContinuousClock.now + .seconds(3)
            while let self, ContinuousClock.now < end, wanted.isWanted || isPresenting, presented == nil || presented === leaving {
                try? await Task.sleep(for: .milliseconds(30))
            }
            guard let self else { return }
            isWaiting = false
            if presented == nil || presented === leaving { action() }
        }
    }

    /// Until nothing is presented over the shell's screen, but no longer than any dismissal takes: what can't be dismissed
    /// keeps its place.
    func waitUntilClear() async {
        let end = ContinuousClock.now + .seconds(3)
        while isPresenting, ContinuousClock.now < end, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(30)) }
    }
}

private struct OfficeShellHostReader: UIViewRepresentable {
    let host: OfficeShellHost

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        host.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}
