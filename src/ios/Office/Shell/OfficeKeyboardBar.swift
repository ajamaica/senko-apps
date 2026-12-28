import SwiftUI

/// The keyboard bar for an editor with no UIKit accessory bar (Sheets): the app's `tools` leading, the shell's cluster
/// trailing.
struct OfficeKeyboardBar<Tools: View>: View {
    let dropped: [ShellRail.Tool]
    let commands: ShellCommands
    let hide: () -> Void
    private let tools: Tools

    init(dropped: [ShellRail.Tool], commands: ShellCommands, hide: @escaping () -> Void,
         @ViewBuilder tools: () -> Tools) {
        self.dropped = dropped
        self.commands = commands
        self.hide = hide
        self.tools = tools()
    }

    var body: some View {
        HStack(spacing: SenkoSpace.s4) {
            HStack(spacing: SenkoSpace.s4) { tools }
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(ShellKeyboardCluster.items(dropped: dropped), id: \.self, content: button)
            SenkoIconButton("keyboard.chevron.compact.down", label: "Hide Keyboard", action: hide)
                .accessibilityIdentifier(ShellIDs.office.keyboard + ".hide")
        }
        .padding(.horizontal, SenkoSpace.s8)
        .frame(height: ShellMetrics.keyboardBar)
        // Its own width and down under a home indicator, never beside it: Duo's rail keeps its tools clear of the bar.
        .background(SenkoColor.surface, ignoresSafeAreaEdges: .bottom)
        .overlay(alignment: .top) { Rectangle().fill(SenkoColor.line).frame(height: SenkoBorder.regular) }
    }

    @ViewBuilder private func button(_ tool: ShellRail.Tool) -> some View {
        switch tool {
        case .ask:
            ShellAsk(commands: commands).accessibilityIdentifier(ShellIDs.office.keyboard + ".ask")
        case .undo:
            SenkoIconButton("arrow.uturn.backward", label: "Undo", action: commands.undo)
                .disabled(!commands.canUndo)
                .accessibilityIdentifier(ShellIDs.office.keyboard + ".undo")
        case .redo:
            SenkoIconButton("arrow.uturn.forward", label: "Redo", action: commands.redo)
                .disabled(!commands.canRedo)
                .accessibilityIdentifier(ShellIDs.office.keyboard + ".redo")
        }
    }
}
