import SwiftUI

/// The bar of an app shell (docs/design/senko-style.md, "App shell top"): phone, ✕, title, Undo, Redo and Ask Senko;
/// wide, the app's action in Ask Senko's place; folded, the title line alone (the rail has the rest: `.shellTop(…)`).
/// The title is one view in every form, so the menu's popover keeps its anchor.
struct ShellBar: View {
    let form: ShellTopForm
    let document: ShellDocument
    let commands: ShellCommands
    let action: ShellAction?
    let openInWindow: ShellWindow?
    let state: ShellTopState
    let menu: ShellMenu

    private var folded: Bool { form == .folded }

    var body: some View {
        HStack(spacing: SenkoSpace.s0) {
            if !folded { close }
            SenkoEditorTitle(title: document.name, state: document.state, stateIsError: document.stateIsError,
                             form: folded ? .line : .bar, action: state.openMenu)
                .accessibilityIdentifier("office.title")
                // The popover points at the name's start, not at the middle of the bar.
                .background(alignment: .leading) {
                    Color.clear.frame(width: SenkoControl.hitArea)
                        .popover(isPresented: state.menuPopover, arrowEdge: .top) {
                            ShellMenuView(document: document, menu: menu, isPopover: true, dismiss: state.closeMenu)
                                .presentationCompactAdaptation(.popover)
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
                if form == .phone {
                    ShellAsk(commands: commands).accessibilityIdentifier("office.ask")
                } else if let action {
                    SenkoIconButton(action.symbol, label: action.title, tone: .ember, action: action.action)
                        .senkoHoldMenu(action.menu)
                        .disabled(!action.enabled)
                        .accessibilityIdentifier("office.action")
                }
            }
        }
        .padding(.horizontal, folded ? SenkoSpace.s16 : SenkoSpace.s8)
        .frame(height: folded ? ShellMetrics.titleLine : ShellMetrics.bar)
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

/// Ask Senko as a bar button (an app shell's bar, the keyboard bar): the ember mark, its ring turning while Senko works.
struct ShellAsk: View {
    let commands: ShellCommands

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
struct ShellRailClose: View {
    let close: () -> Void

    var body: some View {
        SenkoCloseButton(action: close).accessibilityIdentifier("office.close")
    }
}

/// The rail's tools under ✕, each in its own circle.
struct ShellRailTools: View {
    let tools: [ShellRail.Tool]
    let commands: ShellCommands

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
