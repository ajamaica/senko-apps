import SwiftUI

/// The bar of an app shell (docs/design/senko-style.md, "App shell top"): ✕, title, Undo, Redo, on wide the app's action,
/// and Ask Senko as `ask` says; folded, the title line alone (the rail has the rest: `.shellTop(…)`).
/// The title is one view in every form, so the menu's popover keeps its anchor.
struct ShellBar: View {
    let form: ShellTopForm
    let document: ShellDocument
    let commands: ShellCommands
    let ids: ShellIDs
    let ask: ShellAskForm
    let action: ShellAction?
    let openInWindow: ShellWindow?
    let state: ShellTopState
    let menu: ShellMenu
    /// How far from the bar's start the title may reach; nil: as far as the buttons.
    var titleEnd: CGFloat? = nil

    @State private var width: CGFloat = 0

    private var folded: Bool { form == .folded }

    var body: some View {
        HStack(spacing: SenkoSpace.s0) {
            if !folded { close }
            SenkoEditorTitle(app: document.app, title: document.name, detail: document.detail, state: document.state,
                             stateIsError: document.stateIsError, form: folded ? .line : .bar, action: state.openMenu)
                .accessibilityIdentifier(ids.title)
                // The popover points at the name's start, not at the middle of the bar.
                .background(alignment: .leading) {
                    Color.clear.frame(width: SenkoControl.hitArea)
                        .popover(isPresented: state.menuPopover, arrowEdge: .top) {
                            ShellMenuView(document: document, menu: menu, ids: ids, isPopover: true, dismiss: state.closeMenu)
                                .presentationCompactAdaptation(.popover)
                        }
                }
                .padding(.horizontal, folded ? SenkoSpace.s0 : SenkoSpace.s4)
                // Less the bar's own margin and ✕ before it.
                .frame(maxWidth: titleEnd.map { max(0, $0 - SenkoSpace.s8 - SenkoControl.hitArea) }, alignment: .leading)
            if titleEnd != nil { Spacer(minLength: SenkoSpace.s0) }
            if !folded {
                SenkoIconButton("arrow.uturn.backward", label: "Undo", action: commands.undo)
                    .disabled(!commands.canUndo)
                    .accessibilityIdentifier(ids.undo)
                SenkoIconButton("arrow.uturn.forward", label: "Redo", action: commands.redo)
                    .disabled(!commands.canRedo)
                    .accessibilityIdentifier(ids.redo)
                if form == .wide, let action {
                    SenkoIconButton(action.symbol, label: action.title, tone: .ember, action: action.action)
                        .senkoHoldMenu(action.menu)
                        .disabled(!action.enabled)
                        .accessibilityIdentifier(ids.action)
                }
                askSenko
            }
        }
        .padding(.horizontal, folded ? SenkoSpace.s16 : SenkoSpace.s8)
        .frame(height: folded ? ShellMetrics.titleLine : ShellMetrics.bar)
        .overlay(alignment: .bottom) {
            Rectangle().fill(SenkoColor.line).frame(height: SenkoBorder.regular).accessibilityHidden(true)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // iPad: clear of the window's own controls, as a navigation bar's items are.
        .containerCornerOffset(folded ? [] : .leading, sizeToFit: true)
    }

    @ViewBuilder private var askSenko: some View {
        if ask.showsPill(barWidth: width) {
            SenkoAskPill(working: commands.askWorking, on: commands.askOpen && commands.askToggles, action: commands.ask)
                .disabled(!commands.canAsk)
                .accessibilityAddTraits(commands.askOpen ? .isSelected : [])
                .accessibilityIdentifier(ids.ask)
                // The bar's height is fixed: the label stops growing where it still fits, as the title does.
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .accessibilityShowsLargeContentViewer {
                    Label { Text("Ask Senko") } icon: { SenkoMark.image(size: .control) }
                }
                .padding(.leading, SenkoSpace.s8)
        } else if ask != .none {
            ShellAsk(commands: commands).accessibilityIdentifier(ids.ask)
        }
    }

    @ViewBuilder private var close: some View {
        let button = SenkoCloseButton(action: commands.close).accessibilityIdentifier(ids.close)
        if let openInWindow {
            button.opensInWindow(leave: openInWindow.leave, route: openInWindow.route).disabled(!commands.canClose)
        } else {
            button.disabled(!commands.canClose)
        }
    }
}

/// What the bar has for Ask Senko: the mark, the pill, or nothing where another place has it (a ribbon).
enum ShellAskForm {
    case button, pill, none

    /// The least bar the pill fits in beside a title; under it the pill is the mark alone.
    static let pillMinWidth: CGFloat = 600

    func showsPill(barWidth: CGFloat) -> Bool { self == .pill && barWidth >= Self.pillMinWidth }
}

/// Ask Senko as a bar button (an app shell's bar, the keyboard bar): the ember mark, its ring turning while Senko works.
struct ShellAsk: View {
    let commands: ShellCommands

    var body: some View {
        SenkoIconButton(label: Text(AppLocalized("Ask Senko")), action: commands.ask) {
            SenkoMark.image(size: .control)
                .foregroundStyle(SenkoColor.ember)
                .askSenkoWorkingRing(commands.askWorking, inset: -7)
        }
        .disabled(!commands.canAsk)
        .askSenkoWorkingValue(commands.askWorking)
        .accessibilityAddTraits(commands.askOpen ? .isSelected : [])
    }
}

// MARK: The folded rail

/// ✕ in the rail's first slot.
struct ShellRailClose: View {
    let id: String
    let commands: ShellCommands

    var body: some View {
        SenkoCloseButton(action: commands.close).disabled(!commands.canClose).accessibilityIdentifier(id)
    }
}

/// The rail's tools under ✕, each in its own circle.
struct ShellRailTools: View {
    let tools: [ShellRail.Tool]
    let commands: ShellCommands
    let ids: ShellIDs

    var body: some View {
        ForEach(tools, id: \.self) { tool in
            switch tool {
            case .undo:
                SenkoCircleButton("arrow.uturn.backward", label: "Undo", action: commands.undo)
                    .disabled(!commands.canUndo)
                    .accessibilityIdentifier(ids.undo)
            case .redo:
                SenkoCircleButton("arrow.uturn.forward", label: "Redo", action: commands.redo)
                    .disabled(!commands.canRedo)
                    .accessibilityIdentifier(ids.redo)
            case .ask:
                Button(action: commands.ask) {
                    SenkoMark.image(size: .control).askSenkoWorkingRing(commands.askWorking, inset: -7)
                        .foregroundStyle(SenkoColor.ember).sideRailCircle()
                }
                .buttonStyle(.plain)
                .disabled(!commands.canAsk)
                .accessibilityLabel(AppLocalized("Ask Senko"))
                .askSenkoWorkingValue(commands.askWorking)
                .accessibilityIdentifier(ids.ask)
            }
        }
    }
}
