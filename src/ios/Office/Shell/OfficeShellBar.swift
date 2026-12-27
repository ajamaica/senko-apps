import SwiftUI

/// The Office app shell's document bar (docs/design/senko-style.md, "Office app shell"): phone, ✕, title, Undo, Redo
/// and Ask Senko; wide, the app's action in Ask Senko's place; folded, the title line alone (the rail has the rest).
/// The title is one view in every layout, so the Document menu's popover keeps its anchor.
struct OfficeShellBar<Menu: View>: View {
    let layout: OfficeShellLayout
    let document: OfficeShellDocument
    let commands: OfficeShellCommands
    let action: OfficeShellAction?
    let openInWindow: OfficeShellWindow?
    let openMenu: () -> Void
    @Binding var menuPopover: Bool
    @ViewBuilder let menu: () -> Menu

    private var folded: Bool { layout == .folded }

    var body: some View {
        HStack(spacing: SenkoSpace.s0) {
            if !folded { close }
            SenkoEditorTitle(title: document.name, state: document.state, stateIsError: document.stateIsError,
                             form: folded ? .line : .bar, action: openMenu)
                .accessibilityIdentifier("office.title")
                // The popover points at the name's start, not at the middle of the bar.
                .background(alignment: .leading) {
                    Color.clear.frame(width: SenkoControl.hitArea)
                        .popover(isPresented: $menuPopover, arrowEdge: .top) {
                            menu().presentationCompactAdaptation(.popover)
                        }
                }
                .padding(.horizontal, folded ? SenkoSpace.s0 : SenkoSpace.s4)
            if !folded {
                SenkoIconButton("arrow.uturn.backward", label: "Undo", action: commands.undo)
                    .disabled(!commands.canUndo)
                    .accessibilityIdentifier("office.undo")
                SenkoIconButton("arrow.uturn.forward", label: "Redo", action: commands.redo)
                    .disabled(!commands.canRedo)
                    .accessibilityIdentifier("office.redo")
                if layout == .phone {
                    OfficeShellAsk(commands: commands).accessibilityIdentifier("office.ask")
                } else if let action {
                    SenkoIconButton(action.symbol, label: action.title, tone: .ember, action: action.action)
                        .senkoHoldMenu(action.menu)
                        .disabled(!action.enabled)
                        .accessibilityIdentifier("office.action")
                }
            }
        }
        .padding(.horizontal, folded ? SenkoSpace.s16 : SenkoSpace.s8)
        .frame(height: folded ? OfficeShellMetrics.titleLine : OfficeShellMetrics.bar)
        .overlay(alignment: .bottom) {
            Rectangle().fill(SenkoColor.line).frame(height: SenkoBorder.regular).accessibilityHidden(true)
        }
        // iPad: clear of the window's own controls, as a navigation bar's items are.
        .containerCornerOffset(folded ? [] : .leading, sizeToFit: true)
    }

    @ViewBuilder private var close: some View {
        let button = SenkoCloseButton(action: commands.close).accessibilityIdentifier("office.close")
        if let openInWindow {
            button.opensInWindow(leave: openInWindow.leave, route: openInWindow.route)
        } else {
            button
        }
    }
}

/// Ask Senko as a bar button (the document bar, the keyboard bar): the ember mark, its ring turning while Senko works.
struct OfficeShellAsk: View {
    let commands: OfficeShellCommands

    var body: some View {
        SenkoIconButton(label: Text(AppLocalized("Ask Senko")), action: commands.ask) {
            SenkoMark.image(size: .control)
                .foregroundStyle(SenkoColor.ember)
                .askSenkoWorkingRing(commands.askWorking, inset: -7)
        }
        .askSenkoWorkingValue(commands.askWorking)
        .accessibilityAddTraits(commands.askOpen ? .isSelected : [])
    }
}

// MARK: The folded rail

/// ✕ in the rail's first slot.
struct OfficeShellRailClose: View {
    let close: () -> Void

    var body: some View {
        SenkoCloseButton(action: close).accessibilityIdentifier("office.close")
    }
}

/// The rail's tools under ✕, each in its own circle.
struct OfficeShellRailTools: View {
    let tools: [OfficeShellRail.Tool]
    let commands: OfficeShellCommands

    var body: some View {
        ForEach(tools, id: \.self) { tool in
            switch tool {
            case .undo:
                SenkoCircleButton("arrow.uturn.backward", label: "Undo", action: commands.undo)
                    .disabled(!commands.canUndo)
                    .accessibilityIdentifier("office.undo")
            case .redo:
                SenkoCircleButton("arrow.uturn.forward", label: "Redo", action: commands.redo)
                    .disabled(!commands.canRedo)
                    .accessibilityIdentifier("office.redo")
            case .ask:
                Button(action: commands.ask) {
                    SenkoMark.image(size: .control).askSenkoWorkingRing(commands.askWorking, inset: -7)
                        .foregroundStyle(SenkoColor.ember).sideRailCircle()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(AppLocalized("Ask Senko"))
                .askSenkoWorkingValue(commands.askWorking)
                .accessibilityIdentifier("office.ask")
            }
        }
    }
}

extension OfficeShellRail {
    /// One rail button and the gap under it.
    @MainActor static var step: CGFloat {
        (WindowMetrics.keyWindow.map { WindowMetrics.sideRailSlot($0).height } ?? SenkoControl.hitArea) + OfficeShellMetrics.railGap
    }

    /// How far down the rail the shell's tools start: under ✕, and under the Ask Senko panel's Model and Minimize while
    /// it is open.
    @MainActor static func toolsTopInset(askOpen: Bool) -> CGFloat { step * (askOpen ? 3 : 1) }

    /// The `railTopInset` for the editor's Ask Senko panel (`EditorChatPanel`): its Model and Minimize go under the
    /// shell's ✕ on the folded rail; in the other layouts the shell has nothing on the rail.
    @MainActor static func askPanelTopInset(layout: OfficeShellLayout) -> CGFloat { layout == .folded ? step : 0 }
}
