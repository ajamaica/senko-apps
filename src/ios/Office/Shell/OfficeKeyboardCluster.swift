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
}

/// The cluster in the UIKit input accessory bars (Docs, Slides): its buttons side by side in one view, at
/// the end of the bar's one item (`OfficeKeyboardBarContent`). The buttons take
/// `commands` as they are now: the bar makes a new view when the dropped tools, `canUndo` or `canRedo` change.
final class OfficeKeyboardClusterView: UIView {
    /// The dropped tools in the bar's order, then Hide Keyboard.
    let buttons: [UIButton]

    /// The view's width with `dropped` tools before Hide Keyboard.
    static func width(dropped: Int) -> CGFloat { CGFloat(dropped + 1) * OfficeShellMetrics.keyboardTool }
    var buttonsWidth: CGFloat { Self.width(dropped: buttons.count - 1) }

    init(dropped: [OfficeShellRail.Tool], commands: OfficeShellCommands, hide: @escaping () -> Void) {
        buttons = OfficeKeyboardCluster.items(dropped: dropped).map { tool in
            switch tool {
            case .ask:
                Self.button("ask", AppLocalized("Ask Senko"), SenkoMark.uiImage(size: .control), tint: SenkoColor.ember,
                            action: commands.ask)
            case .undo:
                Self.button("undo", AppLocalized("Undo"), UIImage(systemName: "arrow.uturn.backward"),
                            enabled: commands.canUndo, action: commands.undo)
            case .redo:
                Self.button("redo", AppLocalized("Redo"), UIImage(systemName: "arrow.uturn.forward"),
                            enabled: commands.canRedo, action: commands.redo)
            }
        } + [Self.button("hide", AppLocalized("Hide Keyboard"), UIImage(systemName: "keyboard.chevron.compact.down"), action: hide)]
        super.init(frame: CGRect(x: 0, y: 0, width: Self.width(dropped: dropped.count), height: OfficeShellMetrics.keyboardTool))
        let row = UIStackView(arrangedSubviews: buttons)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Plain ink on the bar's own surface, the secondary ink while it is off. The glyph keeps its size at large text, when a
    /// long press shows the button in the large content viewer.
    private static func button(_ name: String, _ title: String, _ image: UIImage?, tint: Color = SenkoColor.ink,
                               enabled: Bool = true, action: @escaping () -> Void) -> UIButton {
        var look = UIButton.Configuration.plain()
        look.image = image
        look.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: SenkoIconSize.control, weight: .medium)
        look.baseForegroundColor = UIColor(enabled ? tint : SenkoColor.secondary)
        look.contentInsets = .zero
        let button = UIButton(configuration: look, primaryAction: UIAction { _ in action() })
        button.isEnabled = enabled
        button.accessibilityLabel = title
        button.accessibilityIdentifier = "office.keyboard." + name
        button.isPointerInteractionEnabled = true
        button.showsLargeContentViewer = true
        button.largeContentTitle = title
        button.largeContentImage = image
        button.scalesLargeContentImage = true
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: OfficeShellMetrics.keyboardTool),
            button.heightAnchor.constraint(equalToConstant: OfficeShellMetrics.keyboardTool),
        ])
        return button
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
        // Its own width and down under a home indicator, never beside it: Duo's rail keeps its tools clear of the bar.
        .background(SenkoColor.surface, ignoresSafeAreaEdges: .bottom)
        .overlay(alignment: .top) { Rectangle().fill(SenkoColor.line).frame(height: SenkoBorder.regular) }
    }

    @ViewBuilder private func button(_ tool: OfficeShellRail.Tool) -> some View {
        switch tool {
        case .ask:
            OfficeShellAsk(commands: commands).accessibilityIdentifier("office.keyboard.ask")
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
