import SwiftUI
import UIKit

/// The state of an app shell's top: its menu, and what the side rail and the keyboard leave it. A shell keeps one and
/// gives it to its `ShellBar` and to `.shellTop(…)`, which keeps it in step with the shell.
@MainActor @Observable final class ShellTopState {
    fileprivate enum MenuForm { case sheet, popover }

    /// How the menu is presented, fixed while it is open.
    fileprivate var menuForm: MenuForm?
    /// The menu is open or still leaving the screen.
    fileprivate(set) var menuIsUp = false
    private var measuredSideRail: Bool?
    /// The window has Duo's side rail; a shell works out its layout from it. The window's until the shell is measured, and
    /// read here, not in `init`: SwiftUI makes a `@State` object again when what its `init` read of the window changes.
    fileprivate(set) var hasSideRail: Bool {
        get { measuredSideRail ?? WindowMetrics.hasSideRail() }
        set { measuredSideRail = newValue }
    }
    fileprivate let keyboardTop = ShellKeyboardTop()
    /// Where the shell is, to tell whether something is still presented over it, and what its view was last given.
    @ObservationIgnored fileprivate let host = ShellHost()
    /// What the editor's gate says it wants to present.
    @ObservationIgnored fileprivate let wanted = ShellWanted()

    init() {}

    /// Something is presented over the shell's screen, its dismissal included.
    var isPresenting: Bool { host.isPresenting }

    /// Stores the rail once the shell is on screen, unless it is measured already: only a stored value tells SwiftUI, and
    /// `tracksSideRail`, that a later one differs.
    fileprivate func seedSideRail(_ rail: Bool) { if measuredSideRail == nil { measuredSideRail = rail } }

    /// A sheet of the editor's own that leaves the title usable above it goes first too: one thing is presented at a time.
    /// Taps while the menu is up, or waits to be, do nothing. An alert the editor raises while the menu waits comes instead
    /// of it: two at once would lose the alert.
    func openMenu() {
        host.afterPanel { [self] in
            guard menuForm == nil else { return }
            host.dismissPresented(unless: wanted) { [self] in
                menuIsUp = true
                menuForm = Self.menuForm(for: host.form)
            }
        }
    }

    func closeMenu() { menuForm = nil }

    fileprivate static func menuForm(for form: ShellTopForm) -> MenuForm { form == .wide ? .popover : .sheet }

    private func presents(_ form: MenuForm) -> Binding<Bool> {
        Binding(get: { self.menuForm == form }, set: { if !$0, self.menuForm == form { self.menuForm = nil } })
    }

    /// The menu is open as a popover at the title (`ShellBar`).
    var menuPopover: Binding<Bool> { presents(.popover) }
    fileprivate var menuSheet: Binding<Bool> { presents(.sheet) }
}

extension View {
    /// The top of an app shell around the shell's own bar and zones (docs/design/senko-style.md, "App shell top"): on Duo
    /// folded ✕ and the tools on the side rail and the gap over the home indicator; the hairline beside the rail in every
    /// form; the menu's sheet; and the environment the slots read. `state` is the one the shell's `ShellBar` has. `commands` are the bar's
    /// too: the ones that present something or leave the editor go through `afterPanel` already.
    /// `sideRailOverride` (tests): the Duo side rail as given instead of the window's.
    func shellTop(form: ShellTopForm, commands: ShellCommands, ids: ShellIDs, state: ShellTopState, menu: ShellMenu,
                  document: ShellDocument, afterPanel: ShellAfterPanel, sideRailOverride: Bool? = nil) -> some View {
        modifier(ShellTop(form: form, commands: commands, ids: ids, state: state, menu: menu, document: document,
                          afterPanel: afterPanel, sideRailOverride: sideRailOverride))
    }
}

private struct ShellTop: ViewModifier {
    let form: ShellTopForm
    let commands: ShellCommands
    let ids: ShellIDs
    let state: ShellTopState
    let menu: ShellMenu
    let document: ShellDocument
    let afterPanel: ShellAfterPanel
    let sideRailOverride: Bool?

    /// The side rail is on the physical right in right-to-left too.
    @Environment(\.layoutDirection) private var layoutDirection

    /// The rail's tools under ✕ and the ones the keyboard leaves no room for.
    private var railTools: (shown: [ShellRail.Tool], dropped: [ShellRail.Tool]) {
        guard form == .folded else { return ([], []) }
        let offered = commands.askOpen ? ShellRail.askOpenTools() : ShellRail.Tool.allCases
        let top = (WindowMetrics.keyWindow.map { WindowMetrics.sideRailSlot($0).minY } ?? 0)
            + ShellRail.toolsTopInset(askOpen: commands.askOpen)
        let room = ShellRail.shown(toolsTop: top, step: ShellRail.step, keyboardTop: state.keyboardTop.top).count
        return (Array(offered.prefix(room)), Array(offered.dropFirst(room)))
    }

    /// Ask Senko's panel is up on a sheet, which rides up on its own keyboard: nothing under it moves.
    private var keepsStill: Bool { commands.askOpen && !commands.askCovers }

    /// Folded: the space under what is last on the screen; none on top of a keyboard.
    private var bottomGap: CGFloat {
        form == .folded && (keepsStill || state.keyboardTop.top == nil) ? ShellMetrics.foldedBottom : 0
    }

    private var sideRail: Binding<Bool> {
        Binding(get: { state.hasSideRail }, set: { rail in
            let rail = sideRailOverride ?? rail
            if state.hasSideRail != rail { state.hasSideRail = rail }
        })
    }

    func body(content: Content) -> some View {
        let rail = railTools
        content
            // Safe area rather than padding, so a bar's background still runs to the edge.
            .safeAreaPadding(.bottom, bottomGap)
            // Over the content, so nothing moves for it, and from edge to edge of the screen, behind a keyboard and the bar on it.
            .overlay(alignment: screenRightAlignment(in: layoutDirection)) {
                if state.hasSideRail {
                    Rectangle().fill(SenkoColor.line).frame(width: SenkoBorder.regular)
                        .ignoresSafeArea(edges: .vertical)
                        .accessibilityHidden(true).allowsHitTesting(false)
                }
            }
            .ignoresSafeArea(.keyboard, edges: keepsStill ? .bottom : [])
            // Folded, `bottomGap` stands in for the screen's bottom inset; a keyboard still pushes the content up.
            .ignoresSafeArea(.container, edges: form == .folded ? .bottom : [])
            .background(SenkoColor.paper.ignoresSafeArea())
            .background(ShellHostReader(host: state.host, form: form, afterPanel: afterPanel))
            .toolbar(.hidden, for: .navigationBar)
            .sideRailActions(form == .folded) { ShellRailClose(id: ids.close, commands: commands) }
            .sideRailActions(form == .folded, topInset: ShellRail.toolsTopInset(askOpen: commands.askOpen)) {
                ShellRailTools(tools: rail.shown, commands: commands, ids: ids)
            }
            .tracksSideRail(sideRail)
            .onAppear { state.seedSideRail(sideRailOverride ?? WindowMetrics.hasSideRail()) }
            .sheet(isPresented: state.menuSheet) {
                ShellMenuView(document: document, menu: menu, ids: ids, isPopover: false, dismiss: state.closeMenu)
            }
            // The menu closes rather than change its presentation while open.
            .onChange(of: form) { _, form in
                if let menuForm = state.menuForm, menuForm != ShellTopState.menuForm(for: form) { state.closeMenu() }
            }
            .task(id: state.menuForm) {
                guard state.menuForm == nil, state.menuIsUp else { return }
                await state.host.waitUntilClear()
                if !Task.isCancelled { state.menuIsUp = false }
            }
            .environment(\.shellDroppedRailTools, rail.dropped)
            .environment(\.shellAfterPanel, afterPanel)
            .environment(\.shellMenuUp, state.menuIsUp)
            .environment(\.shellWanted, state.wanted)
    }
}
