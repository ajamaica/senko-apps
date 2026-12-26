import SwiftUI
import UIKit

/// The trailing end of the Office app shell's keyboard bar (docs/design/senko-style.md, "Office app shell"): the rail
/// tools the keyboard has no room for, Ask Senko first, then Hide keyboard. The app's formatting buttons lead. The bar
/// needs no keyboard frame, so with a hardware keyboard the dropped tools are still in it.
enum OfficeKeyboardCluster {
    /// The dropped tools in the bar's order: Ask Senko, then the rest in rail order.
    static func items(dropped: [OfficeShellRail.Tool]) -> [OfficeShellRail.Tool] {
        let inRailOrder = OfficeShellRail.Tool.allCases.filter(dropped.contains)
        return inRailOrder.filter { $0 == .ask } + inRailOrder.filter { $0 != .ask }
    }

    /// The cluster for the UIKit input accessory bars (Docs, Slides). The items take `commands` as they are now: the
    /// bar makes new ones when the dropped tools, `canUndo` or `canRedo` change.
    @MainActor static func barButtonItems(dropped: [OfficeShellRail.Tool], commands: OfficeShellCommands,
                                          hide: @escaping () -> Void) -> [UIBarButtonItem] {
        items(dropped: dropped).map { tool in
            switch tool {
            case .ask:
                item("ask", AppLocalized("Ask Senko"), SenkoMark.uiImage(size: .control), tint: SenkoColor.ember,
                     action: commands.ask)
            case .undo:
                item("undo", AppLocalized("Undo"), UIImage(systemName: "arrow.uturn.backward"),
                     enabled: commands.canUndo, action: commands.undo)
            case .redo:
                item("redo", AppLocalized("Redo"), UIImage(systemName: "arrow.uturn.forward"),
                     enabled: commands.canRedo, action: commands.redo)
            }
        } + [item("hide", AppLocalized("Hide Keyboard"), UIImage(systemName: "keyboard.chevron.compact.down"),
                  action: hide)]
    }

    /// A plain bar item on the bar's own surface (no glass), as the Slides bar's Hide Keyboard.
    @MainActor private static func item(_ name: String, _ title: String, _ image: UIImage?, tint: Color = SenkoColor.ink,
                                        enabled: Bool = true, action: @escaping () -> Void) -> UIBarButtonItem {
        let item = UIBarButtonItem(image: image, primaryAction: UIAction { _ in action() })
        item.title = title
        item.accessibilityLabel = title
        item.accessibilityIdentifier = "office.keyboard." + name
        item.largeContentSizeImage = image
        item.hidesSharedBackground = true
        item.tintColor = UIColor(tint)
        item.isEnabled = enabled
        return item
    }
}

/// The keyboard bar for an editor with no UIKit accessory bar (Sheets): the app's `tools` leading, the shell's cluster
/// trailing.
struct OfficeKeyboardBar<Tools: View>: View {
    let dropped: [OfficeShellRail.Tool]
    let commands: OfficeShellCommands
    let hide: () -> Void
    private let tools: Tools

    init(dropped: [OfficeShellRail.Tool], commands: OfficeShellCommands, hide: @escaping () -> Void,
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
            ForEach(OfficeKeyboardCluster.items(dropped: dropped), id: \.self, content: button)
            SenkoIconButton("keyboard.chevron.compact.down", label: "Hide Keyboard", action: hide)
                .accessibilityIdentifier("office.keyboard.hide")
        }
        .padding(.horizontal, SenkoSpace.s8)
        .frame(height: OfficeShellMetrics.keyboardBar)
        .background(SenkoColor.surface)
        .overlay(alignment: .top) { Divider().overlay(SenkoColor.line) }
    }

    @ViewBuilder private func button(_ tool: OfficeShellRail.Tool) -> some View {
        switch tool {
        case .ask:
            SenkoIconButton(label: Text(AppLocalized("Ask Senko")), action: commands.ask) {
                SenkoMark.image(size: .control)
                    .foregroundStyle(SenkoColor.ember)
                    .askSenkoWorkingRing(commands.askWorking, inset: -7)
            }
            .askSenkoWorkingValue(commands.askWorking)
            .accessibilityAddTraits(commands.askOpen ? .isSelected : [])
            .accessibilityIdentifier("office.keyboard.ask")
        case .undo:
            SenkoIconButton("arrow.uturn.backward", label: "Undo", action: commands.undo)
                .disabled(!commands.canUndo)
                .accessibilityIdentifier("office.keyboard.undo")
        case .redo:
            SenkoIconButton("arrow.uturn.forward", label: "Redo", action: commands.redo)
                .disabled(!commands.canRedo)
                .accessibilityIdentifier("office.keyboard.redo")
        }
    }
}
