import SwiftUI
import UIKit

/// The trailing end of an app shell's keyboard bar (docs/design/senko-style.md, "App shell top"): the rail
/// tools the keyboard has no room for, Ask Senko first, then Hide keyboard. The app's formatting buttons lead. The bar
/// needs no keyboard frame, so with a hardware keyboard the dropped tools are still in it.
enum ShellKeyboardCluster {
    /// The dropped tools in the bar's order: Ask Senko, then the rest in rail order.
    static func items(dropped: [ShellRail.Tool]) -> [ShellRail.Tool] {
        let inRailOrder = ShellRail.Tool.allCases.filter(dropped.contains)
        return inRailOrder.filter { $0 == .ask } + inRailOrder.filter { $0 != .ask }
    }
}

/// The cluster in the UIKit input accessory bars (Docs, Slides): its buttons side by side in one view, at
/// the end of the bar's one item. The buttons take `commands` as they are now: the bar makes a new view when the dropped tools, `canUndo` or `canRedo` change.
final class ShellKeyboardClusterView: UIView {
    /// The dropped tools in the bar's order, then Hide Keyboard.
    let buttons: [UIButton]

    /// The view's width with `dropped` tools before Hide Keyboard.
    static func width(dropped: Int) -> CGFloat { CGFloat(dropped + 1) * ShellMetrics.keyboardTool }
    var buttonsWidth: CGFloat { Self.width(dropped: buttons.count - 1) }

    init(dropped: [ShellRail.Tool], commands: ShellCommands, ids: ShellIDs, hide: @escaping () -> Void) {
        buttons = ShellKeyboardCluster.items(dropped: dropped).map { tool in
            switch tool {
            case .ask:
                Self.button(ids.keyboard + ".ask", AppLocalized("Ask Senko"), SenkoMark.uiImage(size: .control), tint: SenkoColor.ember,
                            enabled: commands.canAsk, action: commands.ask)
            case .undo:
                Self.button(ids.keyboard + ".undo", AppLocalized("Undo"), UIImage(systemName: "arrow.uturn.backward"),
                            enabled: commands.canUndo, action: commands.undo)
            case .redo:
                Self.button(ids.keyboard + ".redo", AppLocalized("Redo"), UIImage(systemName: "arrow.uturn.forward"),
                            enabled: commands.canRedo, action: commands.redo)
            }
        } + [Self.button(ids.keyboard + ".hide", AppLocalized("Hide Keyboard"), UIImage(systemName: "keyboard.chevron.compact.down"),
                         action: hide)]
        super.init(frame: CGRect(x: 0, y: 0, width: Self.width(dropped: dropped.count), height: ShellMetrics.keyboardTool))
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
    private static func button(_ id: String, _ title: String, _ image: UIImage?, tint: Color = SenkoColor.ink,
                               enabled: Bool = true, action: @escaping () -> Void) -> UIButton {
        var look = UIButton.Configuration.plain()
        look.image = image
        look.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: SenkoIconSize.control, weight: .medium)
        look.baseForegroundColor = UIColor(enabled ? tint : SenkoColor.secondary)
        look.contentInsets = .zero
        let button = UIButton(configuration: look, primaryAction: UIAction { _ in action() })
        button.isEnabled = enabled
        button.accessibilityLabel = title
        button.accessibilityIdentifier = id
        button.isPointerInteractionEnabled = true
        button.showsLargeContentViewer = true
        button.largeContentTitle = title
        button.largeContentImage = image
        button.scalesLargeContentImage = true
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: ShellMetrics.keyboardTool),
            button.heightAnchor.constraint(equalToConstant: ShellMetrics.keyboardTool),
        ])
        return button
    }
}
