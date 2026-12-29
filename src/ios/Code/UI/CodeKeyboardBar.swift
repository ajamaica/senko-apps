import SwiftUI
import UIKit

/// The keyboard bar above the software keyboard (the text view's `inputAccessoryView`): the keys of
/// src/shared/code/ui/keyboard-bar.json this phase shows, in its order, scrolling sideways, then what the folded Duo's rail has no
/// room for above the keyboard (`show(dropped:)`: Ask Senko), and Hide keyboard pinned at the trailing end. Every key is an icon with an accessibility label (bracket and punctuation glyphs are Code's own
/// asset images, never text), 44 pt square, id `code.keys.<id>`. A key runs through `CodeCommands.run`; one that can't
/// run now (edits on a read-only tab) is disabled. The text view drops it while a hardware keyboard
/// is attached. The keys keep their left-to-right order in right-to-left layouts (brackets and arrows are code and
/// physical directions), and their glyphs never mirror. Android twin: code/ui/CodeKeyboardBar.kt.
final class CodeKeyboardBar: UIView {
    static let height: CGFloat = 52
    private weak var commands: CodeCommands?
    private var buttons: [(key: CodeBarKey, button: UIButton)] = []
    private(set) var hideButton: UIButton!
    /// The dropped rail tools, then Hide keyboard.
    private let pinned = UIStackView()
    private var dropped: [ShellRail.Tool] = []

    /// The ids of the buttons pinned at the trailing end, in order.
    var pinnedIDs: [String] { pinned.arrangedSubviews.compactMap(\.accessibilityIdentifier) }

    /// The ids of the keys shown, in order.
    var keyIDs: [String] { buttons.map(\.key.id) }

    func button(for id: String) -> UIButton? { buttons.first { $0.key.id == id }?.button }

    init(commands: CodeCommands) {
        self.commands = commands
        super.init(frame: CGRect(x: 0, y: 0, width: 390, height: Self.height))
        autoresizingMask = .flexibleWidth
        backgroundColor = UIColor(SenkoColor.paper)
        tintColor = UIColor(SenkoColor.ink)
        accessibilityIdentifier = "code.keys"
        semanticContentAttribute = .forceLeftToRight

        let row = UIStackView()
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 0
        row.semanticContentAttribute = .forceLeftToRight
        for key in CodeKeyboardBarLayout.shown {
            if key.divider { row.addArrangedSubview(Self.divider()) }
            let button = Self.key(image: Self.icon(key.ios), label: CodeKeyboardBarLayout.label(key), id: key.id) { [weak self] in
                self?.commands?.run(key.command)
            }
            if key.command == .goToDefinition { addHistoryMenu(to: button) }
            buttons.append((key, button))
            row.addArrangedSubview(button)
        }
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceHorizontal = true
        scroll.semanticContentAttribute = .forceLeftToRight
        scroll.addSubview(row)

        hideButton = Self.key(image: Self.icon("keyboard.chevron.compact.down"), label: AppLocalized("Hide keyboard"), id: "hideKeyboard") { [weak self] in
            _ = self?.commands?.view?.resignFirstResponder()
        }
        let pin = Self.divider()
        let top = UIView()
        top.backgroundColor = UIColor(SenkoColor.line)
        pinned.axis = .horizontal
        pinned.semanticContentAttribute = .forceLeftToRight
        pinned.addArrangedSubview(hideButton)
        for view in [scroll, row, pin, pinned, top] as [UIView] { view.translatesAutoresizingMaskIntoConstraints = false }
        for view in [scroll, pin, pinned, top] as [UIView] { addSubview(view) }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: topAnchor), top.leftAnchor.constraint(equalTo: leftAnchor),
            top.rightAnchor.constraint(equalTo: rightAnchor), top.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale),
            scroll.leftAnchor.constraint(equalTo: safeAreaLayoutGuide.leftAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor), scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroll.rightAnchor.constraint(equalTo: pin.leftAnchor, constant: -4),
            row.leftAnchor.constraint(equalTo: scroll.contentLayoutGuide.leftAnchor, constant: 4),
            row.rightAnchor.constraint(equalTo: scroll.contentLayoutGuide.rightAnchor, constant: -4),
            row.centerYAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerYAnchor),
            row.heightAnchor.constraint(equalToConstant: 44),
            pin.centerYAnchor.constraint(equalTo: centerYAnchor),
            pinned.leftAnchor.constraint(equalTo: pin.rightAnchor, constant: 4),
            pinned.rightAnchor.constraint(equalTo: safeAreaLayoutGuide.rightAnchor, constant: -4),
            pinned.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("not used from a coder") }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: Self.height) }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refresh()
    }

    /// Shows the rail tools the keyboard covers, before Hide keyboard. Undo and Redo are keys of the bar already.
    func show(dropped tools: [ShellRail.Tool]) {
        guard tools != dropped else { return }
        dropped = tools
        for view in pinned.arrangedSubviews where view !== hideButton { view.removeFromSuperview() }
        guard tools.contains(.ask) else { return }
        let ask = Self.key(image: SenkoMark.uiImage(size: .control), label: AppLocalized("Ask Senko"), id: "ask") { [weak self] in self?.commands?.toggleSenko() }
        ask.configuration?.baseForegroundColor = UIColor(SenkoColor.ember)
        pinned.insertArrangedSubview(ask, at: 0)
    }

    /// Each key enabled when its command can run now.
    func refresh() {
        guard let commands else { return }
        for (key, button) in buttons { button.isEnabled = commands.canRun(key.command) }
    }

    /// Go to definition's key: a long press offers this window's Go back and Go forward (⌘[ is Outdent, so the history
    /// has no chord); VoiceOver gets them as the key's actions.
    private func addHistoryMenu(to button: UIButton) {
        func action(_ id: CodeCommandID) -> UIAction {
            let enabled = commands?.canRun(id) ?? false
            let action = UIAction(title: CodeShortcuts.title(id), image: UIImage(systemName: CodeCommandPalette.symbol(id)),
                                  attributes: enabled ? [] : .disabled) { [weak self] _ in self?.commands?.run(id) }
            action.accessibilityIdentifier = "code.keys.definition.\(id.rawValue)"
            return action
        }
        button.menu = UIMenu(children: [UIDeferredMenuElement.uncached { done in
            done([action(.navigateBack), action(.navigateForward)])
        }])
        button.showsMenuAsPrimaryAction = false
        button.accessibilityCustomActions = [CodeCommandID.navigateBack, .navigateForward].map { id in
            UIAccessibilityCustomAction(name: CodeShortcuts.title(id)) { [weak self] _ in
                guard let commands = self?.commands, commands.canRun(id) else { return false }
                commands.run(id)
                return true
            }
        }
    }

    /// A key's glyph: Code's own asset image (`code.*`, template-rendered) or an SF Symbol.
    static func icon(_ name: String) -> UIImage? {
        if name.hasPrefix("code.") { return UIImage(named: name)?.withRenderingMode(.alwaysTemplate) }
        return UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium))
    }

    private static func key(image: UIImage?, label: String, id: String, action: @escaping () -> Void) -> UIButton {
        var look = UIButton.Configuration.plain()
        look.image = image
        look.contentInsets = .zero
        look.baseForegroundColor = UIColor(SenkoColor.ink)
        let button = UIButton(configuration: look, primaryAction: UIAction { _ in action() })
        button.accessibilityLabel = label
        button.accessibilityIdentifier = "code.keys.\(id)"
        // Glyphs keep their drawing in right-to-left layouts (arrows are physical directions, brackets are code).
        button.semanticContentAttribute = .forceLeftToRight
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([button.widthAnchor.constraint(equalToConstant: 44), button.heightAnchor.constraint(equalToConstant: 44)])
        return button
    }

    private static func divider() -> UIView {
        let line = UIView()
        line.backgroundColor = UIColor(SenkoColor.line)
        line.isAccessibilityElement = false
        line.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([line.widthAnchor.constraint(equalToConstant: 1), line.heightAnchor.constraint(equalToConstant: 24)])
        return line
    }
}
